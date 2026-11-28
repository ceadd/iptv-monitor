import Foundation
import Testing
@testable import IPTVMonitorCore

private func d(_ s: String) -> Data { Data(s.utf8) }
private func info(_ r: ParsedLogin) -> AccountInfo? { if case .info(let i) = r { return i }; return nil }

@Suite struct ParsingTests {
    @Test func stringFields() throws {
        let r = try XtreamParser.parse(d(#"{"user_info":{"auth":1,"status":"Active","exp_date":"1767225600","active_cons":"0","max_connections":"1","is_trial":"0"}}"#))
        let i = try #require(info(r))
        #expect(i.status == "Active")
        #expect(i.expiresAt == Date(timeIntervalSince1970: 1767225600))
        #expect(i.activeConnections == 0)
        #expect(i.maxConnections == 1)
        #expect(i.isTrial == false)
    }

    @Test func numericFieldsMatchStringFields() throws {
        let a = try XtreamParser.parse(d(#"{"user_info":{"auth":1,"status":"Active","exp_date":"1767225600","active_cons":"0","max_connections":"1","is_trial":"0"}}"#))
        let b = try XtreamParser.parse(d(#"{"user_info":{"auth":"1","status":"Active","exp_date":1767225600,"active_cons":0,"max_connections":1,"is_trial":0}}"#))
        #expect(a == b)
    }

    @Test(arguments: [#"null"#, #""""#, #""0""#, #"0"#, #""null""#])
    func unlimitedExpiry(_ raw: String) throws {
        let r = try XtreamParser.parse(d(#"{"user_info":{"auth":1,"status":"Active","exp_date":"# + raw + "}}"))
        #expect(try #require(info(r)).expiresAt == nil)
    }

    @Test func createdAt() throws {
        let r = try XtreamParser.parse(d(#"{"user_info":{"auth":1,"status":"Active","created_at":"1700000000"}}"#))
        #expect(try #require(info(r)).createdAt == Date(timeIntervalSince1970: 1_700_000_000))
        let r2 = try XtreamParser.parse(d(#"{"user_info":{"auth":1,"status":"Active","created_at":null}}"#))
        #expect(try #require(info(r2)).createdAt == nil)
    }

    @Test func trialTrue() throws {
        let r = try XtreamParser.parse(d(#"{"user_info":{"auth":1,"status":"Active","is_trial":"1"}}"#))
        #expect(try #require(info(r)).isTrial)
    }

    @Test func missingStatusWithAuthIsActive() throws {
        let r = try XtreamParser.parse(d(#"{"user_info":{"auth":1}}"#))
        #expect(try #require(info(r)).status == "Active")
    }

    @Test(arguments: [#"{"user_info":{"auth":0}}"#, #"{"user_info":[]}"#, #"{}"#, #"{"user_info":{}}"#])
    func rejected(_ body: String) throws {
        #expect(try XtreamParser.parse(d(body)) == .rejected)
    }

    @Test func leadingJunk() throws {
        let r = try XtreamParser.parse(d("<br>\n" + #"{"user_info":{"auth":1,"status":"Active"}}"#))
        #expect(info(r) != nil)
    }

    @Test func htmlIsBlocked() {
        #expect(throws: CheckError.blocked) {
            try XtreamParser.parse(d("<!DOCTYPE html><html><head><title>Just a moment...</title></head><body>cloudflare</body></html>"))
        }
    }

    @Test func blockPageWithBracesIsBlocked() {
        // Real block pages carry CSS/JS full of braces; they must still read as "blocked".
        let page = """
        <!DOCTYPE html><html><head><title>Attention Required! | Cloudflare</title>
        <style>body{margin:0;font-family:sans-serif}.cf-error{color:#333}</style>
        <script>window._cf_chl_opt={cvId:'3',cType:'managed'};</script></head>
        <body><h1>Sorry, you have been blocked</h1></body></html>
        """
        #expect(throws: CheckError.blocked) { try XtreamParser.parse(d(page)) }
    }

    @Test func garbageIsUnexpected() {
        #expect(throws: CheckError.unexpectedResponse) { try XtreamParser.parse(d("garbage")) }
        #expect(throws: CheckError.unexpectedResponse) { try XtreamParser.parse(d("{broken")) }
    }
}
