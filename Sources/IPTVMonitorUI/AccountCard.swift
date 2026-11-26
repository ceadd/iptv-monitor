import AppKit
import IPTVMonitorCore
import SwiftUI

public struct AccountCard: View {
    let account: Account
    public init(account: Account, showHistory: Bool = false) {
        self.account = account
        _showHistory = State(initialValue: showHistory)
    }
    @Environment(Monitor.self) private var monitor
    @Environment(UIState.self) private var ui
    @State private var showHistory = false
    @State private var confirmRemove = false

    private var isChecking: Bool { monitor.checking.contains(account.id) }

    public var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { ctx in
            VStack(alignment: .leading, spacing: 12) {
                head
                content(now: ctx.date)
                Divider().overlay(Palette.footLine)
                foot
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
            if showHistory && !account.sessions.isEmpty { history }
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
                kv("Trial", Text(i.isTrial ? "Yes" : "No"), color: i.isTrial ? Palette.warn : nil)
                kv("Latency", Text("\(s.latencyMs) ms"), color: latColor)
            }
            GridRow {
                VStack(alignment: .leading, spacing: 2) {
                    label("Last online")
                    if hasHistory {
                        Button { withAnimation(.snappy) { showHistory.toggle() } } label: {
                            HStack(spacing: 3) {
                                Text(lastText)
                                Image(systemName: showHistory ? "chevron.down" : "chevron.right").font(.caption2)
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(inUse ? Palette.warn : .primary)
                        .help("Show recent activity")
                    } else {
                        Text(lastText).font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(inUse ? Palette.warn : .primary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .gridCellColumns(2)
            }
        }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider()
            label("Recent activity (last \(min(5, account.sessions.count)))")
            ForEach(Array(account.sessions.prefix(5).enumerated()), id: \.offset) { _, s in
                Text(Formatting.session(s)).font(.caption).foregroundStyle(Palette.muted)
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
