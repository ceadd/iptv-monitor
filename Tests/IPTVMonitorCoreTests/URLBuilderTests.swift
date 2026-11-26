import Foundation
import Testing
@testable import IPTVMonitorCore

@Suite struct URLBuilderTests {
    @Test func noSchemeTriesBoth() {
        #expect(URLBuilder.candidateBases("host.tv:8080/") == ["http://host.tv:8080", "https://host.tv:8080"])
    }
    @Test func stripsPlayerAPI() {
        #expect(URLBuilder.candidateBases("https://h.tv/player_api.php?username=x") == ["https://h.tv"])
    }
    @Test func stripsGetPHP() {
        #expect(URLBuilder.candidateBases("  http://h.tv/get.php?x ") == ["http://h.tv"])
    }
    @Test func emptyGivesNothing() {
        #expect(URLBuilder.candidateBases("   ") == [])
    }
    @Test func encodesSpecialCharacters() {
        let u = URLBuilder.loginURL(base: "http://h", username: "a b", password: "p+&#=%")
        #expect(u?.absoluteString == "http://h/player_api.php?username=a%20b&password=p%2B%26%23%3D%25")
    }
    @Test func normalizeLink() {
        #expect(URLBuilder.normalizeLink("shop.example.com/x") == "https://shop.example.com/x")
        #expect(URLBuilder.normalizeLink("http://a.io") == "http://a.io")
        #expect(URLBuilder.normalizeLink("javascript:alert(1)") == nil)
        #expect(URLBuilder.normalizeLink("") == nil)
        #expect(URLBuilder.normalizeLink("not a link") == nil)
    }
    @Test func hostDisplay() {
        #expect(URLBuilder.displayHost("https://tv.example.com:443") == "tv.example.com")
        #expect(URLBuilder.displayHost("192.168.1.50:8080") == "192.168.1.50:8080")
    }
}
