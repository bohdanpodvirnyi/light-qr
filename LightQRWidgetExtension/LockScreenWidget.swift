import WidgetKit
import SwiftUI

struct LockScreenWidget: Widget {
    let kind = "com.lightqr.lockscreen"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: LockScreenProvider()) { _ in
            LockScreenWidgetView()
        }
        .configurationDisplayName("Scan QR")
        .description("Quick access to QR scanner.")
        .supportedFamilies([.accessoryCircular])
    }
}

struct LockScreenProvider: TimelineProvider {
    func placeholder(in context: Context) -> SimpleEntry {
        SimpleEntry(date: .now)
    }

    func getSnapshot(in context: Context, completion: @escaping (SimpleEntry) -> Void) {
        completion(SimpleEntry(date: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SimpleEntry>) -> Void) {
        let entry = SimpleEntry(date: .now)
        completion(Timeline(entries: [entry], policy: .never))
    }
}

struct SimpleEntry: TimelineEntry {
    let date: Date
}

struct LockScreenWidgetView: View {
    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            Image(systemName: "qrcode.viewfinder")
                .font(.title)
        }
        .widgetURL(URL(string: "lightqr://scan"))
    }
}
