import Foundation

/// Reads and writes `accounts.json` (no passwords) atomically.
public struct AccountStore: Sendable {
    public static let fileName = "accounts.json"
    public let directory: URL

    /// What was saved from a damaged account list, and where the original was put.
    public struct Recovery: Equatable, Sendable {
        public var kept: Int
        public var lost: Int
        public var copyName: String
    }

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

    public func load() throws -> [Account] { try loadRepairing().accounts }

    /// Missing file → empty. Damaged file → a copy is kept as `accounts.corrupt-<unix>.json`, and every account
    /// that can still be used is recovered.
    /// Throws when the file is there but can't be read (or copied); it must not be saved over then.
    func loadRepairing() throws -> (accounts: [Account], recovery: Recovery?) {
        let data: Data
        do { data = try Data(contentsOf: fileURL) }
        catch CocoaError.fileReadNoSuchFile { return ([], nil) }
        if let accounts = try? Self.decoder.decode([Account].self, from: data) { return (accounts, nil) }

        let entries = (try? JSONSerialization.jsonObject(with: data)) as? [Any] ?? []
        let accounts = entries.compactMap { ($0 as? [String: Any]).flatMap(Self.salvage) }
        let aside = directory.appendingPathComponent("accounts.corrupt-\(Int(Date().timeIntervalSince1970)).json")
        if accounts.isEmpty {
            try FileManager.default.moveItem(at: fileURL, to: aside)
        } else {
            try FileManager.default.copyItem(at: fileURL, to: aside)
            do { try save(accounts) }
            catch {
                try? FileManager.default.removeItem(at: aside)   // the original is untouched; this is retried
                throw error
            }
        }
        return (accounts, Recovery(kept: accounts.count, lost: entries.count - accounts.count, copyName: aside.lastPathComponent))
    }

    /// Needs the id (it links to the saved password), address and username. Any other detail is kept if it's readable.
    private static func salvage(_ entry: [String: Any]) -> Account? {
        func decode(_ d: [String: Any]) -> Account? {
            (try? JSONSerialization.data(withJSONObject: d)).flatMap { try? decoder.decode(Account.self, from: $0) }
        }
        if let intact = decode(entry) { return intact }
        guard let id = (entry["id"] as? String).flatMap(UUID.init(uuidString:)),
              let url = entry["url"] as? String, let username = entry["username"] as? String,
              let blank = try? encoder.encode(Account(id: id, name: URLBuilder.displayHost(url), url: url, username: username)),
              var good = try? JSONSerialization.jsonObject(with: blank) as? [String: Any] else { return nil }
        for (key, value) in entry {
            var next = good
            next[key] = value
            if decode(next) != nil { good = next }
        }
        return decode(good)
    }

    public func save(_ accounts: [Account]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Self.encoder.encode(accounts).write(to: fileURL, options: .atomic)
        // Only this user needs to read it: it holds server addresses and usernames.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
