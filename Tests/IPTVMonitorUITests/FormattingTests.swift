import Foundation
import Testing
@testable import IPTVMonitorUI

@Suite struct FormattingTests {
    @Test func checkedTodayShowsTimeOnly() {
        let now = Date()
        #expect(Formatting.checked(now.addingTimeInterval(-60), now: now) == "Checked " + Formatting.time(now.addingTimeInterval(-60)))
    }

    @Test func checkedEarlierShowsDay() {
        let now = Date()
        let old = now.addingTimeInterval(-3 * 86_400)
        let s = Formatting.checked(old, now: now)
        #expect(s.contains(Formatting.dayMonth(old)))
        #expect(s.contains(Formatting.time(old)))
    }
}
