import AVFoundation
import CoreImage

// One delegate per scan. Vision never runs on the metadata or session queues.
final class QRRecovery: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let queue = DispatchQueue(label: "com.lightqr.recovery", qos: .userInitiated)
    private let onCode: (String, StaticString) -> Void
    private var visible: CGRect
    private var nextFrame: DispatchTime?
    private lazy var quickReader = QuickQRReader()
    private var quickFramesLeft = 3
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
        // Try consecutive frames while the lens settles. After that, fit one
        // quick read between Vision passes for codes that enter the view later.
        let spacing = thermalState == .nominal ? 125 : 250
        nextFrame = quickFramesLeft > 0 ? now : now + .milliseconds(spacing)

        // Metadata uses top-left normalized coordinates. Core Image uses bottom-left pixels.
        let image = CIImage(cvPixelBuffer: buffer)
        let size = image.extent.size
        let rect = CGRect(x: visible.minX * size.width, y: (1 - visible.maxY) * size.height,
                          width: visible.width * size.width, height: visible.height * size.height)
            .integral.intersection(image.extent)
        guard !rect.isEmpty else { return }
        let frame = image.cropped(to: rect)
            .transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
        let codes: [String]
        let marker: StaticString
        if quickFramesLeft > 0 || now < nextVision {
            codes = quickReader.decode(frame)
            marker = "Core Image QR detected"
            if quickFramesLeft > 0 { quickFramesLeft -= 1 }
        } else {
            nextVision = now + .milliseconds(250)
            let decoder = QRDecoder.allCases[pass]
            pass = (pass + 1) % QRDecoder.allCases.count
            guard let results = try? decoder.decode(frame) else { return }
            codes = results
            switch decoder {
            case .denoise: marker = "Denoised QR recovered"
            case .fineDetail: marker = "Fine detail QR recovered"
            case .original: marker = "Unfiltered QR recovered"
            case .motion: marker = "Motion QR recovered"
            }
        }
        // Drop a delayed result if the user may already be aiming at a new code.
        guard codes.count == 1,
              let code = codes.first, !code.isEmpty,
              DispatchTime.now() < now + .milliseconds(500) else { return }
        onCode(code, marker)
    }
}
