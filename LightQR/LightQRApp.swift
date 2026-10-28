import SwiftUI

@main
struct LightQRApp: App {
    // Keep one camera session alive for the app lifetime.
    @StateObject private var camera = CameraManager()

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
