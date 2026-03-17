import AppIntents

struct ScanIntent: AppIntent {
    static var title: LocalizedStringResource = "Scan QR Code"
    static var description: IntentDescription = "Open LightQR and scan a QR code instantly."
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        .result()
    }
}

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
