import Combine
import NetworkExtension
import UIKit

// Each scan owns its completion state, even if the scanner has already restarted.
@MainActor
final class ScanAction: ObservableObject {
    let result: ScanResult
    @Published private(set) var actionMessage: String?
    @Published private(set) var isPerformingAction = false

    init(result: ScanResult) {
        self.result = result
    }

    func perform(present: @escaping (ScanAction) -> Void) {
        switch result {
        case .url(let url):
            openExternalURL(url, failureMessage: "Couldn't open this link") {
                present(self)
            }
            if let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" {
                // The request is already in flight. Build the card only if we're still here.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { present(self) }
                return
            }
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
        present(self)
    }

    private func openExternalURL(_ url: URL, failureMessage: String, onFailure: (() -> Void)? = nil) {
        isPerformingAction = true
        ScanTiming.events.emitEvent("URL requested")
        UIApplication.shared.open(url) { accepted in
            if accepted {
                ScanTiming.events.emitEvent("URL accepted")
            } else {
                ScanTiming.events.emitEvent("URL rejected")
                self.actionMessage = failureMessage
                onFailure?()
            }
            self.isPerformingAction = false
        }
    }

    private func joinWiFi(_ network: WiFiNetwork) {
        isPerformingAction = true
        WiFiConnector.join(network) { outcome in
            self.isPerformingAction = false
            switch outcome {
            case .configured:
                self.actionMessage = "Wi-Fi join requested"
            case .alreadyConnected:
                self.actionMessage = "Already connected"
            case .cancelled:
                self.actionMessage = "Join cancelled"
            case .failed(let message):
                self.actionMessage = message
            }
        }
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
