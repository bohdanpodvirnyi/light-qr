import AVFoundation
import CoreImage

// Feed 30 fps to the secondary reader. No camera, URL actions or native metadata.
@main
struct Stream {
    static func sample(_ image: CIImage) throws -> CMSampleBuffer {
        var destination: CVPixelBuffer?
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        CVPixelBufferCreate(nil, Optics.width, Optics.height, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                            attrs, &destination)
        guard let buffer = destination else { throw CocoaError(.coderInvalidValue) }
        Optics.context.render(image, to: buffer)
        let timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
                                        presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        return try CMSampleBuffer(imageBuffer: buffer, formatDescription: CMVideoFormatDescription(imageBuffer: buffer),
                                  sampleTiming: timing)
    }

    final class Result: @unchecked Sendable {
        private let lock = NSLock()
        let done = DispatchSemaphore(value: 0)
        private var first: (DispatchTime, String)?

        func record(_ value: String) {
            let now = DispatchTime.now()
            lock.lock()
            defer { lock.unlock() }
            guard first == nil else { return }
            first = (now, value)
            done.signal()
        }

        func read() -> (DispatchTime, String)? {
            lock.lock()
            defer { lock.unlock() }
            return first
        }
    }

    static func measure(index: Int, sharpAt: Int) throws {
        let payload = "https://example.org/scan/" + String(index)
        let image = Optics.frame(.clear, index, payload)
        let sharp = try sample(image)
        let blurred = try sample(image.clampedToExtent().applyingGaussianBlur(sigma: 32).cropped(to: image.extent))
        let result = Result()
        let reader = QRRecovery(visible: CGRect(x: 0, y: 0, width: 1, height: 1)) { value, _ in
            result.record(value)
        }
        reader.queue.sync {} // Finish any detector setup before starting capture.
        let start = DispatchTime.now()
        func deadline(_ frame: Int) -> DispatchTime { start + .nanoseconds(frame * 1_000_000_000 / 30) }
        var frame = 0
        var wasSharp = false
        while frame < sharpAt + 30 {
            if result.done.wait(timeout: deadline(frame)) == .success { break }
            // Skip stale frames if the synchronous delegate overran its frame budget.
            let elapsed = DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds
            frame = max(frame, Int(elapsed * 30 / 1_000_000_000))
            guard frame < sharpAt + 30 else { break }
            // For late focus, mirror the camera's focus-settled notification.
            if frame >= sharpAt && !wasSharp && sharpAt >= 30 {
                reader.focusSettled()
                wasSharp = true
            }
            let input = frame < sharpAt ? blurred : sharp
            reader.queue.sync { reader.replay(input) }
            frame += 1
        }
        let first = result.read()
        let ms = first.map { (Double($0.0.uptimeNanoseconds) - Double(deadline(sharpAt).uptimeNanoseconds)) / 1e6 }
        print("\(index),\(sharpAt),\(first?.1 == payload ? 1 : 0),\(ms ?? -1)")
    }

    static func main() throws {
        let batch = Int(CommandLine.arguments.last!)!
        for n in 0..<12 {
            let index = batch * 12 + n
            let sharpAt: Int
            switch n {
            case 0, 1: sharpAt = 0
            case 2...9: sharpAt = 4 + ((batch * 8 + n - 2) * 7) % 20
            default: sharpAt = 30 + ((batch * 2 + n - 10) * 7) % 10
            }
            try autoreleasepool { try measure(index: index, sharpAt: sharpAt) }
        }
    }
}
