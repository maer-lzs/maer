// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog
import Synchronization

/// Whether an error is *transient*. I.e. a retry makes sense (brief server
/// hang, lost connection, 5xx/429). Deliberately narrower than
/// `NetworkStatus.isOfflineError`: real "no network" errors (no internet, DNS)
/// are NOT retried. There the offline/cache fallback is immediately right.
/// 401 (auth) and decoding errors are also treated as final.
func isTransientError(_ error: Error) -> Bool {
    if let api = error as? APIError, case .http(let code, _) = api {
        return code == 429 || (500...599).contains(code)
    }
    let ns = error as NSError
    guard ns.domain == NSURLErrorDomain else { return false }
    let transientCodes: Set<Int> = [
        NSURLErrorTimedOut,
        NSURLErrorNetworkConnectionLost,
        NSURLErrorCannotConnectToHost,
    ]
    return transientCodes.contains(ns.code)
}

/// Whether `withRetry` asks again after `error`, above the door: never for
/// what the door repeats itself (`RequestRetryPolicy.decide`), a 429, a 5xx,
/// a timeout, a lost connection or an unreachable host; asked again here
/// too, one of them became up to nine requests. Pure.
func outerRetries(_ error: Error) -> Bool {
    if let api = error as? APIError, case .http = api { return false }
    let ns = error as NSError
    let code = ns.domain == NSURLErrorDomain ? ns.code : nil
    if case .retry = RequestRetryPolicy.decide(status: nil, urlErrorCode: code, attempt: 0) { return false }
    return isTransientError(error)
}

/// Runs `op` and retries transient errors with a short backoff before
/// rethrowing. Final errors (offline, 401, decoding) throw immediately. The
/// caller then decides about the cache fallback.
func withRetry<T>(attempts: Int = 3,
                  backoff: [Double] = [0.4, 1.2],
                  _ op: () async throws -> T) async throws -> T {
    var lastError: Error?
    for attempt in 0..<max(1, attempts) {
        do {
            return try await op()
        } catch {
            lastError = error
            guard outerRetries(error), attempt < attempts - 1 else { throw error }
            let delay = attempt < backoff.count ? backoff[attempt] : (backoff.last ?? 1.0)
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
    }
    throw lastError ?? APIError.invalidResponse
}

/// Pure and tested: per-attempt decision for one HTTP request. A 401 gets
/// exactly ONE probe retry before it counts as a real auth failure. Gateways
/// answer 401/5xx spuriously during outages, and logging the user out on the
/// first one made a server hiccup cost a re-login. Transient failures back
/// off twice; everything else fails immediately.
nonisolated enum RequestRetryPolicy {
    enum Decision: Equatable {
        case retry(afterMs: Int)
        case fail
    }

    static let transientBackoffMs = [400, 1200]

    /// Subsonic reports auth failures as an API code INSIDE a 200
    /// envelope (40 = wrong credentials, 41 = token auth unsupported). Map
    /// them onto the 401 probe so a gateway hiccup doesn't read as "wrong
    /// password". Every other API code is final.
    static func subsonicDecision(apiCode: Int, attempt: Int) -> Decision {
        (apiCode == 40 || apiCode == 41)
            ? decide(status: 401, urlErrorCode: nil, attempt: attempt)
            : .fail
    }

    /// One policy-driven fetch loop for the NON-ABS clients (Subsonic
    /// envelope requests, RSS feed pulls). The ABS `APIClient.perform` runs
    /// the same policy with its own logout hook. Returns the LAST response
    /// (even non-2xx) so the caller keeps its own status semantics; URL-level
    /// errors rethrow after the policy gives up. `once` asks exactly one
    /// time: a bulk run over many feeds names a feed that does not answer
    /// instead of waiting a whole ladder for it.
    ///
    /// `repeatable: false` is a write the server applies each time it
    /// arrives (create, append, remove by position, a reported play): after
    /// a timeout or a 5xx nobody knows whether it landed, so it goes out
    /// once and the caller says the failure as before. The one probe after
    /// a 401 stays, nothing was applied there.
    ///
    /// `probesRefusal: false` takes the first 401 as final, for a caller that
    /// answers it itself (a server's picture asked without the access).
    ///
    /// `carriesServerHeaders: false` is a request on behalf of an address
    /// someone else handed over (a shared link): the headers this device
    /// keeps for a server do not travel with it.
    ///
    /// `pause` is the wait between two attempts, in milliseconds; a witness
    /// notes it instead of waiting.
    static func fetch(_ request: URLRequest,
                      session: URLSession? = nil,
                      redirects: RedirectGuard? = nil,
                      once: Bool = false,
                      repeatable: Bool = true,
                      probesRefusal: Bool = true,
                      carriesServerHeaders: Bool = true,
                      pause: (Int) async -> Void = { ms in
                          // bearable, because a cancelled pause ends in the courtesy gate or the request right after
                          try? await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
                      }) async throws -> (Data, HTTPURLResponse?) {
        // Default argument can't reference `.maer` here (isolation of the
        // default-value context). Resolve inside instead.
        let session = session ?? URLSession.maer
        // Most foreign services are asked straight from here, past
        // `HTTP.prepare`, so the identity is set here as well.
        var request = request
        AppUserAgent.applyIfMissing(to: &request)
        if carriesServerHeaders {
            ServerHeaders.apply(to: &request)
            try ServerHeaders.admit(request)
        }
        let redirects = redirects ?? RedirectGuard.following(carriesServerHeaders: carriesServerHeaders)
        // Past every rung of `decide`, the first answer is final.
        var attempt = once ? Int.max : 0
        var pauseMs: Int?
        var lastAnswer: (Data, HTTPURLResponse?)?
        while true {
            if let pauseMs { await pause(pauseMs) }
            // Every attempt passes the courtesy gate: a host that asked to
            // rest is waited for there, or the request ends unsent. A retry
            // that meets a long rest hands back the answer that asked for
            // it, so the caller reads the status as before.
            let answered: (Data, HTTPURLResponse?)
            do {
                let (data, response) = try await courteously(request) {
                    try await session.data(for: request, delegate: redirects)
                }
                answered = (data, response as? HTTPURLResponse)
            } catch let resting as HostCourtesy.Resting {
                if let lastAnswer { return lastAnswer }
                throw resting
            } catch let urlError as URLError {
                if case .retry(let ms) = decide(status: nil, urlErrorCode: urlError.code.rawValue,
                                                attempt: attempt, repeatable: repeatable) {
                    attempt += 1
                    pauseMs = ms
                    continue
                }
                guard !repeatable, redirects.sentNothing else { throw urlError }
                throw URLError(urlError.code, userInfo: urlError.userInfo.merging([Self.sentNothing: true]) { $1 })
            }
            let http = answered.1
            if let status = http?.statusCode, !(200...299).contains(status), probesRefusal || status != 401,
               case .retry(let ms) = decide(status: status, urlErrorCode: nil, attempt: attempt, repeatable: repeatable) {
                attempt += 1
                pauseMs = ms
                lastAnswer = answered
                continue
            }
            return answered
        }
    }

    /// The way a feed is asked for (`FeedAsk`).
    static let askFeed: FeedAsk = { request, redirects, once, carriesServerHeaders in
        try await fetch(request, redirects: redirects, once: once, carriesServerHeaders: carriesServerHeaders)
    }

    /// The courtesy gate around ONE question: `HostCourtesy` is entered
    /// before the request and left with its answer, whatever the outcome.
    /// Every way out passes here: `fetch` per attempt, and the ways of the
    /// HTTP door that ask their session once.
    static func courteously<Value>(_ request: URLRequest,
                                   _ ask: () async throws -> (Value, URLResponse)) async throws -> (Value, URLResponse) {
        let courtesy = HostCourtesy.shared
        let pass = try await courtesy.enter(request.url)
        do {
            let answer = try await ask()
            let http = answer.1 as? HTTPURLResponse
            await courtesy.leave(pass, status: http?.statusCode,
                                 retryAfter: http?.value(forHTTPHeaderField: "Retry-After"))
            return answer
        } catch {
            await courtesy.leave(pass, status: nil, retryAfter: nil,
                                 refused: HostCourtesyRule.isRefusal(error))
            throw error
        }
    }

    /// The mark `fetch` sets on the error of a write that goes out once and
    /// of which not a byte left.
    private static let sentNothing = "MaerSentNothing"

    /// Whether a request that failed surely never reached its server: it was
    /// held back here (`EndedUnasked`), or no connection stood. A timeout
    /// alone says nothing, so `fetch` marks the one that ran out before the
    /// request began: a server at home, asked from elsewhere, does not refuse.
    static func neverLeft(_ error: any Error) -> Bool {
        if error is ServerHeaders.Unreadable || error is any EndedUnasked { return true }
        guard let failure = error as? URLError else { return false }
        if failure.userInfo[sentNothing] != nil { return true }
        let code = failure.code
        return [.notConnectedToInternet, .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .dataNotAllowed,
                .internationalRoamingOff, .callIsActive, .appTransportSecurityRequiresSecureConnection,
                .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid].contains(code)
    }

    static func decide(status: Int?, urlErrorCode: Int?, attempt: Int, repeatable: Bool = true) -> Decision {
        if status == 401 {
            return attempt == 0 ? .retry(afterMs: 500) : .fail
        }
        // A write that applies each time it arrives is never sent again
        // after an answer that leaves open whether it landed.
        guard repeatable else { return .fail }
        let transientStatus = status.map { $0 == 429 || (500...599).contains($0) } ?? false
        let transientURLError = urlErrorCode.map {
            [NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost,
             NSURLErrorCannotConnectToHost].contains($0)
        } ?? false
        if transientStatus || transientURLError {
            return attempt < transientBackoffMs.count
                ? .retry(afterMs: transientBackoffMs[attempt])
                : .fail
        }
        return .fail
    }
}

/// Follows a redirect only to an address `allows` accepts. A request whose
/// query carries a credential in clear text (the Subsonic key) must not be
/// handed to an unencrypted target by a redirect it never chose. A refused
/// redirect ends the request with the 3xx answer, and `refused` says so, so
/// the caller can name the reason instead of a status. An address that
/// carries the sign-in itself hands it to no other host, whatever `allows`
/// says (`SignInReach.next`).
///
/// Every redirect it lets through leaves the headers of the server it
/// comes from there (`ServerHeaders.redirected`), with the table as it was
/// when the request started: a session's delegate runs outside the task.
nonisolated final class RedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
    private let allows: @Sendable (URL) -> Bool
    private let refusals = Mutex(0)
    /// The request as it was asked and the first address on another host a
    /// redirect named, followed or not.
    private let left = Mutex<(asked: URL, target: URL)?>(nil)
    /// Whether a byte of the last attempt left; nil until its metrics came.
    private let began = Mutex<Bool?>(nil)
    private let serverHeaders: [ServerHeaderRule.Entry]?

    /// `carriesServerHeaders: false` reads no table: a redirect then sets
    /// no header of the server it reaches.
    init(allows: @escaping @Sendable (URL) -> Bool, carriesServerHeaders: Bool = true) {
        self.allows = allows
        serverHeaders = carriesServerHeaders ? ServerHeaders.outgoing() : nil
    }

    /// Follows every redirect; only the server headers stay behind.
    /// `carriesServerHeaders: false` is a request that carries none of them,
    /// before or after a redirect.
    static func following(carriesServerHeaders: Bool = true) -> RedirectGuard {
        RedirectGuard(allows: { _ in true }, carriesServerHeaders: carriesServerHeaders)
    }

    /// Follows no redirect, for a flow that reads the redirect itself (the
    /// single sign-on): the request ends with the 3xx answer, whose
    /// `Location` the caller reads.
    static func followingNone() -> RedirectGuard { RedirectGuard(allows: { _ in false }) }

    /// Follows a redirect only to the same scheme, host and port as `base`:
    /// a way whose answer is held for the address the person typed (the
    /// key of Mär Sync) must not take another origin's answer for it.
    static func sameOrigin(as base: URL?) -> RedirectGuard {
        guard let base else { return followingNone() }
        return RedirectGuard(allows: { isSameOrigin($0, as: base) })
    }

    /// Follows a redirect only on the host of `base` and never from https to
    /// http, for a request whose body carries the password: a 307 or 308
    /// sends the body again. The way up from http to https, and another
    /// port, stay open.
    static func sameHost(as base: URL?) -> RedirectGuard {
        RedirectGuard(allows: { target in
            guard let base, let host = base.host?.lowercased(), target.host?.lowercased() == host else { return false }
            return base.scheme?.lowercased() != "https" || target.scheme?.lowercased() == "https"
        })
    }

    /// Same scheme, host (case aside) and port (`URLOrigin.same`).
    static func isSameOrigin(_ target: URL, as base: URL) -> Bool {
        URLOrigin.same(target, base)
    }

    /// The redirects of a feed. `hasAccess`: it has a sign-in or carries its
    /// access in its address. Such a feed asked over https stays on https at
    /// every step; an open one, and one asked over http, goes on as sent, and
    /// so does one back to its own host where the person allowed that host
    /// without encryption.
    static func feed(_ address: URL, hasAccess: Bool, carriesServerHeaders: Bool = true) -> RedirectGuard {
        guard hasAccess, address.scheme?.lowercased() == "https" else { return following(carriesServerHeaders: carriesServerHeaders) }
        return RedirectGuard(allows: { target in
            target.scheme?.lowercased() == "https"
                || target.host?.lowercased() == address.host?.lowercased() && CleartextConsent.coversOrigin(target.absoluteString)
        }, carriesServerHeaders: carriesServerHeaders)
    }

    var refused: Bool { refusals.withLock { $0 > 0 } }

    /// What the first redirect to another host says about the server at
    /// `server`; nil when there was none. The first counts: a server that
    /// moved may have a sign-in page of its own at the new place.
    func foreignRedirect(of server: URL) -> ForeignRedirect? {
        left.withLock { $0 }.flatMap { ForeignRedirect.of(asked: $0.asked, target: $0.target, server: server) }
    }

    /// The last attempt ended before its request began, redirects included.
    var sentNothing: Bool { began.withLock { $0 == false } }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        began.withLock { $0 = metrics.transactionMetrics.contains { $0.requestStartDate != nil } }
    }

    // The completion-handler form on purpose: the async form of this
    // delegate method crashes the compiler (Swift 6.4) while it builds the
    // Objective-C thunk.
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        if let asked = task.originalRequest?.url, let target = request.url, target.host?.lowercased() != asked.host?.lowercased() {
            left.withLock { $0 = $0 ?? (asked, target) }
        }
        guard let target = request.url, allows(target) else {
            refusals.withLock { $0 += 1 }
            completionHandler(nil)
            return
        }
        guard let next = SignInReach.next(from: task.originalRequest?.url, to: target) else {
            Logger.library.error("REDIRECT refused, it would hand the sign-in on: from=\(response.url?.host ?? "-", privacy: .public) to=\(target.host ?? "-", privacy: .public)")
            refusals.withLock { $0 += 1 }
            completionHandler(nil)
            return
        }
        var onward = request
        if next != target {
            Logger.library.notice("REDIRECT followed without the sign-in: from=\(response.url?.host ?? "-", privacy: .public) to=\(target.host ?? "-", privacy: .public)")
            onward.url = next
        }
        // The first request's access comes back on its own origin only.
        let first = task.originalRequest
        let access = first?.url.flatMap { origin in
            first?.value(forHTTPHeaderField: "Authorization").map { (origin: origin, value: $0) }
        }
        completionHandler(ServerHeaders.redirected(onward, from: response.url, entries: serverHeaders, access: access))
    }
}
