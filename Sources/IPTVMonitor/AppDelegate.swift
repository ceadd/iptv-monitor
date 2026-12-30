import AppKit
import IPTVMonitorCore
import IPTVMonitorUI
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let monitor: Monitor = {
        let network = NetworkStatus()
        return Monitor(store: AccountStore(directory: AccountStore.defaultDirectory),
                       secrets: CachedSecretStore(base: KeychainSecretStore()), checker: XtreamClient(),
                       networkIsUp: { network.isUp })
    }()
    let ui = UIState()
    let updater = Updater()
    private var activity: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // macOS throttles timers in hidden/minimized apps (App Nap). Keep checks on schedule,
        // while still letting the Mac sleep when idle.
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "Monitoring IPTV accounts on a schedule")
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.ui.tick(); self?.monitor.handleWake() }
        }
        letQuitWorkOverDialogs()
        startClock()
        Appearance.apply(UserDefaults.standard.string(forKey: Appearance.key) ?? "system")
        updater.showWindow = { [weak self] in self?.showMainWindow() }
        monitor.start()
        updater.startAutomaticChecks()
        trackDockBadge()
    }

    /// Keeps relative times current: every 30 s regardless of the window, and right away whenever
    /// the app comes to the front or a window becomes active.
    private func startClock() {
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                self?.ui.tick()
            }
        }
        for name in [NSApplication.didBecomeActiveNotification, NSWindow.didBecomeKeyNotification,
                     NSWindow.didDeminiaturizeNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.ui.tick() }
            }
        }
    }

    /// macOS ignores Quit (and logging out) while a form or dialog is attached to a window, unless it's told not to.
    private func letQuitWorkOverDialogs() {
        NotificationCenter.default.addObserver(forName: NSWindow.willBeginSheetNotification, object: nil, queue: .main) { _ in
            // The sheet is attached just after this notification.
            DispatchQueue.main.async {
                for sheet in NSApp.windows.flatMap(\.sheets) { sheet.preventsApplicationTerminationWhenModal = false }
            }
        }
    }

    /// Closing the window keeps the app (and monitoring) running. Quit stops it.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Clicking the Dock icon (or opening the app again from Finder/Spotlight) brings the window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showMainWindow() }
        return true
    }

    func showMainWindow() {
        let main = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }
        if let w = main, w.isMiniaturized {
            w.deminiaturize(nil)          // minimized: just bring it back
        } else if let open = ui.openMainWindow {
            open()                        // closed with the X: let SwiftUI recreate the window
        } else {
            main?.makeKeyAndOrderFront(nil)
        }
        NSApp.activate()
    }

    private func trackDockBadge() {
        withObservationTracking {
            let n = monitor.attentionCount
            NSApp.dockTile.badgeLabel = n > 0 ? String(n) : nil
        } onChange: { [weak self] in
            Task { @MainActor in self?.trackDockBadge() }
        }
    }
}
