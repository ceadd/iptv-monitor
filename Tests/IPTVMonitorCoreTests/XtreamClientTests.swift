import Foundation
import Testing
@testable import IPTVMonitorCore

/// Scripted responses for URLSession. Each request pops the next step.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    enum Step { case response(Int, String); case error(URLError.Code) }
    nonisolated(unsafe) static var steps: [Step] = []
    nonisolated(unsafe) static var requests: [URLRequest] = []
    static let lock = NSLock()

    static func reset(_ s: [Step]) { lock.withLock { steps = s; requests = [] } }
    static var count: Int { lock.withLock { requests.count } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let step: Step = Self.lock.withLock {
            Self.requests.append(request)
            return Self.steps.isEmpty ? .error(.cannotConnectToHost) : Self.steps.removeFirst()
        }
        switch step {
        case .error(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .response(let status, let body):
            let r = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}

private let okBody = #"{"user_info":{"auth":1,"status":"Active","exp_date":"1767225600","active_cons":"1","max_connections":"2"}}"#

private func makeClient() -> XtreamClient {
    let cfg = URLSessionConfiguration.ephemeral
    cfg.protocolClasses = [StubURLProtocol.self]
    return XtreamClient(configuration: cfg, retryDelays: [.zero, .zero])
}

private func isInfo(_ o: CheckOutcome) -> Bool { if case .info = o { return true }; return false }

@Suite(.serialized) struct XtreamClientTests {
    @Test func sendsVLCHeaders() async throws {
        StubURLProtocol.reset([.response(200, okBody)])
        _ = await makeClient().check(url: "http://h.tv", username: "u", password: "p")
        let req = try #require(StubURLProtocol.requests.first)
        #expect(req.value(forHTTPHeaderField: "User-Agent") == "VLC/3.0.21 LibVLC/3.0.21")
        #expect(req.value(forHTTPHeaderField: "Accept") == "*/*")
        #expect(req.url?.absoluteString == "http://h.tv/player_api.php?username=u&password=p")
    }

    @Test func customUserAgent() async throws {
        StubURLProtocol.reset([.response(200, okBody)])
        _ = await makeClient().check(url: "http://h.tv", username: "u", password: "p", userAgent: "IPTVSmartersPro")
        #expect(StubURLProtocol.requests.first?.value(forHTTPHeaderField: "User-Agent") == "IPTVSmartersPro")
    }

    @Test func success() async {
        StubURLProtocol.reset([.response(200, okBody)])
        let o = await makeClient().check(url: "http://h.tv", username: "u", password: "p")
        guard case .info(let i, let ms) = o else { Issue.record("got \(o)"); return }
        #expect(i.activeConnections == 1 && i.maxConnections == 2 && ms >= 0)
        #expect(StubURLProtocol.count == 1)
    }

    @Test func retriesTimeoutsThenSucceeds() async {
        StubURLProtocol.reset([.error(.timedOut), .error(.timedOut), .response(200, okBody)])
        #expect(isInfo(await makeClient().check(url: "http://h.tv", username: "u", password: "p")))
        #expect(StubURLProtocol.count == 3)
    }

    @Test func givesUpAfterThreeTimeouts() async {
        StubURLProtocol.reset([.error(.timedOut), .error(.timedOut), .error(.timedOut)])
        #expect(await makeClient().check(url: "http://h.tv", username: "u", password: "p") == .failure(.timeout))
        #expect(StubURLProtocol.count == 3)
    }

    @Test func retries5xx() async {
        StubURLProtocol.reset([.response(503, ""), .response(503, ""), .response(200, okBody)])
        #expect(isInfo(await makeClient().check(url: "http://h.tv", username: "u", password: "p")))
    }

    @Test func persistent429() async {
        StubURLProtocol.reset([.response(429, ""), .response(429, ""), .response(429, "")])
        #expect(await makeClient().check(url: "http://h.tv", username: "u", password: "p") == .failure(.http(429)))
        #expect(StubURLProtocol.count == 3)
    }

    @Test func forbiddenIsBlockedNoRetry() async {
        StubURLProtocol.reset([.response(403, "nope"), .response(200, okBody)])
        #expect(await makeClient().check(url: "http://h.tv", username: "u", password: "p") == .failure(.blocked))
        #expect(StubURLProtocol.count == 1)
    }

    @Test func htmlPageIsBlockedNoRetry() async {
        StubURLProtocol.reset([.response(200, "<html><title>Just a moment...</title></html>"), .response(200, okBody)])
        #expect(await makeClient().check(url: "http://h.tv", username: "u", password: "p") == .failure(.blocked))
        #expect(StubURLProtocol.count == 1)
    }

    @Test func loginRejectedNoRetry() async {
        StubURLProtocol.reset([.response(200, #"{"user_info":{"auth":0}}"#)])
        #expect(await makeClient().check(url: "http://h.tv", username: "u", password: "p") == .loginRejected)
        #expect(StubURLProtocol.count == 1)
    }

    @Test func fallsBackToHTTPS() async throws {
        StubURLProtocol.reset([.error(.cannotConnectToHost), .error(.cannotConnectToHost), .error(.cannotConnectToHost), .response(200, okBody)])
        #expect(isInfo(await makeClient().check(url: "h.tv", username: "u", password: "p")))
        #expect(StubURLProtocol.requests.last?.url?.scheme == "https")
    }

    @Test func mapsDNSAndTLS() async {
        StubURLProtocol.reset(Array(repeating: .error(.cannotFindHost), count: 3))
        #expect(await makeClient().check(url: "http://h.tv", username: "u", password: "p") == .failure(.dnsFailure))
        StubURLProtocol.reset(Array(repeating: .error(.secureConnectionFailed), count: 3))
        #expect(await makeClient().check(url: "https://h.tv", username: "u", password: "p") == .failure(.tlsFailure))
    }

    @Test func emptyURLIsInvalid() async {
        StubURLProtocol.reset([])
        #expect(await makeClient().check(url: "  ", username: "u", password: "p") == .failure(.invalidURL))
    }

    @Test func hugeReplyIsCutOff() async {
        let body = #"{"user_info":{"auth":1,"status":"Active","x":""# + String(repeating: "a", count: 3 << 20) + #""}}"#
        StubURLProtocol.reset([.response(200, body)])
        #expect(await makeClient().check(url: "http://h.tv", username: "u", password: "p") == .failure(.unexpectedResponse))
        #expect(StubURLProtocol.count == 1)
    }

    @Test func offlineIsReportedWithoutTryingHTTPS() async {
        StubURLProtocol.reset(Array(repeating: .error(.notConnectedToInternet), count: 6))
        #expect(await makeClient().check(url: "h.tv", username: "u", password: "p") == .failure(.offline))
        #expect(StubURLProtocol.count == 3)
    }
}
