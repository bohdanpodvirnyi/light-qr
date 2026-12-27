import AppIntents

struct LightQRShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ScanIntent(),
            phrases: [
                "Scan QR with \(.applicationName)",
                "Open \(.applicationName)",
                "Scan with \(.applicationName)"
            ],
            shortTitle: "Scan QR",
            systemImageName: "qrcode.viewfinder"
        )
    }
}
