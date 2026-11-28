import Foundation

public enum ParsedLogin: Equatable, Sendable {
    case info(AccountInfo)
    case rejected
}

/// A JSON value that may arrive as a string, number, bool or null — Xtream panels mix them freely.
struct LenientValue: Decodable {
    let raw: Any?

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { raw = nil }
        else if let v = try? c.decode(Bool.self) { raw = v }
        else if let v = try? c.decode(Int.self) { raw = v }
        else if let v = try? c.decode(Double.self) { raw = v }
        else if let v = try? c.decode(String.self) { raw = v }
        else { raw = nil }  // arrays/objects: ignore
    }

    var stringValue: String? {
        switch raw {
        case let s as String: return s
        case let i as Int: return String(i)
        case let d as Double: return String(d)
        case let b as Bool: return b ? "1" : "0"
        default: return nil
        }
    }

    var intValue: Int? {
        switch raw {
        case let i as Int: return i
        case let d as Double: return Int(d)
        case let b as Bool: return b ? 1 : 0
        case let s as String:
            let t = s.trimmingCharacters(in: .whitespaces)
            return Int(t) ?? Double(t).map { Int($0) }
        default: return nil
        }
    }

    var boolValue: Bool {
        switch raw {
        case let b as Bool: return b
        case let s as String: return ["1", "true", "yes"].contains(s.lowercased())
        default: return (intValue ?? 0) != 0
        }
    }
}

private struct LoginEnvelope: Decodable {
    let userInfo: [String: LenientValue]?

    enum CodingKeys: String, CodingKey { case userInfo = "user_info" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // user_info may be an object, an empty array, or missing.
        userInfo = try? c.decodeIfPresent([String: LenientValue].self, forKey: .userInfo)
    }
}

public enum XtreamParser {
    static func looksLikeHTML(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("<") { return true }
        let head = t.prefix(2048).lowercased()
        return head.contains("<html") || head.contains("<!doctype") || head.contains("<head")
    }

    public static func parse(_ data: Data) throws(CheckError) -> ParsedLogin {
        let text = String(decoding: data, as: UTF8.self)
        // A web page instead of JSON means a firewall/Cloudflare/"access denied" page. Those pages
        // usually contain braces (CSS, scripts), so this is decided only after JSON parsing fails.
        let notAccountData: CheckError = looksLikeHTML(text) ? .blocked : .unexpectedResponse
        guard let start = text.firstIndex(of: "{") else { throw notAccountData }
        let json = Data(text[start...].utf8)
        let envelope: LoginEnvelope
        do { envelope = try JSONDecoder().decode(LoginEnvelope.self, from: json) }
        catch { throw notAccountData }

        guard let ui = envelope.userInfo, !ui.isEmpty else { return .rejected }
        let auth = ui["auth"]?.intValue
        if auth == 0 { return .rejected }

        var status = ui["status"]?.stringValue?.trimmingCharacters(in: .whitespaces) ?? ""
        if status.isEmpty {
            guard auth == 1 else { return .rejected }
            status = "Active"
        }
        var expires: Date?
        if let e = ui["exp_date"]?.intValue, e > 0 {
            expires = Date(timeIntervalSince1970: TimeInterval(e))
        }
        return .info(AccountInfo(
            status: status,
            expiresAt: expires,
            activeConnections: ui["active_cons"]?.intValue,
            maxConnections: ui["max_connections"]?.intValue,
            isTrial: ui["is_trial"]?.boolValue ?? false,
            createdAt: (ui["created_at"]?.intValue).flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil }))
    }
}
