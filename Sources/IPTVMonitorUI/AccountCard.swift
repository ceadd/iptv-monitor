import AppKit
import IPTVMonitorCore
import SwiftUI

public struct AccountCard: View {
    let account: Account
    public init(account: Account) { self.account = account }
    @Environment(Monitor.self) private var monitor
    @Environment(UIState.self) private var ui
    @State private var confirmRemove = false
    /// Ticks every 30 s so relative times ("3 min ago") stay current. Kept as plain state rather than a
    /// TimelineView wrapper, which swallowed updates to other card state (the activity button didn't react).
    @State private var now = Date()

    private var isChecking: Bool { monitor.checking.contains(account.id) }
    private var showActivity: Binding<Bool> {
        Binding(get: { ui.activityAccount == account.id },
                set: { open in
                    if open { ui.activityAccount = account.id }
                    else if ui.activityAccount == account.id { ui.activityAccount = nil }
                })
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            head
            content(now: now)
            Divider().overlay(Palette.footLine)
            foot
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = Date()
            }
        }
        .padding(16)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.border))
        .shadow(color: .black.opacity(0.04), radius: 1, y: 1)
        .contextMenu {
            Button("Check Now") { Task { await monitor.refresh(account.id) } }.disabled(isChecking)
            Button("Edit…") { ui.form = FormTarget(accountID: account.id) }
            if let link = account.customizeLink { Button("Customize…") { open(link) } }
            Divider()
            Button("Remove…", role: .destructive) { confirmRemove = true }
        }
        .confirmationDialog("Remove “\(account.name)”?", isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) { monitor.remove(account.id) }
        } message: {
            Text("Its saved password will be deleted from your Keychain.")
        }
    }

    // MARK: Parts

    private var head: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(account.name).font(.system(size: 15, weight: .semibold))
                Text(URLBuilder.displayHost(account.url)).font(.caption).foregroundStyle(Palette.muted)
                    .textSelection(.enabled)
                if let ua = account.userAgent {
                    Text("User-agent: \(ua)").font(.caption2).foregroundStyle(Palette.dim)
                        .lineLimit(1).truncationMode(.middle).help(ua)
                }
            }
            Spacer(minLength: 8)
            badge
        }
    }

    @ViewBuilder private var badge: some View {
        if isChecking {
            pill(HStack(spacing: 5) { ProgressView().controlSize(.mini); Text("Checking") },
                 bg: Palette.checkingBg, fg: Palette.checkingFg)
        } else {
            switch account.displayState {
            case .notChecked: pill(Text("Not checked"), bg: Palette.unknownBg, fg: Palette.unknownFg)
            case .problem: pill(Text("Problem"), bg: Palette.problemBg, fg: Palette.problemFg)
            case .ok(let s, _):
                let st = s.info.status.lowercased()
                let (bg, fg): (Color, Color) = st == "active" ? (Palette.activeBg, Palette.activeFg)
                    : ["expired", "banned", "disabled"].contains(st) ? (Palette.expiredBg, Palette.expiredFg)
                    : (Palette.unknownBg, Palette.unknownFg)
                pill(Text(s.info.status + (s.info.isTrial ? " · trial" : "")), bg: bg, fg: fg)
            }
        }
    }

    private func pill(_ content: some View, bg: Color, fg: Color) -> some View {
        content
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 10).padding(.vertical, 3)
            .background(bg, in: Capsule())
            .fixedSize()
    }

    @ViewBuilder private func content(now: Date) -> some View {
        switch account.displayState {
        case .notChecked:
            kv("Status", Text("Waiting for first check…"))
        case .problem(let msg):
            errorBox(msg)
        case .ok(let s, let warning):
            stats(s, now: now)
            if let warning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(Palette.warn)
            }
        }
    }

    private func stats(_ s: Snapshot, now: Date) -> some View {
        let i = s.info
        let dl = Formatting.daysLeft(i.expiresAt, now: now)
        let expColor: Color? = dl == nil ? Palette.good : dl! < 0 ? Palette.bad : dl! <= 14 ? Palette.warn : nil
        let active = i.activeConnections
        let inUse = (active ?? 0) > 0
        let consText = active.map { $0 > 0 ? "\($0) in use" : "0 · free" } ?? "?"
        let allowedText = i.maxConnections.map { $0 == 1 ? "1 connection" : "\($0) connections" } ?? "—"
        let latColor = s.latencyMs < 800 ? Palette.good : s.latencyMs < 2500 ? Palette.warn : Palette.bad
        let lastText = inUse ? "In use now"
            : account.sessions.first.map { Formatting.relative($0.end, now: now) } ?? "None recorded"
        let hasHistory = !account.sessions.isEmpty

        return Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 10) {
            GridRow {
                kv("Expires", Text(Formatting.expiryText(i.expiresAt, now: now)), color: expColor)
                kv("Created", Text(i.createdAt.map(Formatting.date) ?? "—"))
            }
            GridRow {
                kv("Connections", Text(consText), color: inUse ? Palette.warn : Palette.good)
                kv("Allowed", Text(allowedText))
            }
            GridRow {
                kv("Latency", Text("\(s.latencyMs) ms"), color: latColor)
                VStack(alignment: .leading, spacing: 2) {
                    label("Last online")
                    if hasHistory {
                        Button { showActivity.wrappedValue.toggle() } label: {
                            HStack(spacing: 4) {
                                Text(lastText)
                                Image(systemName: "chevron.right").font(.caption2.weight(.bold))
                                    .rotationEffect(.degrees(showActivity.wrappedValue ? 90 : 0))
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(inUse ? Palette.warn : .primary)
                        .help("Show recent activity")
                        .popover(isPresented: showActivity, arrowEdge: .bottom) {
                            ActivityPopover(account: account, now: now)
                        }
                    } else {
                        Text(lastText).font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(inUse ? Palette.warn : .primary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var foot: some View {
        HStack(spacing: 6) {
            if let t = account.lastAttemptAt {
                Text("Checked \(Formatting.time(t))").font(.caption2).foregroundStyle(Palette.dim)
            }
            Spacer()
            if let link = account.customizeLink {
                Button("Customize") { open(link) }.tint(Palette.accent)
                    .help("Open your provider's customization page")
            }
            Button { Task { await monitor.refresh(account.id) } } label: { Image(systemName: "arrow.clockwise") }
                .disabled(isChecking).help("Check now")
            Button("Edit") { ui.form = FormTarget(accountID: account.id) }
            Button { confirmRemove = true } label: { Text("Remove").foregroundStyle(Palette.bad) }
        }
        .controlSize(.small)
    }

    // MARK: Helpers

    private func label(_ s: String) -> some View {
        Text(s.uppercased()).font(.system(size: 11)).tracking(0.4).foregroundStyle(Palette.muted)
    }

    private func kv(_ k: String, _ v: Text, color: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            label(k)
            v.font(.system(size: 14, weight: .semibold)).foregroundStyle(color ?? .primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func errorBox(_ msg: String) -> some View {
        Text(msg)
            .font(.caption).foregroundStyle(Palette.errFg)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.errBg, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.errBorder))
            .textSelection(.enabled)
    }

    private func open(_ link: String) {
        if let u = URL(string: link) { NSWorkspace.shared.open(u) }
    }
}

/// Recent activity for one account, shown in a popover from the card's "Last online" value.
public struct ActivityPopover: View {
    let account: Account
    let now: Date

    public init(account: Account, now: Date = Date()) {
        self.account = account
        self.now = now
    }

    private var sessions: [ActivitySession] { Array(account.sessions.prefix(Account.maxSessions)) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(account.name).font(.headline)
                Text("Recent activity · last \(sessions.count)")
                    .font(.caption).foregroundStyle(Palette.muted)
            }
            Divider()
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 7) {
                GridRow {
                    header("Day"); header("Time"); header("Length"); header("Peak")
                }
                ForEach(Array(sessions.enumerated()), id: \.offset) { idx, s in
                    let live = idx == 0 && (account.lastGood?.info.activeConnections ?? 0) > 0
                    GridRow {
                        Text(Formatting.dayMonth(s.start)).fontWeight(.medium)
                        Text(Formatting.timeRange(s, live: live))
                            .foregroundStyle(live ? Palette.warn : .primary)
                        Text(live ? Formatting.duration(from: s.start, to: now) : Formatting.duration(from: s.start, to: s.end))
                            .foregroundStyle(Palette.muted)
                        Text(s.peak == 1 ? "1 conn" : "\(s.peak) conns")
                            .foregroundStyle(s.peak > 1 ? Palette.warn : Palette.muted)
                    }
                    .font(.system(size: 12).monospacedDigit())
                }
            }
            Text("A session is recorded whenever a check sees the account in use. Times are approximate — they depend on your check interval.")
                .font(.caption2).foregroundStyle(Palette.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 380)
    }

    private func header(_ s: String) -> some View {
        Text(s.uppercased()).font(.system(size: 10)).tracking(0.4).foregroundStyle(Palette.muted)
    }
}
