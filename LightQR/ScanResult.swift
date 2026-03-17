import Foundation

enum ScanResult: Equatable {
    case url(URL)
    case wifi(ssid: String, password: String)
    case text(String)

    var isURL: Bool {
        if case .url = self { return true }
        return false
    }

    static func parse(_ raw: String) -> ScanResult {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        let openableSchemes = ["http", "https", "mailto", "tel"]
        if let url = URL(string: trimmed),
           let scheme = url.scheme?.lowercased(),
           openableSchemes.contains(scheme) {
            return .url(url)
        }

        // WiFi: WIFI:T:WPA;S:MyNetwork;P:MyPassword;;
        if trimmed.uppercased().hasPrefix("WIFI:") {
            let params = parseWifiString(trimmed)
            let ssid = params["S"] ?? "Unknown"
            let password = params["P"] ?? ""
            return .wifi(ssid: ssid, password: password)
        }

        return .text(trimmed)
    }

    /// Parse WiFi QR string per ZXing spec, handling \; \: \\ escapes
    private static func parseWifiString(_ raw: String) -> [String: String] {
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
        return params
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
            .replacingOccurrences(of: "\\\\", with: "\\")
            .replacingOccurrences(of: "\\\"", with: "\"")
    }
}
