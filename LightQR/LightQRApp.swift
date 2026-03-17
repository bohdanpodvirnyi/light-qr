import SwiftUI

@main
struct LightQRApp: App {
    // Pre-warm camera at app init — session starts before first frame renders
    @State private var camera = CameraManager()

    var body: some Scene {
        WindowGroup {
            ScannerView(camera: camera)
                .onOpenURL { url in
                    // Handle lightqr://scan deep link from lock screen widget
                    if url.scheme == "lightqr" {
                        camera.resetScanner()
                    }
                }
        }
    }
}
