import Foundation
import Testing
@testable import IPTVMonitorCore

private let releaseJSON = """
{"tag_name":"v1.3.0","name":"v1.3.0","draft":false,"prerelease":false,
 "html_url":"https://github.com/ceadd/iptv-monitor/releases/tag/v1.3.0",
 "body":"## What's new\\n- Faster checks",
 "assets":[
   {"name":"notes.txt","browser_download_url":"https://github.com/ceadd/iptv-monitor/releases/download/v1.3.0/notes.txt"},
   {"name":"IPTV-Monitor-1.3.0.zip","browser_download_url":"https://github.com/ceadd/iptv-monitor/releases/download/v1.3.0/IPTV-Monitor-1.3.0.zip"}
 ]}
"""

@Suite struct UpdateCheckTests {
    @Test func parsesRelease() throws {
        let r = try UpdateCheck.parse(Data(releaseJSON.utf8))
        #expect(r.version == "1.3.0")
        #expect(r.notes == "## What's new\n- Faster checks")
        #expect(r.pageURL.absoluteString == "https://github.com/ceadd/iptv-monitor/releases/tag/v1.3.0")
        #expect(r.downloadURL?.lastPathComponent == "IPTV-Monitor-1.3.0.zip")
    }

    @Test func rejectsNonGitHubDownload() throws {
        let evil = releaseJSON.replacingOccurrences(of: "https://github.com/ceadd/iptv-monitor/releases/download/v1.3.0/IPTV", with: "https://evil.example/IPTV")
        #expect(try UpdateCheck.parse(Data(evil.utf8)).downloadURL == nil)
        let http = releaseJSON.replacingOccurrences(of: "https://github.com/ceadd/iptv-monitor/releases/download/v1.3.0/IPTV", with: "http://github.com/x/IPTV")
        #expect(try UpdateCheck.parse(Data(http.utf8)).downloadURL == nil)
    }

    @Test func garbageThrows() {
        #expect(throws: (any Error).self) { try UpdateCheck.parse(Data("nope".utf8)) }
    }

    @Test func versionCompare() {
        #expect(UpdateCheck.isNewer("1.2.0", than: "1.1.2"))
        #expect(UpdateCheck.isNewer("v1.10.0", than: "1.9.9"))
        #expect(UpdateCheck.isNewer("2.0", than: "1.99.99"))
        #expect(!UpdateCheck.isNewer("1.1.2", than: "1.1.2"))
        #expect(!UpdateCheck.isNewer("1.1.1", than: "1.1.2"))
        #expect(!UpdateCheck.isNewer("1.1", than: "1.1.0"))
        #expect(!UpdateCheck.isNewer("garbage", than: "1.0.0"))
    }
}

@Suite struct UpdateInstallerTests {
    /// Builds a minimal fake .app bundle and zips it like build.sh does.
    private func makeZip(bundleID: String, version: String) throws -> (zip: URL, dir: URL) {
        let dir = tempDir()
        let app = dir.appendingPathComponent("IPTV Monitor.app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: app.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleIdentifier": bundleID, "CFBundleShortVersionString": version]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Info.plist"))
        try Data("binary-\(version)".utf8).write(to: app.appendingPathComponent("MacOS/IPTVMonitor"))
        let zip = dir.appendingPathComponent("update.zip")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-c", "-k", "--keepParent", dir.appendingPathComponent("IPTV Monitor.app").path, zip.path]
        try p.run(); p.waitUntilExit()
        try FileManager.default.removeItem(at: dir.appendingPathComponent("IPTV Monitor.app"))
        return (zip, dir)
    }

    @Test func extractsAndValidates() throws {
        let (zip, _) = try makeZip(bundleID: AppInfo.bundleID, version: "9.9.9")
        let app = try UpdateInstaller.extract(zip: zip, expectedVersion: "9.9.9", into: tempDir())
        #expect(app.lastPathComponent == "IPTV Monitor.app")
    }

    @Test func rejectsWrongBundleID() throws {
        let (zip, _) = try makeZip(bundleID: "com.someone.else", version: "9.9.9")
        #expect(throws: UpdateError.self) { try UpdateInstaller.extract(zip: zip, expectedVersion: "9.9.9", into: tempDir()) }
    }

    @Test func rejectsWrongVersion() throws {
        let (zip, _) = try makeZip(bundleID: AppInfo.bundleID, version: "1.0.0")
        #expect(throws: UpdateError.self) { try UpdateInstaller.extract(zip: zip, expectedVersion: "9.9.9", into: tempDir()) }
    }

    @Test func clearsQuarantineFlag() throws {
        let (zip, _) = try makeZip(bundleID: AppInfo.bundleID, version: "9.9.9")
        let app = try UpdateInstaller.extract(zip: zip, expectedVersion: "9.9.9", into: tempDir())
        let bin = app.appendingPathComponent("Contents/MacOS/IPTVMonitor").path
        func xattrs() -> String {
            let p = Process(); let pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/xattr"); p.arguments = [bin]; p.standardOutput = pipe
            try? p.run(); p.waitUntilExit()
            return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        }
        let set = Process()
        set.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        set.arguments = ["-w", "com.apple.quarantine", "0081;00000000;Safari;", bin]
        try set.run(); set.waitUntilExit()
        #expect(xattrs().contains("com.apple.quarantine"))
        UpdateInstaller.clearQuarantine(app)
        #expect(!xattrs().contains("com.apple.quarantine"))
    }

    @Test func replacesAppInPlace() throws {
        let (zip, _) = try makeZip(bundleID: AppInfo.bundleID, version: "9.9.9")
        let installDir = tempDir()
        let current = installDir.appendingPathComponent("IPTV Monitor.app")
        try FileManager.default.createDirectory(at: current.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        try Data("old".utf8).write(to: current.appendingPathComponent("Contents/MacOS/IPTVMonitor"))

        let new = try UpdateInstaller.extract(zip: zip, expectedVersion: "9.9.9", into: UpdateInstaller.stagingDirectory(near: current))
        try UpdateInstaller.replace(appAt: current, with: new)
        let bin = try String(contentsOf: current.appendingPathComponent("Contents/MacOS/IPTVMonitor"), encoding: .utf8)
        #expect(bin == "binary-9.9.9")
        #expect(try FileManager.default.contentsOfDirectory(atPath: installDir.path) == ["IPTV Monitor.app"])
    }
}
