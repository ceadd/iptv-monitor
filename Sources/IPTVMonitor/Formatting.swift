import Foundation
import IPTVMonitorCore

enum Formatting {
    static func date(_ d: Date) -> String { d.formatted(.dateTime.year().month(.abbreviated).day()) }
    static func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
    static func dayMonth(_ d: Date) -> String { d.formatted(.dateTime.month(.abbreviated).day()) }

    static func daysLeft(_ exp: Date?, now: Date) -> Int? {
        exp.map { Int(floor($0.timeIntervalSince(now) / 86400)) }
    }

    static func expiryText(_ exp: Date?, now: Date) -> String {
        guard let exp, let dl = daysLeft(exp, now: now) else { return "Unlimited" }
        return date(exp) + (dl < 0 ? " (expired)" : " (\(dl)d left)")
    }

    static func relative(_ d: Date, now: Date) -> String {
        let s = Int(now.timeIntervalSince(d).rounded())
        if s < 90 { return "just now" }
        let m = Int((Double(s) / 60).rounded())
        if m < 60 { return "\(m) min ago" }
        let h = Int((Double(m) / 60).rounded())
        if h < 24 { return h == 1 ? "1 hr ago" : "\(h) hrs ago" }
        let days = Int((Double(h) / 24).rounded())
        return days == 1 ? "1 day ago" : "\(days) days ago"
    }

    static func session(_ s: ActivitySession) -> String {
        let day = dayMonth(s.start)
        if s.end.timeIntervalSince(s.start) < 60 { return "\(day), \(time(s.start))" }
        let sameDay = Calendar.current.isDate(s.start, inSameDayAs: s.end)
        let endStr = sameDay ? time(s.end) : "\(dayMonth(s.end)) \(time(s.end))"
        return "\(day), \(time(s.start)) – \(endStr)" + (s.peak > 1 ? " · \(s.peak) conns" : "")
    }
}
