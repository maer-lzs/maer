// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// THE door for every network request of the app (a fence keeps
/// `URLSession` out of the rest). One place for what every request needs:
/// the app's one identity (User-Agent), the retry policy, the cleartext
/// upgrade for addresses that must be https, the timeouts of the lane, and
/// a log line with the reason for every failure, host only, never a URL
/// with a token in it.
///
/// Lanes are the few shapes of traffic the app has; a caller names the lane
/// and hands over the request, nothing else.
nonisolated enum HTTP {
    enum Lane: String, Sendable {
        /// Server APIs and catalogue clients: 20 s per request.
        case api
        /// Podcast feeds: the address is raised to https before the request.
        case feed
        /// Cover bytes: no URLCache (ImageCache owns caching), https raised.
        case cover
        /// Mass routes that compute (catalogue stock, gutendex): 120 s.
        case mass
        /// Uploads (the importer's book): only the wait without movement
        /// bounds them, never a total, which a large book outlasts.
        case upload
        /// Live streams and HEAD checks on streams: 10 s, no retry.
        case stream
        /// gpodder: cookies for the session-based servers.
        case cookies
        /// A socket that stays open and idle for as long as the service
        /// has nothing to announce.
        case socket
    }

    /// The session of a lane. Sessions are built once (`URLSession+Maer`).
    static func session(_ lane: Lane) -> URLSession {
        switch lane {
        case .api, .feed, .stream: return .maer
        case .cover: return .coverImage
        case .mass: return .mass
        case .upload: return .upload
        case .cookies: return .cookies
        case .socket: return .socket
        }
    }

    /// How long the app waits for a service to answer the socket upgrade.
    /// The standing connection is NOT governed by it (measured); a service
    /// that leaves the upgrade open is the case this catches.
    static let socketUpgradeTimeout: TimeInterval = 60

    /// A socket on the socket lane; the caller resumes, receives and
    /// cancels the task. Handed out here so the session stays behind the
    /// door like every other one.
    static func webSocket(for request: URLRequest,
                          redirects: RedirectGuard = .following()) throws -> URLSessionWebSocketTask {
        var out = prepare(request, lane: .socket)
        try ServerHeaders.admit(out)
        // MEASURED, because the answer is the opposite of what it looks
        // like: on a socket task this value is the deadline of the UPGRADE,
        // not of the standing connection. A silent open socket stood 95
        // seconds with 60 here and 25 seconds with 5 here; an upgrade that
        // was never answered failed after exactly 5 seconds with `-1001`.
        // So it stays SHORT, and raising it to the session's hour would buy
        // nothing for the idle case and make a hung upgrade wait an hour.
        // It is written here, at the one door, because the value on the
        // request beats the session's and a hand-built request carries
        // URLRequest's own default silently.
        out.timeoutInterval = socketUpgradeTimeout
        let task = session(.socket).webSocketTask(with: out)
        task.delegate = redirects
        return task
    }

    /// A request with data and the HTTP response. Retries by the policy
    /// (401 once, 429 and 5xx twice, transient URL errors twice); on the
    /// stream lane never, and not for a caller that runs a loop of its own
    /// (`retry: false`). `probesRefusal: false` takes the first 401 as final,
    /// for a caller that answers it itself. `still` asks before every attempt
    /// whether the source may still speak (`RequestRetryPolicy.courteously`).
    /// A failure is logged with its reason and rethrown.
    static func data(for request: URLRequest, lane: Lane = .api,
                     retry: Bool = true, repeatable: Bool = true, probesRefusal: Bool = true,
                     redirects: RedirectGuard? = nil,
                     still: StillAllowed? = nil) async throws -> (Data, HTTPURLResponse?) {
        let prepared = prepare(request, lane: lane)
        do {
            try ServerHeaders.admit(prepared)
            // Gutenberg's mirror, once, when www answers a server error or
            // rests (covers, the catalog dump, every file of www).
            return try await GutenbergMirror.fetch(prepared) { prepared in
                if lane == .stream || !retry {
                    let (data, response) = try await courteously(prepared, still: still) {
                        try await session(lane).data(for: prepared, delegate: redirects ?? RedirectGuard.following())
                    }
                    return (data, response as? HTTPURLResponse)
                }
                return try await RequestRetryPolicy.fetch(prepared, session: session(lane), redirects: redirects, repeatable: repeatable,
                                                          probesRefusal: probesRefusal, still: still)
            }
        } catch {
            log(failure: error, request: prepared, lane: lane)
            throw error
        }
    }

    static func data(from url: URL, lane: Lane = .api) async throws -> (Data, HTTPURLResponse?) {
        try await data(for: URLRequest(url: url), lane: lane)
    }

    /// A stream opened for its headers (the radio check): no retry, and
    /// the caller cancels the task once it has what it wanted. `redirects`
    /// as in `data`.
    static func bytes(for request: URLRequest, redirects: RedirectGuard? = nil) async throws -> (URLSession.AsyncBytes, URLResponse) {
        let prepared = prepare(request, lane: .stream)
        do {
            try ServerHeaders.admit(prepared)
            return try await courteously(prepared) {
                try await session(.stream).bytes(for: prepared, delegate: redirects ?? RedirectGuard.following())
            }
        } catch {
            log(failure: error, request: prepared, lane: .stream)
            throw error
        }
    }

    /// A body read in chunks as it arrives (the catalogue dump): a tear
    /// ends the chunks with its error after those that came. Gutenberg's
    /// mirror as in `data`; no retry, the caller runs a loop of its own.
    /// `still` as in `data`, once, before the answer is opened.
    static func chunks(for request: URLRequest, lane: Lane, still: StillAllowed? = nil) async throws -> (HTTPURLResponse?, AsyncThrowingStream<Data, Error>) {
        let prepared = prepare(request, lane: lane)
        do {
            try ServerHeaders.admit(prepared)
            return try await GutenbergMirror.open(prepared) { asked in
                let (bytes, response) = try await courteously(asked, still: still) {
                    try await session(lane).bytes(for: asked, delegate: RedirectGuard.following())
                }
                return (response as? HTTPURLResponse, chunks(of: bytes))
            }
        } catch {
            log(failure: error, request: prepared, lane: lane)
            throw error
        }
    }

    /// The size of a chunk handed on.
    static let chunkSize = 64 * 1024

    /// The bytes of one answer in chunks of 64 KiB, read in ONE task: the
    /// bytes never cross an actor one by one (before, every byte was an
    /// await on an actor, about 22 million for the dump). The chunk before
    /// a tear comes first, the tear after it; a stream that is let go ends
    /// the reading.
    private static func chunks(of bytes: URLSession.AsyncBytes) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let reading = Task {
                var chunk = Data()
                chunk.reserveCapacity(chunkSize)
                do {
                    for try await byte in bytes {
                        chunk.append(byte)
                        if chunk.count == chunkSize {
                            continuation.yield(chunk)
                            chunk = Data()
                            chunk.reserveCapacity(chunkSize)
                        }
                    }
                    if !chunk.isEmpty { continuation.yield(chunk) }
                    continuation.finish()
                } catch {
                    if !chunk.isEmpty { continuation.yield(chunk) }
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in reading.cancel() }
        }
    }

    /// A file downloaded to a temporary location (the importer). An answer
    /// outside 2xx is no file: its page is thrown away and the status is
    /// the error.
    static func download(from url: URL, lane: Lane = .api) async throws -> (URL, URLResponse) {
        let prepared = prepare(URLRequest(url: url), lane: lane)
        do {
            try ServerHeaders.admit(prepared)
            let (file, response) = try await courteously(prepared) {
                try await session(lane).download(for: prepared, delegate: RedirectGuard.following())
            }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                // bearable, because the system empties the temporary folder itself
                try? FileManager.default.removeItem(at: file)
                throw DownloadStatusError(status: http.statusCode)
            }
            return (file, response)
        } catch {
            log(failure: error, request: prepared, lane: lane)
            throw error
        }
    }

    /// An upload from a file (the importer's multipart body).
    static func upload(for request: URLRequest, fromFile file: URL, lane: Lane = .upload) async throws -> (Data, HTTPURLResponse?) {
        let prepared = prepare(request, lane: lane)
        do {
            try ServerHeaders.admit(prepared)
            let (data, response) = try await courteously(prepared) {
                try await session(lane).upload(for: prepared, fromFile: file, delegate: RedirectGuard.following())
            }
            return (data, response as? HTTPURLResponse)
        } catch {
            log(failure: error, request: prepared, lane: lane)
            throw error
        }
    }

    /// The session of one sign-in: the start and the exchange of a single
    /// sign-on, or the sign-in with a password, ride on it, so a cookie the
    /// server sets while signing in lives only as long as the flow (`close`)
    /// and never reaches the shared store. A request on it follows no
    /// redirect, so the single sign-on reads the provider's address from
    /// `Location`, unless the flow is built to follow them on the server's
    /// own host (`RedirectGuard.sameHost`), since the password rides in the
    /// body; it gets the server's headers and the courtesy gate like
    /// every request. `data(for:)` asks once, a single sign-on repeats as a
    /// whole; `retryingData(for:)` asks by the retry policy.
    nonisolated final class SignInFlow: Sendable {
        private let session = URLSession.signInFlow()
        private let followsRedirects: Bool

        init(followsRedirects: Bool = false) {
            self.followsRedirects = followsRedirects
        }

        /// The flow's own cookie store; nil when the session keeps none.
        var cookieStorage: HTTPCookieStorage? { session.configuration.httpCookieStorage }

        func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let prepared = HTTP.prepare(request, lane: .api)
            do {
                try ServerHeaders.admit(prepared)
                let (data, response) = try await HTTP.courteously(prepared) {
                    try await session.data(for: prepared,
                                           delegate: followsRedirects ? RedirectGuard.sameHost(as: prepared.url) : RedirectGuard.followingNone())
                }
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                return (data, http)
            } catch {
                HTTP.log(failure: error, request: prepared, lane: .api)
                throw error
            }
        }

        /// As `data(for:)`, by the retry policy of every other request (401
        /// once, 429 and 5xx twice, transient errors twice): the sign-in with
        /// a password, which a server that restarts answers with 502 or 503
        /// for a moment. `redirects` is the caller's own guard, for one that
        /// reads what it met.
        func retryingData(for request: URLRequest, redirects: RedirectGuard? = nil) async throws -> (Data, HTTPURLResponse) {
            let prepared = HTTP.prepare(request, lane: .api)
            do {
                let (data, response) = try await RequestRetryPolicy.fetch(
                    prepared, session: session,
                    redirects: redirects ?? (followsRedirects ? RedirectGuard.sameHost(as: prepared.url) : RedirectGuard.followingNone()))
                guard let http = response else { throw URLError(.badServerResponse) }
                return (data, http)
            } catch {
                HTTP.log(failure: error, request: prepared, lane: .api)
                throw error
            }
        }

        /// Ends the flow: its cookies go with the session.
        func close() {
            session.invalidateAndCancel()
        }
    }

    /// The cookie store a lane's session keeps its cookies in; nil when it
    /// keeps none.
    static func cookieStore(_ lane: Lane) -> HTTPCookieStorage? {
        session(lane).configuration.httpCookieStorage
    }

    /// The ways that ask their session once pass the same courtesy gate as
    /// each attempt of the retrying way.
    private static func courteously<Value>(_ request: URLRequest, still: StillAllowed? = nil,
                                           _ ask: () async throws -> (Value, URLResponse)) async throws -> (Value, URLResponse) {
        try await RequestRetryPolicy.courteously(request, still: still, ask)
    }

    // MARK: - What every request gets

    /// The identity, the headers of the request's server, and the https
    /// upgrade where the lane needs it.
    static func prepare(_ request: URLRequest, lane: Lane) -> URLRequest {
        var out = request
        AppUserAgent.applyIfMissing(to: &out)
        if lane == .feed || lane == .cover, let url = out.url {
            out.url = PodcastFeedAddress.upgraded(url)
        }
        // After the upgrade: the headers belong to the address that is asked.
        ServerHeaders.apply(to: &out)
        return out
    }

    /// The reason in the log, host only.
    static func log(failure error: Error, request: URLRequest, lane: Lane) {
        guard !error.isCancellation else { return }
        let host = request.url?.host ?? "-"
        let reason = FailureReason.of(error)
        Logger.library.notice("HTTP fail lane=\(lane.rawValue, privacy: .public) host=\(host, privacy: .public) reason=\(reason, privacy: .public)")
    }
}
