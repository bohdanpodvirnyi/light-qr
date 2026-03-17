import AVFoundation
import os
import UIKit

@Observable
final class CameraManager: NSObject {
    var scanResult: ScanResult?
    var isCameraAuthorized = false
    var isCameraDenied = false

    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.lightqr.session", qos: .userInitiated)
    private let metadataQueue = DispatchQueue(label: "com.lightqr.metadata", qos: .userInitiated)
    private let detectedLock = NSLock()
    private var _hasDetected = false
    private let feedbackGenerator = UINotificationFeedbackGenerator()
    private weak var captureDevice: AVCaptureDevice?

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
        captureDevice = device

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

        // Seed lens at typical QR distance so AF starts near the target
        // instead of hunting from 1.0 (macro-close). Then hand off to continuous AF.
        if device.isFocusModeSupported(.locked) {
            device.setFocusModeLocked(lensPosition: 0.25) { [weak device] _ in
                guard let device else { return }
                do { try device.lockForConfiguration() } catch { return }
                if device.focusMode != .continuousAutoFocus,
                   device.isFocusModeSupported(.continuousAutoFocus) {
                    device.focusMode = .continuousAutoFocus
                }
                device.unlockForConfiguration()
            }
        } else if device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusMode = .continuousAutoFocus
        }

        if device.isExposurePointOfInterestSupported {
            device.exposurePointOfInterest = center
        }
        if device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        }

        // Max frame rate — pick the range with highest maxFrameRate
        if let best = device.activeFormat.videoSupportedFrameRateRanges
            .max(by: { $0.maxFrameRate < $1.maxFrameRate }) {
            device.activeVideoMinFrameDuration = best.minFrameDuration
        }

        // iPhone 14 Pro+ macro lens: zoom past minimum focus distance
        if device.minimumFocusDistance > 120 {
            let zoom = max(device.minAvailableVideoZoomFactor, 1.5)
            device.videoZoomFactor = min(zoom, device.activeFormat.videoMaxZoomFactor)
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
            self.seedFocus()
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

    private func seedFocus() {
        guard let device = captureDevice else { return }
        do { try device.lockForConfiguration() } catch { return }
        device.setFocusModeLocked(lensPosition: 0.25) { [weak device] _ in
            guard let device else { return }
            do { try device.lockForConfiguration() } catch { return }
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
            device.unlockForConfiguration()
        }
        device.unlockForConfiguration()
    }
}

// MARK: - Metadata Delegate

extension CameraManager: AVCaptureMetadataOutputObjectsDelegate {
    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        // Thread-safe check-and-set via lock
        let alreadyDetected: Bool = detectedLock.withLock {
            if _hasDetected { return true }
            _hasDetected = true
            return false
        }
        guard !alreadyDetected,
              let readable = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let stringValue = readable.stringValue,
              !stringValue.isEmpty
        else { return }

        let result = ScanResult.parse(stringValue)

        DispatchQueue.main.async {
            self.feedbackGenerator.notificationOccurred(.success)
            self.scanResult = result
        }

        // Stop on sessionQueue — AVFoundation requires it
        sessionQueue.async { self.session.stopRunning() }
    }
}
