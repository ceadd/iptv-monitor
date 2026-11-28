// Renders the README screenshots using FICTIONAL demo accounts.
//
//   swift run Screenshots [output-dir]     (default: docs/screenshots)
//
// Everything here is made up: hosts use the reserved `.example` domains (RFC 2606) and the
// documentation IP range 203.0.113.0/24 (RFC 5737), so no real provider can appear. The tool
// runs in its own process with a throwaway data folder and an in-memory password store —
// it never reads or writes your real accounts or Keychain.

import AppKit
import IPTVMonitorCore
import IPTVMonitorUI
import SwiftUI

// MARK: Demo data

let now = Date()
let day: TimeInterval = 86_400

func snap(_ status: String, expiresIn days: Double?, cons: Int, max: Int, ms: Int, trial: Bool = false,
          createdDaysAgo: Double = 153, checkedMinutesAgo: Double = 4) -> Snapshot {
    Snapshot(info: AccountInfo(status: status, expiresAt: days.map { now + $0 * day },
                               activeConnections: cons, maxConnections: max, isTrial: trial,
                               createdAt: now - createdDaysAgo * day),
             latencyMs: ms, checkedAt: now - checkedMinutesAgo * 60)
}

func session(daysAgo: Double, hours: Double, peak: Int = 1) -> ActivitySession {
    let start = now - daysAgo * day
    return ActivitySession(start: start, end: start + hours * 3600, peak: peak)
}

func demoAccounts() -> [Account] {
    var living = Account(name: "Living Room", url: "http://tv.provider-one.example:8080", username: "demo1")
    living.lastGood = snap("Active", expiresIn: 212, cons: 1, max: 2, ms: 412)
    living.sessions = [ActivitySession(start: now - 95 * 60, end: now - 4 * 60, peak: 1),
                       session(daysAgo: 1.2, hours: 2.5, peak: 2),
                       session(daysAgo: 2.1, hours: 1.5),
                       session(daysAgo: 3.3, hours: 0.75),
                       session(daysAgo: 4.0, hours: 3),
                       session(daysAgo: 5.4, hours: 1.25, peak: 2),
                       session(daysAgo: 6.2, hours: 2),
                       session(daysAgo: 8.1, hours: 0.5),
                       session(daysAgo: 9.3, hours: 4, peak: 2),
                       session(daysAgo: 11.2, hours: 1)]

    var cottage = Account(name: "Cottage", url: "https://streamhost.example", username: "demo2",
                          customizeLink: "https://streamhost.example/account")
    cottage.lastGood = snap("Active", expiresIn: 9.5, cons: 0, max: 1, ms: 1340, createdDaysAgo: 355)
    cottage.userAgent = "DemoPlayer/2.1"
    cottage.sessions = [session(daysAgo: 3, hours: 2)]

    var office = Account(name: "Office Backup", url: "203.0.113.24:2095", username: "demo3")
    office.lastGood = snap("Expired", expiresIn: -12, cons: 0, max: 1, ms: 688, createdDaysAgo: 377)
    office.sessions = [session(daysAgo: 19, hours: 1)]

    var bedroom = Account(name: "Bedroom", url: "http://panel.example.org", username: "demo4")
    bedroom.lastGood = snap("Active", expiresIn: nil, cons: 0, max: 3, ms: 655, createdDaysAgo: 61, checkedMinutesAgo: 34)
    bedroom.failureStreak = 1
    bedroom.lastError = CheckError.timeout.message
    bedroom.sessions = [session(daysAgo: 0.3, hours: 1.2)]

    var trial = Account(name: "Trial Line", url: "http://trial.provider-two.example", username: "demo5")
    trial.lastGood = snap("Active", expiresIn: 2.4, cons: 0, max: 1, ms: 289, trial: true, createdDaysAgo: 0.6)

    var old = Account(name: "Old Service", url: "http://iptv.example.net", username: "demo6")
    old.failureStreak = 2
    old.lastError = CheckError.blocked.message

    var all = [living, cottage, office, bedroom, trial, old]
    for i in all.indices { all[i].lastAttemptAt = now - 4 * 60 }
    return all
}

/// Never actually called (demo data is fresh), but Monitor needs a checker.
struct OfflineChecker: AccountChecker {
    func check(url: String, username: String, password: String, userAgent: String) async -> CheckOutcome { .failure(.timeout) }
}

// MARK: Rendering

/// A window that may live off-screen so nothing flashes on the user's display.
final class OffscreenWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    // Render controls in their active (key window) style without activating the app.
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var canBecomeKey: Bool { true }
}

@MainActor
func render<V: View>(_ view: V, size: CGSize, title: String?, appearance: NSAppearance.Name,
                     to url: URL) throws {
    NSApp.appearance = NSAppearance(named: appearance)
    let host = NSHostingView(rootView: view)
    host.sceneBridgingOptions = [.toolbars, .title]
    let style: NSWindow.StyleMask = title == nil ? [.borderless] : [.titled, .closable, .miniaturizable, .resizable]
    let window = OffscreenWindow(contentRect: CGRect(origin: CGPoint(x: -10_000, y: -10_000), size: size),
                                 styleMask: style, backing: .buffered, defer: false)
    window.title = title ?? ""
    window.contentView = host
    window.isReleasedWhenClosed = false
    window.orderFrontRegardless()
    RunLoop.main.run(until: Date() + 1.0)  // let SwiftUI lay out and draw
    window.makeFirstResponder(nil)         // no focused/selected text field in the shot
    RunLoop.main.run(until: Date() + 0.5)

    let frameView = window.contentView!.superview!  // includes title bar + toolbar
    guard let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) else { throw CocoaError(.fileWriteUnknown) }
    frameView.cacheDisplay(in: frameView.bounds, to: rep)
    window.close()

    try framed(rep, scale: window.backingScaleFactor).write(to: url)
    print("✓ \(url.lastPathComponent)  (\(rep.pixelsWide)×\(rep.pixelsHigh))")
}

/// Rounded corners + soft drop shadow on a transparent canvas, like a macOS window screenshot.
func framed(_ rep: NSBitmapImageRep, scale: CGFloat) -> Data {
    let w = CGFloat(rep.pixelsWide), h = CGFloat(rep.pixelsHigh)
    let pad = 40 * scale
    let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(w + 2 * pad), pixelsHigh: Int(h + 2 * pad),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
    let ctx = NSGraphicsContext.current!.cgContext
    let rect = CGRect(x: pad, y: pad, width: w, height: h)
    let path = CGPath(roundedRect: rect, cornerWidth: 12 * scale, cornerHeight: 12 * scale, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -8 * scale), blur: 28 * scale,
                  color: NSColor.black.withAlphaComponent(0.28).cgColor)
    ctx.addPath(path); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(path); ctx.clip()
    ctx.draw(rep.cgImage!, in: rect)
    ctx.resetClip()
    ctx.addPath(path); ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.12).cgColor)
    ctx.setLineWidth(1 * scale); ctx.strokePath()
    NSGraphicsContext.restoreGraphicsState()
    return out.representation(using: .png, properties: [:])!
}

// MARK: Main

let app = NSApplication.shared
app.setActivationPolicy(.accessory)  // no Dock icon

let outDir = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first { !$0.hasPrefix("-") } ?? "docs/screenshots", isDirectory: true)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

// Throwaway data folder + in-memory secrets: the real app's data is never touched.
let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("iptv-screens-\(UUID().uuidString)")
let store = AccountStore(directory: scratch)
let secrets = InMemorySecretStore()
let accounts = demoAccounts()
try store.save(accounts)
for a in accounts { try secrets.setPassword("demo-password", for: a.id) }
let suite = "iptv-screens-\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suite)!
defaults.set(30, forKey: Monitor.intervalKey)

let monitor = Monitor(store: store, secrets: secrets, checker: OfflineChecker(), defaults: defaults)
monitor.start()
let ui = UIState()
let updater = Updater(defaults: defaults)   // never started: no network calls from the screenshot tool

struct Dashboard: View {
    let monitor: Monitor
    let ui: UIState
    var body: some View {
        ContentView().environment(monitor).environment(ui).environment(updater)
    }
}

let dashSize = CGSize(width: 1100, height: 720)
try render(Dashboard(monitor: monitor, ui: ui), size: dashSize, title: "IPTV Monitor",
           appearance: .aqua, to: outDir.appendingPathComponent("dashboard-light.png"))
try render(Dashboard(monitor: monitor, ui: ui), size: dashSize, title: "IPTV Monitor",
           appearance: .darkAqua, to: outDir.appendingPathComponent("dashboard-dark.png"))

// Recent-activity popover (opened from a card's "Last online").
let living = monitor.accounts[0]
try render(ActivityPopover(account: living, now: now).background(Color(nsColor: .windowBackgroundColor)),
           size: CGSize(width: 380, height: 400), title: nil, appearance: .aqua,
           to: outDir.appendingPathComponent("activity.png"))

// Diagnostic: run the real updater against the real latest GitHub release, installing into a
// throwaway copy of the app (given as the second argument) with relaunch disabled.
if let i = CommandLine.arguments.firstIndex(of: "--check-update"), i + 1 < CommandLine.arguments.count {
    let target = URL(fileURLWithPath: CommandLine.arguments[i + 1])
    let u = Updater(defaults: defaults, currentVersion: "0.0.1", installLocation: target,
                    relaunch: { print("relaunch requested for \($0.path)") })
    let started = Date()
    Task { @MainActor in
        await u.check(userInitiated: true)
        print("check → \(u.state)")
        await u.install()
        print("install → \(u.state)")
        u.log.forEach { print("  " + $0) }
        exit(0)
    }
    while Date().timeIntervalSince(started) < 150 { RunLoop.main.run(until: Date() + 1) }
    print("✘ still running after 150 s, state: \(u.state)")
    u.log.forEach { print("  " + $0) }
    exit(1)
}

// Self-check: cards must follow the shared clock — a stale clock (window reopened after hours) has to
// be corrected by a tick. Renders a card at a clock 12 h behind, then ticks, and compares the pixels.
if CommandLine.arguments.contains("--check-clock") {
    var acct = monitor.accounts[1]          // "Cottage": last online a few days ago
    acct.sessions = [ActivitySession(start: now - 19 * 3600, end: now - 18 * 3600, peak: 1)]
    let host = NSHostingView(rootView: AccountCard(account: acct).environment(monitor).environment(ui).frame(width: 360).padding(20))
    let w = OffscreenWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: 400, height: 420),
                            styleMask: [.titled], backing: .buffered, defer: false)
    w.contentView = host
    w.orderFrontRegardless()
    func snapshot() -> Data {
        RunLoop.main.run(until: Date() + 0.6)
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])!
    }
    ui.tick(to: now - 12 * 3600)            // what a stale card clock looked like
    let stale = snapshot()
    try stale.write(to: outDir.appendingPathComponent("clock-stale.png"))
    ui.tick()                               // what opening the window / activating the app now does
    let fresh = snapshot()
    try fresh.write(to: outDir.appendingPathComponent("clock-fresh.png"))
    print(stale != fresh ? "✓ clock check: card redrew after tick" : "✘ clock check: card did not change")
    exit(stale != fresh ? 0 : 1)
}

// Self-check: pressing "Last online" on a card must open the activity popover.
if CommandLine.arguments.contains("--check-popover") {
    let host = NSHostingView(rootView: AccountCard(account: living).environment(monitor).environment(ui).frame(width: 360).padding(20))
    let w = OffscreenWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: 400, height: 420),
                            styleMask: [.titled], backing: .buffered, defer: false)
    w.contentView = host
    w.orderFrontRegardless()
    RunLoop.main.run(until: Date() + 1)
    let before = NSApp.windows.count
    ui.activityAccount = living.id   // what the "Last online" button does
    RunLoop.main.run(until: Date() + 1)
    print("windows:", NSApp.windows.map { String(describing: type(of: $0)) + ($0.isVisible ? "(visible)" : "") })
    let opened = NSApp.windows.contains { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
    print(opened ? "✓ popover check: activity popover opened" : "✘ popover check: nothing opened (windows \(before) → \(NSApp.windows.count))")
    exit(opened ? 0 : 1)
}

// Add-account sheet, pre-filled with fictional values.
struct FilledForm: View {
    let monitor: Monitor
    var body: some View {
        AccountForm(accountID: monitor.accounts[1].id).environment(monitor)
            .background(Color(nsColor: .windowBackgroundColor))
    }
}
try render(FilledForm(monitor: monitor), size: CGSize(width: 520, height: 370), title: nil,
           appearance: .aqua, to: outDir.appendingPathComponent("edit-account.png"))

try render(SettingsView().environment(monitor).environment(updater), size: CGSize(width: 500, height: 520), title: "Settings",
           appearance: .aqua, to: outDir.appendingPathComponent("settings.png"))

try? FileManager.default.removeItem(at: scratch)
defaults.removePersistentDomain(forName: suite)
exit(0)
