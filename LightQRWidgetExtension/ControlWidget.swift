import WidgetKit
import SwiftUI

@available(iOS 18.0, *)
struct ScanControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.lightqr.control") {
            ControlWidgetButton(action: ScanIntent()) {
                Label("Scan QR", systemImage: "qrcode.viewfinder")
            }
        }
        .displayName("Scan QR Code")
        .description("Instantly scan a QR code with LightQR.")
    }
}
