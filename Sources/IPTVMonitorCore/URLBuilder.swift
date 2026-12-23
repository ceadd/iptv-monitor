import Foundation

public enum URLBuilder {
    /// Base URLs to try, without trailing slash. No scheme given → http first, then https.
    public static func candidateBases(_ raw: String) -> [String] {
        var base = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for pattern in ["/player_api\\.php.*$", "/get\\.php.*$"] {
            base = base.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        if let end = base.firstIndex(where: { $0 == "?" || $0 == "#" }) { base = String(base[..<end]) }
        while base.hasSuffix("/") { base.removeLast() }
        guard !base.isEmpty, base.range(of: "^https?:$", options: [.regularExpression, .caseInsensitive]) == nil else { return [] }
        if base.range(of: "^https?://", options: [.regularExpression, .caseInsensitive]) != nil {
            return [base].filter(isUsable)
        }
        if base.contains("://") { return [] }   // ftp://, rtmp://, …
        return ["http://" + base, "https://" + base].filter(isUsable)
    }

    private static func isUsable(_ base: String) -> Bool {
        guard let c = URLComponents(string: base), let host = c.host, !host.isEmpty else { return false }
        return c.port.map { (1...65535).contains($0) } ?? true
    }

    private static let queryAllowed: CharacterSet = {
        var s = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        s.insert(charactersIn: "-._~")
        return s
    }()

    private static func encode(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: queryAllowed) ?? s
    }

    public static func loginURL(base: String, username: String, password: String) -> URL? {
        URL(string: base + "/player_api.php?username=" + encode(username) + "&password=" + encode(password))
    }

    /// Accepts only http/https links; adds https:// when the scheme is missing.
    public static func normalizeLink(_ raw: String) -> String? {
        let v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return nil }
        if v.range(of: "^https?://\\S+$", options: [.regularExpression, .caseInsensitive]) != nil { return v }
        if v.range(of: "^[\\w.-]+\\.[a-z]{2,}(:\\d+)?(/\\S*)?$", options: [.regularExpression, .caseInsensitive]) != nil {
            return "https://" + v
        }
        return nil
    }

    /// Host (and non-default port) for display on a card.
    public static func displayHost(_ raw: String) -> String {
        guard let first = candidateBases(raw).first,
              let comps = URLComponents(string: first), let host = comps.host, !host.isEmpty else { return raw }
        if let port = comps.port {
            let isDefault = (comps.scheme == "https" && port == 443) || (comps.scheme == "http" && port == 80)
            if !isDefault { return "\(host):\(port)" }
        }
        return host
    }
}
