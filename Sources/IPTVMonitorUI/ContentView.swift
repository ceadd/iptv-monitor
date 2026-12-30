import AppKit
import IPTVMonitorCore
import SwiftUI

public struct ContentView: View {
    public init() {}
    @Environment(Monitor.self) private var monitor
    @Environment(UIState.self) private var ui
    @Environment(Updater.self) private var updater
    @Environment(\.openWindow) private var openWindow

    public var body: some View {
        @Bindable var ui = ui
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                UpdateBanner()
                header
                if let err = monitor.saveError {
                    Text(err).font(.callout).foregroundStyle(Palette.errFg)
                        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.errBg, in: RoundedRectangle(cornerRadius: 8))
                }
                if let r = monitor.recovery { recoveryNotice(r) }
                if monitor.loadFailed {
                    EmptyView()          // the message above explains it; "No accounts yet" would be wrong
                } else if monitor.accounts.isEmpty {
                    emptyState
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 14, alignment: .top)],
                              alignment: .leading, spacing: 14) {
                        ForEach(monitor.accounts) { AccountCard(account: $0) }
                    }
                }
                footer
            }
            .padding(20)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        .background(Palette.background)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { ui.form = FormTarget(accountID: nil) } label: {
                    Label("Add Account", systemImage: "plus")
                }
                .help("Add an Xtream account (⌘N)")
                Button { Task { await monitor.refreshAll() } } label: {
                    if monitor.isRefreshingAll {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Refresh All", systemImage: "arrow.clockwise")
                    }
                }
                .help("Check every account now (⌘R)")
                .disabled(monitor.isRefreshingAll || monitor.accounts.isEmpty)
                SettingsLink { Label("Settings", systemImage: "gearshape") }
                    .help("Settings (⌘,)")
            }
        }
        .onAppear {
            ui.tick()
            let open = openWindow
            ui.openMainWindow = { open(id: "main") }
        }
        .sheet(isPresented: Binding(get: { updater.showPrompt && ui.form == nil }, set: { updater.showPrompt = $0 })) {
            UpdateSheet().environment(updater)
        }
        .sheet(item: $ui.form) { target in
            AccountForm(accountID: target.accountID)
        }
        .alert("Your accounts were imported",
               isPresented: Binding(get: { monitor.importedLegacyCount != nil },
                                    set: { if !$0 { monitor.clearImportNotice() } })) {
            Button("Show in Finder") {
                let f = AccountStore.defaultDirectory.appendingPathComponent(LegacyImporter.importedFileName)
                NSWorkspace.shared.activateFileViewerSelecting([f])
                monitor.clearImportNotice()
            }
            Button("OK", role: .cancel) { monitor.clearImportNotice() }
        } message: {
            Text("\(monitor.importedLegacyCount ?? 0) account(s) were brought over from the old IPTV Monitor, and their passwords moved into your Keychain.\n\nThe old file was renamed to \(LegacyImporter.importedFileName). It holds your passwords in plain text for now; they're removed from it after the first check, once they've been read back from your Keychain.")
        }
    }

    private var header: some View {
        @Bindable var monitor = monitor
        return HStack(spacing: 6) {
            Text("Auto-refresh every")
            TextField("", value: $monitor.intervalMinutes, format: .number)
                .textFieldStyle(.roundedBorder)
                .frame(width: 54)
                .multilineTextAlignment(.trailing)
            Stepper("", value: $monitor.intervalMinutes, in: Monitor.intervalRange, step: 5).labelsHidden()
            Text("min ·")
            TimelineView(.periodic(from: .now, by: 15)) { ctx in
                Text(scheduleText(now: ctx.date))
            }
        }
        .font(.callout)
        .foregroundStyle(Palette.muted)
    }

    private func scheduleText(now: Date) -> String {
        if monitor.accounts.isEmpty { return "add an account to start" }
        if monitor.isRefreshingAll { return "checking…" }
        guard let next = monitor.nextRunAt else { return "manual any time" }
        let m = max(0, Int((next.timeIntervalSince(now) / 60).rounded()))
        return "next in ~\(m) min (at \(Formatting.time(next))) · manual any time"
    }

    private func recoveryNotice(_ r: AccountStore.Recovery) -> some View {
        let result = r.kept == 0 ? "No accounts could be recovered."
            : "\(r.kept) recovered" + (r.lost > 0 ? ", \(r.lost) couldn't be read and must be added again." : ".")
        return VStack(alignment: .leading, spacing: 8) {
            Text("Your saved account list was damaged. \(result) The original is kept as \(r.copyName).")
                .font(.callout).foregroundStyle(Palette.errFg)
            HStack {
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([AccountStore.defaultDirectory.appendingPathComponent(r.copyName)])
                }
                Button("Dismiss") { monitor.clearRecoveryNotice() }
            }
            .controlSize(.small)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.errBg, in: RoundedRectangle(cornerRadius: 8))
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "tv").font(.system(size: 34)).foregroundStyle(Palette.dim)
            Text("No accounts yet. Click **+ Add account** to start monitoring.")
                .foregroundStyle(Palette.muted)
            Button("+ Add account") { ui.form = FormTarget(accountID: nil) }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.border2, style: StrokeStyle(lineWidth: 1, dash: [5])))
    }

    private var footer: some View {
        VStack(spacing: 18) {
            Text("Everything runs on this Mac — account details are saved in Application Support › IPTV Monitor, passwords in your Keychain, and checks go straight from your connection to each provider (the same login call a player app makes). Checks keep running while the app is open, even minimized or with the window closed. Quit (⌘Q) to stop.")
                .font(.caption)
                .foregroundStyle(Palette.dim)
                .frame(maxWidth: .infinity, alignment: .leading)
            Divider().overlay(Palette.footLine)
            Text("Made by CEADD")
                .font(.caption).tracking(0.6)
                .foregroundStyle(Palette.dim)
                .frame(maxWidth: .infinity)
        }
        .padding(.top, 6)
    }
}
