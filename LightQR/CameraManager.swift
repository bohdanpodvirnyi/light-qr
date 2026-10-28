import AVFoundation
import Combine
import UIKit

final class CameraManager: NSObject, ObservableObject {
    @Published var scanResult: ScanResult?
    @Published var isCameraAuthorized = false
    @Published var isCameraDenied = false

    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.lightqr.session", qos: .userInitiated)
    private let metadataQueue = DispatchQueue(label: "com.lightqr.metadata", qos: .userInitiated)
    private let detectedLock = NSLock()
    private var _hasDetected = false
    private let feedbackGenerator = UINotificationFeedbackGenerator()

    private var hasDetected: Bool {
        get { detectedLock.withLock { _hasDetected } }
        set { detectedLock.withLock { _hasDetected = newValue } }
    }

    override init() {
        super.init()
        feedbackGenerator.prepare()
        checkPermissionAndConfigure()
    }

    // MARK: - Permission + Configuration

    private func checkPermissionAndConfigure() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            DispatchQueue.main.async { self.isCameraAuthorized = true }
            sessionQueue.async { self.configureSession() }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard let self else { return }
                DispatchQueue.main.async {
                    self.isCameraAuthorized = granted
                    self.isCameraDenied = !granted
                }
                if granted {
                    self.sessionQueue.async { self.configureSession() }
                }
            }
        default:
            DispatchQueue.main.async {
                self.isCameraDenied = true
            }
        }
    }

    private func configureSession() {
        session.beginConfiguration()
        session.sessionPreset = .high

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input)
        else {
            session.commitConfiguration()
            return
        }
        session.addInput(input)

        let metadataOutput = AVCaptureMetadataOutput()
        guard session.canAddOutput(metadataOutput) else {
            session.commitConfiguration()
            return
        }
        session.addOutput(metadataOutput)
        metadataOutput.setMetadataObjectsDelegate(self, queue: metadataQueue)
        metadataOutput.metadataObjectTypes = [.qr]

        for connection in session.connections {
            if connection.isVideoStabilizationSupported {
                connection.preferredVideoStabilizationMode = .off
            }
        }

        session.commitConfiguration()

        // Configure device BEFORE starting — first frames use correct settings
        configureDevice(device)
        session.startRunning()
    }

    private func configureDevice(_ device: AVCaptureDevice) {
        do { try device.lockForConfiguration() } catch { return }
        defer { device.unlockForConfiguration() }

        let center = CGPoint(x: 0.5, y: 0.5)

        if device.isFocusPointOfInterestSupported {
            device.focusPointOfInterest = center
        }

        if device.isAutoFocusRangeRestrictionSupported {
            device.autoFocusRangeRestriction = .near
        }
        if device.isSmoothAutoFocusSupported {
            device.isSmoothAutoFocusEnabled = false
        }
        if device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusMode = .continuousAutoFocus
        }

        if device.isExposurePointOfInterestSupported {
            device.exposurePointOfInterest = center
        }
        if device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        }
        if device.isLowLightBoostSupported {
            device.automaticallyEnablesLowLightBoostWhenAvailable = true
        }
    }

    // MARK: - Session Control

    func resetScanner() {
        hasDetected = false
        DispatchQueue.main.async {
            self.scanResult = nil
        }
        sessionQueue.async {
            if !self.session.isRunning {
                self.session.startRunning()
            }
        }
        feedbackGenerator.prepare()
    }

    func stopSession() {
        sessionQueue.async {
            if self.session.isRunning {
                self.session.stopRunning()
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
        guard let stringValue = metadataObjects.compactMap({ object in
            (object as? AVMetadataMachineReadableCodeObject)?.stringValue
        }).first(where: { !$0.isEmpty }) else { return }

        let alreadyDetected: Bool = detectedLock.withLock {
            if _hasDetected { return true }
            _hasDetected = true
            return false
        }
        guard !alreadyDetected else { return }

        let result = ScanResult.parse(stringValue)

        DispatchQueue.main.async {
            self.feedbackGenerator.notificationOccurred(.success)
            self.scanResult = result
        }

        // Stop on sessionQueue — AVFoundation requires it
        sessionQueue.async { self.session.stopRunning() }
    }
}
