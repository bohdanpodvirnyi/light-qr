import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

// Deterministic synthetic camera inputs. One QR per frame, no app actions.
@main
struct Optics {
    static let context = CIContext()
    static let firstRead = CommandLine.arguments.dropFirst().first == "--first-read"
    static let width = firstRead ? 1920 : 960
    static let height = firstRead ? 1080 : 540
    static let bounds = CGRect(x: 0, y: 0, width: width, height: height)
    enum Scene: String, CaseIterable {
        case clear, dim, grain, shadow, blur, motion, glare, distant
    }

    static func frame(_ scene: Scene, _ index: Int, _ payload: String) -> CIImage {
        let generator = CIFilter.qrCodeGenerator()
        generator.message = Data(payload.utf8)
        generator.correctionLevel = "M"
        let qr = generator.outputImage!
        let step = Double(index % 6)
        let normalScale = firstRead ? 4 + index % 9 : 5 + index % 4
        let scale = scene == .distant ? 1.45 + 0.27 * step : Double(normalScale)
        let size = scale * qr.extent.width
        let x = Double(width) / 2 + Double(index % 3 - 1) * (firstRead ? 328 : 147)
        let y = Double(height) / 2 + (index < 24 ? 0 : 22)
        let white = CIImage(color: .white).cropped(to: bounds)
        let base = qr.samplingNearest()
            .transformed(by: CGAffineTransform(translationX: -qr.extent.midX, y: -qr.extent.midY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(rotationAngle: Double(index % 5 - 2) * 0.09))
            .transformed(by: CGAffineTransform(translationX: x, y: y))
            .composited(over: white)
        let radius = scene == .blur ? scale * (0.22 + 0.08 * step) : 0.65
        var image = base.clampedToExtent().applyingGaussianBlur(sigma: radius)
        if scene == .motion {
            image = image.applyingFilter("CIMotionBlur", parameters: [
                kCIInputRadiusKey: scale * (0.3 + 0.13 * step), kCIInputAngleKey: 0.28
            ])
        }
        var pixels = [UInt8](repeating: 0, count: width * height)
        let space = CGColorSpaceCreateDeviceGray()
        context.render(image, toBitmap: &pixels, rowBytes: width, bounds: bounds, format: .L8, colorSpace: space)
        var seed = UInt64(index + 1)
        for i in pixels.indices {
            let u = (Double(i % width) - x) / size
            let v = (Double(i / width) - y) / size
            var value = 25 + 195 * Double(pixels[i]) / 255
            var noise = 4.0
            switch scene {
            case .dim:
                value = 6 + value * (0.04 + 0.031 * step)
                noise = 9
            case .grain:
                value = 8 + value * (0.055 + 0.02 * step)
                noise = 23
            case .shadow:
                value = 12 + value * (0.05 + 0.025 * step + 0.78 / (1 + exp(-14 * (u + v * 0.4))))
            case .glare:
                let spot = (u + 0.28) * (u + 0.28) + (v - 0.29) * (v - 0.29)
                value += (150 + step * 22) * exp(-spot * 12)
            default: break
            }
            seed = seed &* 6364136223846793005 &+ 1
            value += noise * (Double(seed >> 48) / 32768 - 1)
            pixels[i] = UInt8(clamping: Int(value.rounded()))
        }
        return CIImage(bitmapData: Data(pixels), bytesPerRow: width, size: bounds.size,
                       format: .L8, colorSpace: space)
    }

    static let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: context,
                                     options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])!

    // Run each decoder in its own process to isolate first-use overhead.
    static func measureFirstRead(_ method: String, batch: Int) throws {
        var quickReader: QuickQRReader?
        for n in 0..<13 {
            try autoreleasepool {
                let index = batch * 13 + n
                let scene: Scene = n >= 9 ? .distant : .clear
                let payload = "https://example.org/" + String(repeating: "q", count: index % 7 * 6) + String(index)
                let input = frame(scene, index, payload)
                var destination: CVPixelBuffer?
                let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
                CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                                    attrs, &destination)
                guard let buffer = destination else { throw CocoaError(.coderInvalidValue) }
                context.render(input, to: buffer)
                let start = DispatchTime.now().uptimeNanoseconds
                let image = CIImage(cvPixelBuffer: buffer)
                let results: [String]
                if method == "quick" {
                    if quickReader == nil { quickReader = QuickQRReader() }
                    results = quickReader!.decode(image)
                } else if let decoder = QRDecoder(rawValue: method) {
                    results = try decoder.decode(image)
                } else {
                    throw CocoaError(.coderInvalidValue)
                }
                let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
                let phase = n == 0 ? "first" : n < 9 ? "warm" : "small"
                print("\(method),\(batch),\(phase),\(results == [payload] ? 1 : 0),\(ms)")
            }
        }
    }

    static func main() throws {
        if firstRead {
            guard CommandLine.arguments.count == 4, let batch = Int(CommandLine.arguments[3]) else {
                throw CocoaError(.coderInvalidValue)
            }
            try measureFirstRead(CommandLine.arguments[2], batch: batch)
            return
        }
        print("scene,index,decoder,correct,wrong,ms")
        for scene in Scene.allCases {
            for index in 0..<48 {
                try autoreleasepool {
                    let host = index < 24 ? "example.org/" : "example.net/books/"
                    let payload = "https://" + host + String(repeating: "q", count: index % 7 * 6) + String(index)
                    let input = frame(scene, index, payload)
                    for decoder in QRDecoder.allCases + [nil] {
                        let start = DispatchTime.now().uptimeNanoseconds
                        let results = try decoder?.decode(input) ?? detector.features(in: input)
                            .compactMap { ($0 as? CIQRCodeFeature)?.messageString }
                        let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
                        let correct = results.contains(payload) ? 1 : 0
                        let wrong = results.contains(where: { $0 != payload }) ? 1 : 0
                        print("\(scene.rawValue),\(index),\(decoder?.rawValue ?? "coreimage"),\(correct),\(wrong),\(ms)")
                    }
                }
            }
        }
    }
}
