import SwiftUI

@main
struct LightQRApp: App {
    // Start preparing the camera in parallel with SwiftUI scene creation.
    private let camera: CameraManager

    init() {
        ScanTiming.events.emitEvent("App init")
        camera = CameraManager()
    }

    var body: some Scene {
        WindowGroup {
            ScannerView(camera: camera)
                .onOpenURL { url in
                    guard url.scheme == "lightqr" else { return }
                    ScanTiming.events.emitEvent("Widget URL received")
                    camera.resetScanner()
                }
        }
    }
}
