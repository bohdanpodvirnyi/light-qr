import NetworkExtension
import SwiftUI

struct ScannerView: View {
    @Environment(\.openURL) private var openURL
    @Bindable var camera: CameraManager
    @State private var showOverlay = false
    @State private var actionMessage: String?
    @State private var isPerformingAction = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if camera.isCameraDenied {
                PermissionView()
            } else {
                CameraPreview(session: camera.session)
                    .ignoresSafeArea()
                    .id("camera-preview")

                if showOverlay, let result = camera.scanResult {
                    ResultOverlay(
                        result: result,
                        message: actionMessage,
                        actionTitle: actionTitle(for: result),
                        isPerformingAction: isPerformingAction,
                        autoDismiss: actionMessage != nil,
                        onAction: { performAction(result) },
                        onDismiss: dismissResult
                    )
                }
            }
        }
        .preferredColorScheme(.dark)
        .persistentSystemOverlays(.hidden)
        .onChange(of: camera.scanResult) { _, newValue in
            guard let result = newValue else { return }
            handleResult(result)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            dismissResult()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            camera.stopSession()
        }
    }

    private func handleResult(_ result: ScanResult) {
        actionMessage = nil
        isPerformingAction = false
        showOverlay = true

        switch result {
        case .wifi(let network):
            if case .unsupported(let security) = network.security {
                actionMessage = "Unsupported Wi-Fi security: \(security)"
            }

        case .url, .verificationCode, .passkey, .unsupported, .text:
            break
        }
    }

    private func actionTitle(for result: ScanResult) -> String? {
        guard actionMessage == nil, !isPerformingAction else { return nil }

        switch result {
        case .wifi(let network):
            if case .unsupported = network.security { return nil }
            return "Join Wi-Fi"
        case .verificationCode:
            return "Add to Passwords"
        case .url(let url):
            switch url.scheme?.lowercased() {
            case "tel": return "Call"
            case "mailto": return "Compose Email"
            case "sms": return "Compose Message"
            case "facetime", "facetime-audio": return "Start FaceTime"
            default: return "Open Link"
            }
        case .text:
            return "Copy"
        case .passkey, .unsupported:
            return nil
        }
    }

    private func performAction(_ result: ScanResult) {
        switch result {
        case .url(let url):
            openExternalURL(url, failureMessage: "Couldn't open this link")
        case .verificationCode(let setup):
            openExternalURL(setup.url, failureMessage: "Couldn't open Passwords")
        case .wifi(let network):
            joinWiFi(network)
        case .text(let value):
            UIPasteboard.general.string = value
            actionMessage = "Copied"
        case .passkey, .unsupported:
            break
        }
    }

    private func openExternalURL(_ url: URL, failureMessage: String) {
        isPerformingAction = true
        openURL(url) { accepted in
            DispatchQueue.main.async {
                isPerformingAction = false
                if !accepted {
                    actionMessage = failureMessage
                }
            }
        }
    }

    private func joinWiFi(_ network: WiFiNetwork) {
        isPerformingAction = true
        WiFiConnector.join(network) { outcome in
            isPerformingAction = false
            switch outcome {
            case .configured:
                actionMessage = "Wi-Fi join requested"
            case .alreadyConnected:
                actionMessage = "Already connected"
            case .cancelled:
                actionMessage = "Join cancelled"
            case .failed(let message):
                actionMessage = message
            }
        }
    }

    private func dismissResult() {
        showOverlay = false
        actionMessage = nil
        isPerformingAction = false
        camera.resetScanner()
    }
}

private enum WiFiJoinOutcome {
    case configured
    case alreadyConnected
    case cancelled
    case failed(String)
}

private enum WiFiConnector {
    static func join(_ network: WiFiNetwork, completion: @escaping (WiFiJoinOutcome) -> Void) {
        let configuration: NEHotspotConfiguration
        switch network.security {
        case .open:
            configuration = NEHotspotConfiguration(ssid: network.ssid)
        case .wep:
            configuration = NEHotspotConfiguration(
                ssid: network.ssid,
                passphrase: network.password,
                isWEP: true
            )
        case .personal:
            configuration = NEHotspotConfiguration(
                ssid: network.ssid,
                passphrase: network.password,
                isWEP: false
            )
        case .unsupported(let security):
            completion(.failed("Unsupported Wi-Fi security: \(security)"))
            return
        }

        configuration.hidden = network.isHidden
        configuration.joinOnce = false

        NEHotspotConfigurationManager.shared.apply(configuration) { error in
            let outcome = outcome(for: error)
            DispatchQueue.main.async {
                completion(outcome)
            }
        }
    }

    private static func outcome(for error: Error?) -> WiFiJoinOutcome {
        guard let error else { return .configured }

        let nsError = error as NSError
        guard nsError.domain == NEHotspotConfigurationErrorDomain else {
            return .failed("Couldn't join Wi-Fi")
        }

        switch nsError.code {
        case NEHotspotConfigurationError.alreadyAssociated.rawValue:
            return .alreadyConnected
        case NEHotspotConfigurationError.userDenied.rawValue:
            return .cancelled
        case NEHotspotConfigurationError.invalidSSID.rawValue:
            return .failed("Invalid Wi-Fi network name")
        case NEHotspotConfigurationError.invalidWPAPassphrase.rawValue,
             NEHotspotConfigurationError.invalidWEPPassphrase.rawValue:
            return .failed("Invalid Wi-Fi password")
        case NEHotspotConfigurationError.pending.rawValue:
            return .failed("Another Wi-Fi request is pending")
        case NEHotspotConfigurationError.applicationIsNotInForeground.rawValue:
            return .failed("Open LightQR and try again")
        case NEHotspotConfigurationError.systemConfiguration.rawValue:
            return .failed("This Wi-Fi network is system-managed")
        default:
            return .failed("Couldn't join Wi-Fi")
        }
    }
}
