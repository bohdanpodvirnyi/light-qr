import AVFoundation
import SwiftUI

struct CameraPreview: UIViewRepresentable {
    let previewLayer: AVCaptureVideoPreviewLayer
    let onResize: () -> Void
    let onFocus: (CGPoint) -> Void

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.backgroundColor = .black
        view.previewLayer = previewLayer
        view.onResize = onResize
        view.onFocus = onFocus
        view.addGestureRecognizer(UITapGestureRecognizer(target: view, action: #selector(PreviewView.focus)))
        view.layer.addSublayer(previewLayer)
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        weak var previewLayer: AVCaptureVideoPreviewLayer?
        var onResize: (() -> Void)?
        var onFocus: ((CGPoint) -> Void)?
        private let reticle = CAShapeLayer()

        @objc func focus(_ tap: UITapGestureRecognizer) {
            guard let previewLayer, previewLayer.isPreviewing else { return }
            let point = tap.location(in: self)
            onFocus?(previewLayer.captureDevicePointConverted(fromLayerPoint: point))

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            reticle.path = UIBezierPath(roundedRect: CGRect(x: -32, y: -32, width: 64, height: 64),
                                       cornerRadius: 12).cgPath
            reticle.position = point
            reticle.strokeColor = UIColor.systemYellow.cgColor
            reticle.fillColor = nil
            reticle.lineWidth = 2
            reticle.opacity = 0
            if reticle.superlayer == nil { layer.addSublayer(reticle) }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.duration = 0.85
            reticle.add(fade, forKey: "fade")
            CATransaction.commit()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let previewLayer, previewLayer.frame != bounds else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            previewLayer.frame = bounds
            CATransaction.commit()
            onResize?()
        }
    }
}
