import AVFoundation
import CoreImage

// One delegate per scan. Vision never runs on the metadata or session queues.
final class QRRecovery: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let queue = DispatchQueue(label: "com.lightqr.recovery", qos: .userInitiated)
    private let onCode: (String, QRDecoder) -> Void
    private var visible: CGRect
    private var nextFrame: DispatchTime?
    private var pass = 0

    init(visible: CGRect, onCode: @escaping (String, QRDecoder) -> Void) {
        self.visible = visible
        self.onCode = onCode
    }

    func updateRegion(_ rect: CGRect) {
        queue.async { self.visible = rect }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let now = DispatchTime.now()
        if let nextFrame, now < nextFrame { return }
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        if nextFrame == nil { ScanTiming.events.emitEvent("First video frame") }
        let thermalState = ProcessInfo.processInfo.thermalState
        if thermalState == .serious || thermalState == .critical {
            nextFrame = now + .seconds(1)
            return
        }
        // The first frame runs immediately. Only subsequent frames are throttled.
        nextFrame = now + .milliseconds(250)

        // Metadata uses top-left normalized coordinates. Core Image uses bottom-left pixels.
        let image = CIImage(cvPixelBuffer: buffer)
        let size = image.extent.size
        let rect = CGRect(x: visible.minX * size.width, y: (1 - visible.maxY) * size.height,
                          width: visible.width * size.width, height: visible.height * size.height)
            .integral.intersection(image.extent)
        guard !rect.isEmpty else { return }
        let frame = image.cropped(to: rect)
            .transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
        let decoder = QRDecoder.allCases[pass]
        pass = (pass + 1) % QRDecoder.allCases.count
        // Drop a delayed result if the user may already be aiming at a new code.
        guard let codes = try? decoder.decode(frame), codes.count == 1,
              let code = codes.first, !code.isEmpty,
              DispatchTime.now() < now + .milliseconds(500) else { return }
        onCode(code, decoder)
    }
}
