import AppIntents

struct ScanIntent: AppIntent {
    static var title: LocalizedStringResource = "Scan QR Code"
    static var description: IntentDescription = "Open LightQR and scan a QR code instantly."
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        ScanTiming.events.emitEvent("Scan intent performed")
        return .result()
    }
}
