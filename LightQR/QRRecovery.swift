import AVFoundation
import CoreImage

// One delegate per scan. Vision never runs on the metadata or session queues.
final class QRRecovery: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let queue = DispatchQueue(label: "com.lightqr.recovery", qos: .userInitiated)
    private let visionQueue = DispatchQueue(label: "com.lightqr.vision", qos: .userInitiated)
    private let onCode: (String, StaticString) -> Void
    private var visible: CGRect
    private var nextFrame: DispatchTime?
    private lazy var quickReader = QuickQRReader()
    private var continuousUntil = DispatchTime.now()
    private var initialFramesLeft = 3
    private var visionBusy = false
    private var nextVision = DispatchTime.now()
    private var pass = 0

    init(visible: CGRect, onCode: @escaping (String, StaticString) -> Void) {
        self.visible = visible
        self.onCode = onCode
        super.init()
        // Prepare concurrently with camera startup, without blocking the session.
        queue.async { _ = self.quickReader }
    }

    func updateRegion(_ rect: CGRect) {
        queue.async { self.visible = rect }
    }

    func focusSettled() {
        queue.async {
            guard self.nextFrame != nil else { return }
            let now = DispatchTime.now()
            self.nextFrame = now
            self.continuousUntil = max(self.continuousUntil, now + .milliseconds(150))
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let now = DispatchTime.now()
        if let nextFrame, now < nextFrame { return }
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        if nextFrame == nil {
            ScanTiming.events.emitEvent("First video frame")
            continuousUntil = now + .milliseconds(800)
        }
        let thermalState = ProcessInfo.processInfo.thermalState
        if thermalState == .serious || thermalState == .critical {
            nextFrame = now + .seconds(1)
            return
        }
        // Cover the initial near-focus sweep and the first sharp frames after
        // a focus change. Return to sparse sampling once the camera settles.
        let continuous = initialFramesLeft > 0 || (thermalState == .nominal && now < continuousUntil)
        let spacing = thermalState == .nominal ? 125 : 250
        nextFrame = continuous ? now : now + .milliseconds(spacing)

        // Metadata uses top-left normalized coordinates. Core Image uses bottom-left pixels.
        let image = CIImage(cvPixelBuffer: buffer)
        let size = image.extent.size
        let rect = CGRect(x: visible.minX * size.width, y: (1 - visible.maxY) * size.height,
                          width: visible.width * size.width, height: visible.height * size.height)
            .integral.intersection(image.extent)
        guard !rect.isEmpty else { return }
        let frame = image.cropped(to: rect)
            .transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
        let visionDue = initialFramesLeft == 0 && !visionBusy && now >= nextVision
        if initialFramesLeft > 0 { initialFramesLeft -= 1 }
        if continuous || !visionDue {
            let codes = quickReader.decode(frame)
            if !codes.isEmpty {
                deliver(codes, marker: "Core Image QR detected", captured: now)
                return
            }
        }
        if visionDue { startVision(frame, captured: now) }
    }

    // Keep at most one extra camera buffer alive. The video delegate never
    // waits for Vision to finish or queues a backlog of old frames.
    private func startVision(_ frame: CIImage, captured: DispatchTime) {
        visionBusy = true
        nextVision = captured + .milliseconds(250)
        let decoder = QRDecoder.allCases[pass]
        pass = (pass + 1) % QRDecoder.allCases.count
        visionQueue.async { [weak self] in
            guard let self else { return }
            defer { self.queue.async { self.visionBusy = false } }
            guard let codes = try? decoder.decode(frame) else { return }
            let marker: StaticString
            switch decoder {
            case .denoise: marker = "Denoised QR recovered"
            case .fineDetail: marker = "Fine detail QR recovered"
            case .original: marker = "Unfiltered QR recovered"
            case .motion: marker = "Motion QR recovered"
            }
            self.deliver(codes, marker: marker, captured: captured)
        }
    }

    private func deliver(_ codes: [String], marker: StaticString, captured: DispatchTime) {
        guard codes.count == 1, let code = codes.first, !code.isEmpty,
              DispatchTime.now() < captured + .milliseconds(500) else { return }
        onCode(code, marker)
    }
}
