import Testing
@testable import IPTVMonitorCore

@Test func userAgentIsVLC() {
    #expect(AppInfo.userAgent == "VLC/3.0.21 LibVLC/3.0.21")
}
