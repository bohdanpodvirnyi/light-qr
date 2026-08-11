import Foundation

struct WiFiNetwork: Equatable {
    enum Security: Equatable {
        case open
        case wep
        case personal
        case unsupported(String)

        var label: String {
            switch self {
            case .open: "Open network"
            case .wep: "WEP"
            case .personal: "WPA/WPA2/WPA3"
            case .unsupported(let value): value
            }
        }
    }

    let ssid: String
    let password: String
    let security: Security
    let isHidden: Bool
}

struct VerificationCodeSetup: Equatable {
    let issuer: String
    let url: URL
}

enum ScanResult: Equatable {
    case url(URL)
    case wifi(WiFiNetwork)
    case verificationCode(VerificationCodeSetup)
    case passkey
    case unsupported(title: String, message: String)
    case text(String)

    static func parse(_ raw: String) -> ScanResult {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.uppercased().hasPrefix("WIFI:") {
            guard let network = parseWiFiString(trimmed) else {
                return .unsupported(
                    title: "Invalid Wi-Fi Code",
                    message: "The network name is missing or the code is malformed."
                )
            }
            return .wifi(network)
        }

        if trimmed.uppercased().hasPrefix("FIDO:") {
            return .passkey
        }

        let scannedScheme = URL(string: trimmed)?.scheme?.lowercased()
        if scannedScheme == "otpauth" || scannedScheme == "apple-otpauth" {
            guard let setup = parseVerificationCode(trimmed) else {
                return .unsupported(
                    title: "Unsupported Verification Code",
                    message: "Only valid time-based authenticator codes can be added to Passwords."
                )
            }
            return .verificationCode(setup)
        }

        if scannedScheme == "otpauth-migration" {
            return .unsupported(
                title: "Authenticator Transfer Code",
                message: "Open this code with the authenticator app that created it."
            )
        }

        let openableSchemes = ["http", "https", "mailto", "tel", "sms", "facetime", "facetime-audio"]
        if let url = URL(string: trimmed),
           let scheme = url.scheme?.lowercased(),
           openableSchemes.contains(scheme) {
            return .url(url)
        }

        return .text(trimmed)
    }

    private static func parseWiFiString(_ raw: String) -> WiFiNetwork? {
        var body = String(raw.dropFirst(5)) // strip "WIFI:"
        if body.hasSuffix(";;") {
            body = String(body.dropLast(2))
        }

        var params: [String: String] = [:]
        // Split on unescaped semicolons
        for component in splitUnescaped(body, separator: ";") {
            // Split key:value on first unescaped colon
            let pair = splitUnescaped(component, separator: ":", maxSplits: 1)
            if pair.count == 2 {
                params[unescape(pair[0]).uppercased()] = unescape(pair[1])
            }
        }

        guard let ssid = params["S"], !ssid.isEmpty else { return nil }

        let password = params["P"] ?? ""
        let securityValue = params["T"]?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let security: WiFiNetwork.Security
        switch securityValue {
        case nil, "":
            security = password.isEmpty ? .open : .personal
        case "NOPASS":
            security = .open
        case "WEP":
            security = .wep
        case "WPA", "WPA2", "WPA3", "WPA/WPA2", "SAE":
            security = .personal
        case .some(let value):
            security = .unsupported(value)
        }

        let hiddenValue = params["H"]?.lowercased()
        return WiFiNetwork(
            ssid: ssid,
            password: password,
            security: security,
            isHidden: hiddenValue == "true" || hiddenValue == "1"
        )
    }

    private static func parseVerificationCode(_ raw: String) -> VerificationCodeSetup? {
        guard let sourceURL = URL(string: raw),
              let scheme = sourceURL.scheme?.lowercased(),
              scheme == "otpauth" || scheme == "apple-otpauth",
              sourceURL.host?.lowercased() == "totp",
              var components = URLComponents(url: sourceURL, resolvingAgainstBaseURL: false)
        else { return nil }

        let parameters = Dictionary(
            (components.queryItems ?? []).map { ($0.name.lowercased(), $0.value ?? "") },
            uniquingKeysWith: { first, _ in first }
        )
        guard let secret = parameters["secret"], secret.count >= 16 else { return nil }

        let base32Characters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567=")
        guard secret.uppercased().rangeOfCharacter(from: base32Characters.inverted) == nil else { return nil }

        if let digits = parameters["digits"], !digits.isEmpty, digits != "6", digits != "8" {
            return nil
        }
        if let periodValue = parameters["period"], !periodValue.isEmpty {
            guard let period = Int(periodValue), (15...300).contains(period) else { return nil }
        }

        components.scheme = "apple-otpauth"
        guard let passwordManagerURL = components.url else { return nil }

        let label = sourceURL.path.dropFirst().removingPercentEncoding ?? ""
        let serviceName = label.split(separator: ":", maxSplits: 1).first.map(String.init)
        let issuer = parameters["issuer"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayIssuer = issuer.flatMap { $0.isEmpty ? nil : $0 }
            ?? serviceName.flatMap { $0.isEmpty ? nil : $0 }
            ?? "Account"

        return VerificationCodeSetup(issuer: displayIssuer, url: passwordManagerURL)
    }

    private static func splitUnescaped(_ string: String, separator: Character, maxSplits: Int = .max) -> [String] {
        var result: [String] = []
        var current = ""
        var escaped = false
        var splits = 0

        for char in string {
            if escaped {
                current.append(char)
                escaped = false
            } else if char == "\\" {
                current.append(char)
                escaped = true
            } else if char == separator && splits < maxSplits {
                result.append(current)
                current = ""
                splits += 1
            } else {
                current.append(char)
            }
        }
        result.append(current)
        return result
    }

    private static func unescape(_ string: String) -> String {
        string
            .replacingOccurrences(of: "\\;", with: ";")
            .replacingOccurrences(of: "\\:", with: ":")
            .replacingOccurrences(of: "\\,", with: ",")
            .replacingOccurrences(of: "\\\\", with: "\\")
            .replacingOccurrences(of: "\\\"", with: "\"")
    }
}
