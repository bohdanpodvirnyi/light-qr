import CoreImage
import Vision

// Confine the detector to the video delegate's queue. Reuse it across early frames.
final class QuickQRReader {
    private let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                      options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])

    func decode(_ image: CIImage) -> [String] {
        detector?.features(in: image).compactMap { ($0 as? CIQRCodeFeature)?.messageString } ?? []
    }
}

// One pass per sampled frame. Smoothing helps noisy codes but erases small modules.
enum QRDecoder: String, CaseIterable {
    case denoise, fineDetail, original, motion

    func decode(_ frame: CIImage) throws -> [String] {
        let image: CIImage
        switch self {
        case .denoise:
            image = frame.clampedToExtent().applyingGaussianBlur(sigma: 1.45)
                .cropped(to: frame.extent)
                .applyingFilter("CIGammaAdjust", parameters: ["inputPower": 0.55])
        case .fineDetail, .motion:
            image = frame.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [
                kCIInputRadiusKey: self == .fineDetail ? 1.5 : 4.0,
                kCIInputIntensityKey: self == .fineDetail ? 3.0 : 4.0
            ]).cropped(to: frame.extent)
        case .original:
            image = frame
        }

        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try VNImageRequestHandler(ciImage: image).perform([request])
        return request.results?.compactMap(\.payloadStringValue) ?? []
    }
}
