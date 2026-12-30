import AVFoundation
import Combine
import UIKit

// UI state is main-actor isolated. Each background queue owns its state below.
final class CameraManager: NSObject, ObservableObject, @unchecked Sendable {
    @MainActor @Published private(set) var previewLayer: AVCaptureVideoPreviewLayer?
    @MainActor @Published private(set) var isCameraDenied = false
    @MainActor @Published private(set) var action: ScanAction?
    @MainActor @Published private(set) var torchOn: Bool?

    @MainActor private var scanFinished = false
    @MainActor private lazy var feedbackGenerator = UINotificationFeedbackGenerator()
    @MainActor private var isInBackground = false
    @MainActor private var scanID = 0

    // Keep QR delivery independent of blocking startRunning and stopRunning calls.
    private let metadataQueue = DispatchQueue(label: "com.lightqr.metadata", qos: .userInitiated)
    private var pendingScanID: Int? = 0

    // Session configuration and lifecycle are serialized on sessionQueue.
    private let sessionQueue = DispatchQueue(label: "com.lightqr.session", qos: .userInitiated)
    private lazy var session: AVCaptureSession = {
        let session = AVCaptureSession()
        ScanTiming.events.emitEvent("Camera session created")
        return session
    }()
    private lazy var metadataOutput = AVCaptureMetadataOutput()
    private var device: AVCaptureDevice?
    private var recovery: QRRecovery?
    private lazy var videoOutput = AVCaptureVideoDataOutput()
    private var focusExpansionScheduled = false
    private var previewObservation: NSKeyValueObservation?
    private var focusObservation: NSKeyValueObservation?
    private var captureID: Int? = 0

    override init() {
        super.init()
        sessionQueue.async { self.checkPermissionAndConfigure() }
    }

    private func checkPermissionAndConfigure() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            prepareSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard let self else { return }
                if granted {
                    self.sessionQueue.async { self.prepareSession() }
                } else {
                    DispatchQueue.main.async { self.isCameraDenied = true }
                }
            }
        default:
            DispatchQueue.main.async { self.isCameraDenied = true }
        }
    }

    private func prepareSession() {
        ScanTiming.events.emitEvent("Camera setup started")
        // Discover the input independently. The serial queue finishes creating the
        // session before it can receive the input and connect the capture graph.
        DispatchQueue.global(qos: .userInitiated).async {
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: device)
            else {
                ScanTiming.events.emitEvent("Camera input unavailable")
                return
            }
            ScanTiming.events.emitEvent("Camera input ready")
            self.sessionQueue.async { self.configureSession(input: input) }
        }
        // Prepare the preview and both outputs while the back camera is being discovered.
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        metadataOutput.setMetadataObjectsDelegate(self, queue: metadataQueue)
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.automaticallyConfiguresOutputBufferDimensions = false
        // Favor responsive autofocus and exposure on the preview stream. The
        // native QR output still uses the session's high capture preset.
        videoOutput.deliversPreviewSizedOutputBuffers = true
        previewObservation = layer.observe(\.isPreviewing, options: [.new]) { [weak self] _, change in
            if change.newValue == true {
                ScanTiming.events.emitEvent("Preview streaming")
                DispatchQueue.main.async { self?.updateScanRegion() }
            }
        }
        DispatchQueue.main.async {
            self.previewLayer = layer
            self.feedbackGenerator.prepare()
        }
        ScanTiming.events.emitEvent("Camera outputs prepared")
    }

    private func configureSession(input: AVCaptureDeviceInput) {
        session.beginConfiguration()
        session.sessionPreset = .high

        guard session.canAddInput(input) else {
            session.commitConfiguration()
            return
        }
        session.addInput(input)

        guard session.canAddOutput(metadataOutput) else {
            session.commitConfiguration()
            return
        }
        session.addOutput(metadataOutput)
        guard metadataOutput.availableMetadataObjectTypes.contains(.qr) else {
            session.commitConfiguration()
            return
        }
        metadataOutput.metadataObjectTypes = [.qr]

        // Keep the video output connected across scans. Metadata works independently
        // on devices where the session cannot also deliver video frames.
        if session.canAddOutput(videoOutput) {
            session.addOutput(videoOutput)
            if let connection = videoOutput.connection(with: .video) {
                // Match the rear camera's native metadata coordinates.
                if #available(iOS 17, *) {
                    if connection.isVideoRotationAngleSupported(0) { connection.videoRotationAngle = 0 }
                } else if connection.isVideoOrientationSupported {
                    connection.videoOrientation = .landscapeRight
                }
            }
        } else {
            ScanTiming.events.emitEvent("Recovery unavailable")
        }

        for connection in session.connections where connection.isVideoStabilizationSupported {
            connection.preferredVideoStabilizationMode = .off
        }
        session.commitConfiguration()
        device = input.device
        focusObservation = input.device.observe(\.isAdjustingFocus, options: [.new]) { [weak self] _, change in
            if change.newValue == true {
                ScanTiming.events.emitEvent("Focus adjusting")
            } else {
                ScanTiming.events.emitEvent("Focus settled")
                self?.sessionQueue.async { [weak self] in self?.recovery?.focusSettled() }
            }
        }
        ScanTiming.events.emitEvent("Camera configured")
        startIfNeeded()
    }

    @MainActor
    func updateScanRegion() {
        guard let layer = previewLayer, layer.isPreviewing, !layer.bounds.isEmpty else { return }
        // Exclude only what the aspect-fill preview crops. Keep edge codes visible.
        let visible = layer.metadataOutputRectConverted(fromLayerRect: layer.bounds)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !visible.isEmpty else { return }
        sessionQueue.async {
            guard let id = self.captureID, self.session.isRunning else { return }
            if self.metadataOutput.rectOfInterest != visible {
                self.metadataOutput.rectOfInterest = visible
                self.recovery?.updateRegion(visible)
            }
            guard !self.focusExpansionScheduled else { return }
            self.focusExpansionScheduled = true
            self.sessionQueue.asyncAfter(deadline: .now() + .milliseconds(800)) {
                self.expandFocusRange(id: id)
            }
        }
    }

    private func expandFocusRange(id: Int) {
        guard captureID == id, session.isRunning, let device else { return }
        // Give the near range first chance, then allow focus on farther codes.
        if device.isAutoFocusRangeRestrictionSupported, device.autoFocusRangeRestriction == .near {
            do {
                try device.lockForConfiguration()
                device.autoFocusRangeRestriction = .none
                // A range change takes effect only when focus mode is applied.
                if device.isFocusModeSupported(.continuousAutoFocus) {
                    device.focusMode = .continuousAutoFocus
                }
                device.unlockForConfiguration()
            } catch {
                ScanTiming.events.emitEvent("Focus range unavailable")
            }
        }
        if device.hasTorch, device.isTorchAvailable {
            publishTorch(false, id: id)
        }
    }

    private func prepareRecovery(id: Int) {
        guard videoOutput.connection(with: .video) != nil else { return }
        let reader = QRRecovery(visible: metadataOutput.rectOfInterest) { [weak self] value, marker in
            guard let self else { return }
            self.metadataQueue.async {
                guard self.pendingScanID == id else { return }
                ScanTiming.events.emitEvent(marker)
                self.consume(value)
            }
        }
        recovery = reader
        videoOutput.setSampleBufferDelegate(reader, queue: reader.queue)
    }

    @MainActor
    func focus(at point: CGPoint) {
        guard !isInBackground, !scanFinished else { return }
        sessionQueue.async { [scanID] in
            guard self.captureID == scanID, let device = self.device else { return }
            self.configureDevice(device, at: point)
            ScanTiming.events.emitEvent("Focus requested")
        }
    }

    private func configureDevice(_ device: AVCaptureDevice, at point: CGPoint? = nil) {
        do { try device.lockForConfiguration() } catch { return }
        defer { device.unlockForConfiguration() }
        let target = point ?? CGPoint(x: 0.5, y: 0.5)
        // Reapplying an unchanged focus or exposure mode on warm starts can
        // restart adjustment. Always honor an explicit tap, even at the center.
        let range: AVCaptureDevice.AutoFocusRangeRestriction = point == nil ? .near : .none
        var refocus = point != nil || device.focusMode != .continuousAutoFocus
        if device.isAutoFocusRangeRestrictionSupported, device.autoFocusRangeRestriction != range {
            device.autoFocusRangeRestriction = range
            refocus = true
        }
        if device.isSmoothAutoFocusSupported, device.isSmoothAutoFocusEnabled {
            device.isSmoothAutoFocusEnabled = false
        }
        if device.isFocusPointOfInterestSupported, device.focusPointOfInterest != target {
            device.focusPointOfInterest = target
            refocus = true
        }
        if refocus, device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusMode = .continuousAutoFocus
        }

        var meter = point != nil || device.exposureMode != .continuousAutoExposure
        if device.isExposurePointOfInterestSupported, device.exposurePointOfInterest != target {
            device.exposurePointOfInterest = target
            meter = true
        }
        if meter, device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        }
        if device.isLowLightBoostSupported, !device.automaticallyEnablesLowLightBoostWhenAvailable {
            device.automaticallyEnablesLowLightBoostWhenAvailable = true
        }
    }

    @MainActor
    func toggleTorch() {
        guard torchOn != nil, !isInBackground, !scanFinished else { return }
        sessionQueue.async { [scanID] in
            guard self.captureID == scanID, let device = self.device else { return }
            self.setTorch(device, enabled: device.torchMode != .on)
            self.publishTorch(device.torchMode == .on, id: scanID)
        }
    }

    private func publishTorch(_ enabled: Bool, id: Int) {
        DispatchQueue.main.async {
            guard self.scanID == id, !self.scanFinished, !self.isInBackground else { return }
            self.torchOn = enabled
        }
    }

    private func setTorch(_ device: AVCaptureDevice, enabled: Bool) {
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            if enabled, device.isTorchAvailable, device.isTorchModeSupported(.on) {
                try device.setTorchModeOn(level: 0.25)
            } else if device.isTorchModeSupported(.off) {
                device.torchMode = .off
            }
            ScanTiming.events.emitEvent("Torch changed")
        } catch {
            ScanTiming.events.emitEvent("Torch unavailable")
        }
    }

    // MARK: - Session Control

    private func startIfNeeded() {
        guard let captureID, let device, !session.isRunning else { return }
        prepareRecovery(id: captureID)
        configureDevice(device)
        ScanTiming.events.emitEvent("Camera start requested")
        session.startRunning()
        if session.isRunning {
            ScanTiming.events.emitEvent("Camera running")
        } else {
            ScanTiming.events.emitEvent("Camera start failed")
        }
    }

    @MainActor
    func resetScanner() {
        // A widget URL and foreground notification can arrive for the same launch.
        guard isInBackground || action != nil else { return }
        isInBackground = false
        scanID += 1
        scanFinished = false
        action = nil
        sessionQueue.async { [scanID] in
            // Enqueue after the previous stop so old frames cannot claim the next scan.
            self.metadataQueue.async { self.pendingScanID = scanID }
            self.captureID = scanID
            self.startIfNeeded()
        }
        feedbackGenerator.prepare()
    }

    @MainActor
    func dismissResult() {
        // An overlay's dismissal timer can fire after the app leaves the foreground.
        guard !isInBackground else { return }
        resetScanner()
    }

    @MainActor
    func stopSession() {
        isInBackground = true
        pauseCapture()
    }

    @MainActor
    private func pauseCapture() {
        scanFinished = true
        if torchOn != nil { torchOn = nil }
        sessionQueue.async {
            self.captureID = nil
            self.focusExpansionScheduled = false
            if let device = self.device, device.torchMode == .on {
                self.setTorch(device, enabled: false)
            }
            if self.device != nil, self.session.isRunning {
                self.session.stopRunning()
            }
            if self.recovery != nil {
                self.videoOutput.setSampleBufferDelegate(nil, queue: nil)
                self.recovery = nil
            }
        }
    }
}

// MARK: - Metadata Delegate

extension CameraManager: AVCaptureMetadataOutputObjectsDelegate {
    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard pendingScanID != nil, let stringValue = metadataObjects.lazy.compactMap({ object in
            (object as? AVMetadataMachineReadableCodeObject)?.stringValue
        }).first(where: { !$0.isEmpty }) else { return }

        ScanTiming.events.emitEvent("Native QR detected")
        consume(stringValue)
    }

    // Native metadata and recovery compete for the same scan on metadataQueue.
    private func consume(_ stringValue: String) {
        guard let pendingScanID else { return }
        self.pendingScanID = nil
        ScanTiming.events.emitEvent("QR detected")
        let result = ScanResult.parse(stringValue)
        DispatchQueue.main.async {
            guard !self.isInBackground, self.scanID == pendingScanID else { return }
            ScanAction(result: result).perform { action in
                guard !self.isInBackground, self.scanID == pendingScanID, self.action == nil else { return }
                ScanTiming.events.emitEvent("Overlay requested")
                self.action = action
            }
            self.pauseCapture()
            self.feedbackGenerator.notificationOccurred(.success)
        }
    }
}
