#if !targetEnvironment(simulator)
#error("LightQR benchmark must only run in Simulator")
#endif

import UIKit

// All dates share the Mac's clock with the local page receiver.
enum Timing {
    static var started = Date()
    static var foreground = Date.distantPast
    static var first = true
    static var token = ""
    static var pending = false
    static var received = Date.distantPast
    static var injected = Date.distantPast

    @MainActor static func scan(_ url: URL, camera: CameraManager) {
        guard url.host == "scan", let id = url.query, id.count == 16,
              id.allSatisfy({ $0.isHexDigit }), id != token else { return }
        received = Date()
        token = id
        pending = true
        if UIApplication.shared.applicationState == .active { activate(camera) }
    }

    @MainActor static func activate(_ camera: CameraManager) {
        guard pending else { return }
        pending = false
        camera.replay("http://127.0.0.1:__PORT__/scan/" + token)
    }

    static func record(_ requested: Date) {
        let row: [String: Any] = [
            "id": token, "cold": first, "pid": ProcessInfo.processInfo.processIdentifier,
            "start": (first ? started : foreground).timeIntervalSince1970,
            "link": received.timeIntervalSince1970, "qr": injected.timeIntervalSince1970,
            "request": requested.timeIntervalSince1970
        ]
        first = false
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(token + ".json")
        try? JSONSerialization.data(withJSONObject: row).write(to: file, options: .atomic)
    }
}
