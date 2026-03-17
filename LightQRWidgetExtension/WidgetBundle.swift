import WidgetKit
import SwiftUI

@main
struct LightQRWidgetBundle: WidgetBundle {
    var body: some Widget {
        LockScreenWidget()
        ScanControlWidget()
    }
}
