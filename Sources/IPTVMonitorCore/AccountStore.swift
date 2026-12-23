import Foundation

/// Reads and writes `accounts.json` (no passwords) atomically.
public struct AccountStore: Sendable {
    public static let fileName = "accounts.json"
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    public static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("IPTV Monitor", isDirectory: true)
    }

    var fileURL: URL { directory.appendingPathComponent(Self.fileName) }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .secondsSince1970
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()

    public var exists: Bool { FileManager.default.fileExists(atPath: fileURL.path) }

    /// Missing file → empty. Damaged file → set aside as `accounts.corrupt-<unix>.json`, never silently overwritten.
    /// Throws when the file is there but can't be read (or set aside); it must not be saved over then.
    public func load() throws -> [Account] {
        let data: Data
        do { data = try Data(contentsOf: fileURL) }
        catch CocoaError.fileReadNoSuchFile { return [] }
        do {
            return try Self.decoder.decode([Account].self, from: data)
        } catch {
            let aside = directory.appendingPathComponent("accounts.corrupt-\(Int(Date().timeIntervalSince1970)).json")
            try FileManager.default.moveItem(at: fileURL, to: aside)
            return []
        }
    }

    public func save(_ accounts: [Account]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Self.encoder.encode(accounts).write(to: fileURL, options: .atomic)
        // Only this user needs to read it: it holds server addresses and usernames.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
