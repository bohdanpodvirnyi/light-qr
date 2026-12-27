import SwiftUI

struct ScannerView: View {
    @ObservedObject var camera: CameraManager

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if camera.isCameraDenied {
                PermissionView()
            } else if let previewLayer = camera.previewLayer {
                CameraPreview(previewLayer: previewLayer, onResize: camera.updateScanRegion, onFocus: camera.focus)
                    .ignoresSafeArea()

                if let action = camera.action {
                    ResultOverlay(action: action, onDismiss: camera.dismissResult)
                } else if let torchOn = camera.torchOn {
                    Button(action: camera.toggleTorch) {
                        Image(systemName: torchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                            .font(.title2)
                            .foregroundStyle(torchOn ? Color.black : .white)
                            .frame(width: 52, height: 52)
                            .background(torchOn ? Color.yellow : .black.opacity(0.65), in: Circle())
                    }
                    .accessibilityLabel(torchOn ? "Turn off flashlight" : "Turn on flashlight")
                    .padding(.bottom, 24)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
        .preferredColorScheme(.dark)
        .persistentSystemOverlays(.hidden)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            ScanTiming.events.emitEvent("Will enter foreground")
            camera.resetScanner()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            camera.stopSession()
        }
    }
}
