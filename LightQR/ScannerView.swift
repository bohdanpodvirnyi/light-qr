import SwiftUI

struct ScannerView: View {
    @Environment(\.openURL) private var openURL
    @Bindable var camera: CameraManager
    @State private var showOverlay = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if camera.isCameraDenied {
                PermissionView()
            } else {
                CameraPreview(session: camera.session)
                    .ignoresSafeArea()
                    .id("camera-preview")

                if showOverlay, let result = camera.scanResult {
                    ResultOverlay(result: result) {
                        showOverlay = false
                        camera.resetScanner()
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .persistentSystemOverlays(.hidden)
        .onChange(of: camera.scanResult) { _, newValue in
            guard let result = newValue else { return }
            handleResult(result)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            camera.resetScanner()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            camera.stopSession()
        }
    }

    private func handleResult(_ result: ScanResult) {
        switch result {
        case .url(let url):
            openURL(url)
            // Reset happens via willEnterForegroundNotification when user returns

        case .wifi(_, let password):
            UIPasteboard.general.string = password
            showOverlay = true

        case .text(let value):
            UIPasteboard.general.string = value
            showOverlay = true
        }
    }
}
