import WidgetKit
import SwiftUI

@main
struct LightQRWidgetBundle: WidgetBundle {
    var body: some Widget {
        LockScreenWidget()
        if #available(iOS 18.0, *) {
            ScanControlWidget()
        }
    }
}
