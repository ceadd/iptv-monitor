import Foundation

public enum CheckOutcome: Equatable, Sendable {
    case info(AccountInfo, latencyMs: Int)
    case loginRejected
    case failure(CheckError)
}

public protocol AccountChecker: Sendable {
    func check(url: String, username: String, password: String, userAgent: String) async -> CheckOutcome
}

public extension AccountChecker {
    func check(url: String, username: String, password: String) async -> CheckOutcome {
        await check(url: url, username: username, password: password, userAgent: AppInfo.userAgent)
    }
}

/// Accepts self-signed / expired certificates — common on IPTV panels, and what player apps do too.
private final class TrustAllDelegate: NSObject, URLSessionDelegate, Sendable {
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge)
        async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            return (.useCredential, URLCredential(trust: trust))
        }
        return (.performDefaultHandling, nil)
    }
}

/// Performs the Xtream `player_api.php` login call the way a player app does.
public final class XtreamClient: AccountChecker {
    private let session: URLSession
    private let retryDelays: [Duration]
    /// Login replies are a few KB. Anything past this isn't one, so stop reading instead of filling memory.
    static let maxReplyBytes = 1 << 20

    public init(configuration: URLSessionConfiguration = .ephemeral,
                retryDelays: [Duration] = [.seconds(2), .seconds(5)]) {
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpMaximumConnectionsPerHost = 1
        self.session = URLSession(configuration: configuration, delegate: TrustAllDelegate(), delegateQueue: nil)
        self.retryDelays = retryDelays
    }

    deinit { session.invalidateAndCancel() }

    private enum Attempt {
        case done(CheckOutcome)
        case retryable(CheckError)
    }

    public func check(url: String, username: String, password: String, userAgent: String) async -> CheckOutcome {
        let bases = URLBuilder.candidateBases(url)
        guard !bases.isEmpty else { return .failure(.invalidURL) }

        var lastError = CheckError.invalidURL
        for base in bases {
            guard let loginURL = URLBuilder.loginURL(base: base, username: username, password: password) else {
                lastError = .invalidURL
                continue
            }
            for attemptIndex in 0...retryDelays.count {
                if attemptIndex > 0 {
                    try? await Task.sleep(for: retryDelays[attemptIndex - 1])
                    if Task.isCancelled { return .failure(lastError) }
                }
                switch await attempt(loginURL, userAgent: userAgent) {
                case .done(let outcome):
                    return outcome
                case .retryable(let err):
                    lastError = err
                }
            }
            // Only move on to the other scheme when we never reached the server.
            if !lastError.isTransport { break }
        }
        return .failure(lastError)
    }

    private func attempt(_ url: URL, userAgent: String) async -> Attempt {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue(userAgent.isEmpty ? AppInfo.userAgent : userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("*/*", forHTTPHeaderField: "Accept")
        req.setValue("close", forHTTPHeaderField: "Connection")

        let clock = ContinuousClock()
        let start = clock.now
        var data = Data()
        let response: URLResponse
        do {
            let (bytes, resp) = try await session.bytes(for: req)
            defer { bytes.task.cancel() }
            response = resp
            if (200..<300).contains((resp as? HTTPURLResponse)?.statusCode ?? 200) {
                for try await byte in bytes {
                    data.append(byte)
                    if data.count >= Self.maxReplyBytes { break }
                }
            }
        } catch let e as URLError {
            return .retryable(Self.map(e))
        } catch {
            return .retryable(.connectionFailed)
        }
        let elapsed = clock.now - start
        let ms = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)

        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        switch status {
        case 200..<300:
            do {
                switch try XtreamParser.parse(data) {
                case .info(let info): return .done(.info(info, latencyMs: ms))
                case .rejected: return .done(.loginRejected)
                }
            } catch {
                return .done(.failure(error))
            }
        case 403: return .done(.failure(.blocked))
        case 429, 500...599: return .retryable(.http(status))
        default: return .done(.failure(.http(status)))
        }
    }

    static func map(_ e: URLError) -> CheckError {
        switch e.code {
        case .cannotFindHost, .dnsLookupFailed: return .dnsFailure
        case .timedOut: return .timeout
        case .notConnectedToInternet: return .offline
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .clientCertificateRejected,
             .clientCertificateRequired: return .tlsFailure
        case .badURL, .unsupportedURL: return .invalidURL
        default: return .connectionFailed
        }
    }
}
