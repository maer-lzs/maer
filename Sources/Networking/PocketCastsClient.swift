// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

enum PocketCastsError: Error, LocalizedError {
    case loginRejected
    case unreachable
    /// The interface answered, but not in the measured form. Named by the
    /// door in the log line, so a report says where it changed; a name
    /// never stands in the sentence.
    case changed(String)

    /// The change, said in the log where it is found.
    static func changedAt(_ door: String) -> PocketCastsError {
        Logger.library.error("POCKETCASTS interface changed at \(door, privacy: .public)")
        return .changed(door)
    }

    /// What a status that is no success says of a door: 429 and 5xx come from
    /// a service that is busy or down, every other one from a door that is
    /// no longer the measured one.
    static func refused(_ status: Int, at door: String) -> PocketCastsError {
        guard status == 429 || (500...599).contains(status) else { return changedAt("\(door) \(status)") }
        Logger.library.error("POCKETCASTS does not answer now at \(door, privacy: .public) status=\(status)")
        return .unreachable
    }

    var errorDescription: String? {
        switch self {
        case .loginRejected: String(localized: "Pocket Casts rejected the sign-in. Signed in with Apple or Google? Set a password on pocketcasts.com under “Forgot password” first.")
        case .unreachable: String(localized: "Pocket Casts is not reachable.")
        case .changed: String(localized: "Pocket Casts has changed its interface.")
        }
    }
}

/// One pass over a Pocket Casts account: sign in, list the subscriptions,
/// resolve their feeds, read the listening states and the episode
/// details, hand back the library. Nothing is stored: the credentials
/// live in this call, the token dies with it. Only the person's own
/// account is read, and only when they tap.
nonisolated enum PocketCastsClient {
    static let apiHost = "api.pocketcasts.com"
    static let refreshHost = "refresh.pocketcasts.com"
    static let cacheHost = "cache.pocketcasts.com"

    /// Where a read may follow a redirect: only to a host of Pocket Casts
    /// over https, so the token in its header stays with them. The sign-in
    /// follows none at all: its body carries the password.
    static func followsTo(_ target: URL) -> Bool {
        target.scheme?.lowercased() == "https"
            && [apiHost, refreshHost, cacheHost].contains(target.host?.lowercased() ?? "")
    }

    /// The reads' rule as a guard of the session.
    private static var readRedirects: RedirectGuard { RedirectGuard(allows: { followsTo($0) }) }

    /// Sends one request with the redirects it may follow and answers body
    /// and response.
    typealias Sender = (URLRequest, RedirectGuard) async throws -> (Data, HTTPURLResponse?)

    private static func sendLive(_ request: URLRequest, _ redirects: RedirectGuard) async throws -> (Data, HTTPURLResponse?) {
        try await RequestRetryPolicy.fetch(request, redirects: redirects)
    }

    /// `sending` is the way out of both steps; a witness answers in its place.
    static func readLibrary(email: String, password: String,
                            progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in },
                            sending: Sender = { try await sendLive($0, $1) }) async throws -> ForeignLibrary {
        let token = try await signIn(email: email, password: password, sending: sending)
        return try await readLibrary(token: token, progress: progress, wire: { try await sendOrUnreachable($0, sending: sending) })
    }

    /// The read behind any sign-in. The password door above is one way
    /// to a token; a session token from Pocket Casts' own sign-in flow
    /// would be another and needs nothing below this line changed.
    /// `wire` sends one request and answers body and status; a witness
    /// answers in its place.
    static func readLibrary(token: String,
                            progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in },
                            wire: (URLRequest) async throws -> (Data, Int) = { try await sendOrUnreachable($0) }) async throws -> ForeignLibrary {
        let listData = try await post("https://\(apiHost)/user/podcast/list", json: ["v": 1], token: token, door: "list", wire: wire)
        guard let podcasts = PocketCastsAPI.podcasts(from: listData) else { throw PocketCastsError.changedAt("list") }
        let feedsData = try await post("https://\(refreshHost)/import/export_feed_urls",
                                       json: ["uuids": podcasts.map(\.uuid)], token: nil, door: "feeds", wire: wire)
        guard let feeds = PocketCastsAPI.feedURLs(from: feedsData) else { throw PocketCastsError.changedAt("feeds") }

        var states: [String: [PocketCastsAPI.EpisodeState]] = [:]
        var episodes: [String: [PocketCastsAPI.CachedEpisode]] = [:]
        var lookedUp: Set<String> = []
        var lookupBudget = lookupCap
        var lookupAsked = 0
        var lookupAnswered = 0
        var withoutStates = 0
        for (index, podcast) in podcasts.enumerated() {
            progress(index + 1, podcasts.count)
            guard feeds[podcast.uuid] != nil else { continue }
            // One show whose states do not come costs that show's states,
            // never the import: the show is still subscribed, and the others
            // bring theirs. A changed shape of the answer still ends it,
            // because then no show would read.
            let stateData: Data
            do {
                stateData = try await post("https://\(apiHost)/user/podcast/episodes",
                                           json: ["uuid": podcast.uuid], token: token, door: "episodes", wire: wire)
            } catch {
                if error.isCancellation { throw error }
                Logger.rss.notice("FOREIGN states not read show=\(PodcastIdentity.stableHash(podcast.uuid), privacy: .public) reason=\(FailureReason.of(error), privacy: .public)")
                withoutStates += 1
                continue
            }
            guard let rows = PocketCastsAPI.episodeStates(from: stateData) else { throw PocketCastsError.changedAt("episodes") }
            let listened = rows.filter { $0.finished || $0.inProgress }
            guard !listened.isEmpty else { continue }
            states[podcast.uuid] = listened
            // The cache knows title and enclosure; a podcast it does not
            // carry, or whose cache does not answer, still yields states,
            // which then match by nothing and are named as unmatched.
            let cacheData: Data?
            do {
                cacheData = try await get("https://\(cacheHost)/podcast/full/\(podcast.uuid)", door: "cache", wire: wire)
            } catch {
                if error.isCancellation { throw error }
                Logger.rss.notice("FOREIGN cache not read show=\(PodcastIdentity.stableHash(podcast.uuid), privacy: .public) reason=\(FailureReason.of(error), privacy: .public)")
                cacheData = nil
            }
            let cached = cacheData.flatMap(PocketCastsAPI.cachedPodcast(from:))
            episodes[podcast.uuid] = cached?.episodes ?? []
            // The cache answers per show id. Hold its name against the
            // account list and count what it carries against the states:
            // a cache that names another show, or carries fewer episodes
            // than the account has states for, explains states whose
            // titles belong to nothing the person has. Hashed ids, titles
            // private.
            let listTitle = podcast.title ?? ""
            let cacheTitle = cached?.title ?? ""
            let known = Set(cached?.episodes.map(\.uuid) ?? [])
            let withoutCache = listened.filter { !known.contains($0.uuid) }.count
            Logger.rss.notice("FOREIGN cache show=\(PodcastIdentity.stableHash(podcast.uuid), privacy: .public) states=\(listened.count) cached=\(known.count) statesWithoutCache=\(withoutCache) cacheTitle=\(cacheTitle.isEmpty ? "none" : "present", privacy: .public)")
            if !listTitle.isEmpty, !cacheTitle.isEmpty,
               listTitle.compare(cacheTitle, options: [.caseInsensitive, .diacriticInsensitive]) != .orderedSame {
                Logger.rss.warning("FOREIGN cache-mismatch show=\(PodcastIdentity.stableHash(podcast.uuid), privacy: .public) list=\(listTitle, privacy: .private) cache=\(cacheTitle, privacy: .private)")
            }
            // The states the cache has no handle for are asked for by
            // themselves, once each, within the import's budget. A refusal
            // or an unknown shape ends the asking for this import; the
            // import goes on without it.
            let missing = listened.filter { !known.contains($0.uuid) }.map(\.uuid)
            if !missing.isEmpty, lookupBudget > 0 {
                let started = Date()
                let round = await lookupRound(uuids: missing, budget: lookupBudget) { uuid in
                    try await wire(request("https://\(apiHost)/user/episode", json: ["uuid": uuid], token: token))
                }
                lookupBudget -= round.asked
                lookupAsked += round.asked
                lookupAnswered += round.answered
                episodes[podcast.uuid, default: []] += round.details.map {
                    PocketCastsAPI.CachedEpisode(uuid: $0.uuid, title: $0.title, enclosureURL: $0.enclosureURL, duration: nil)
                }
                lookedUp.formUnion(round.details.map(\.uuid))
                let ms = Int(Date().timeIntervalSince(started) * 1000)
                Logger.rss.notice("FOREIGN lookup show=\(PodcastIdentity.stableHash(podcast.uuid), privacy: .public) asked=\(round.asked) answered=\(round.answered) titled=\(round.titled) addressed=\(round.addressed) ms=\(ms) status=\(round.status, privacy: .public)")
                if round.status != "ok" { lookupBudget = 0 }
            }
        }
        var library = PocketCastsAPI.library(podcasts: podcasts, feedURLs: feeds, states: states,
                                             episodes: episodes, lookedUp: lookedUp)
        library.lookupAsked = lookupAsked
        library.lookupAnswered = lookupAnswered
        library.showsWithoutStates = withoutStates
        Logger.rss.notice("POCKETCASTS read: podcasts=\(podcasts.count) feeds=\(feeds.count) states=\(library.states.count)")
        return library
    }

    /// At most this many episodes are asked for by themselves in one
    /// import: the answer is one request per state, and Pocket Casts is
    /// not ours to hammer.
    static let lookupCap = 300

    /// What one show's asking round came to.
    struct LookupOutcome: Sendable, Equatable {
        var asked = 0
        var answered = 0
        var titled = 0
        var addressed = 0
        /// `ok`, else the status or the class that ended the round
        /// (`429`, `503`, `decode`, `unreachable`).
        var status = "ok"
        var details: [PocketCastsAPI.EpisodeDetail] = []
    }

    /// Asks for each id in turn, one request after the other, until the
    /// budget is spent. 404 is a clean "not known", the round goes on; a
    /// 429 or 5xx, another status, an unreachable host or an answer in an
    /// unknown shape ends the round with its name. Pure over the fetch
    /// closure, so the witnesses drive it without a network.
    static func lookupRound(uuids: [String], budget: Int,
                            fetch: (String) async throws -> (Data, Int)) async -> LookupOutcome {
        var outcome = LookupOutcome()
        for uuid in uuids.prefix(max(0, budget)) {
            outcome.asked += 1
            let data: Data
            let status: Int
            do {
                (data, status) = try await fetch(uuid)
            } catch {
                outcome.status = "unreachable"
                break
            }
            if status == 404 { continue }
            guard (200...299).contains(status) else {
                outcome.status = "\(status)"
                break
            }
            guard let detail = PocketCastsAPI.episodeDetail(from: data) else {
                outcome.status = "decode"
                break
            }
            outcome.answered += 1
            if detail.title != nil { outcome.titled += 1 }
            if detail.enclosureURL != nil { outcome.addressed += 1 }
            outcome.details.append(detail)
        }
        return outcome
    }

    private static func signIn(email: String, password: String, sending: Sender) async throws -> String {
        let data: Data
        let status: Int
        do {
            (data, status) = try await send(request("https://\(apiHost)/user/login",
                                                    json: ["email": email, "password": password, "scope": "webplayer"],
                                                    token: nil),
                                            redirects: .followingNone(), sending: sending)
        } catch {
            throw unreachable(error, host: apiHost)
        }
        if (300...399).contains(status) {
            Logger.rss.error("POCKETCASTS login redirect \(status), not followed")
            throw PocketCastsError.changedAt("login redirect")
        }
        if status == 401 || status == 403 { throw PocketCastsError.loginRejected }
        guard (200...299).contains(status) else { throw PocketCastsError.refused(status, at: "login") }
        guard let token = PocketCastsAPI.token(from: data) else { throw PocketCastsError.changedAt("login") }
        return token
    }

    private static func post(_ url: String, json: [String: Any], token: String?, door: String,
                             wire: (URLRequest) async throws -> (Data, Int)) async throws -> Data {
        let (data, status) = try await wire(request(url, json: json, token: token))
        guard (200...299).contains(status) else { throw PocketCastsError.refused(status, at: door) }
        return data
    }

    private static func get(_ url: String, door: String,
                            wire: (URLRequest) async throws -> (Data, Int)) async throws -> Data {
        guard let target = URL(string: url) else { throw PocketCastsError.changedAt(door) }
        var request = URLRequest(url: target)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, status) = try await wire(request)
        guard (200...299).contains(status) else { throw PocketCastsError.refused(status, at: door) }
        return data
    }

    private static func request(_ url: String, json: [String: Any], token: String?) throws -> URLRequest {
        guard let target = URL(string: url) else { throw PocketCastsError.changedAt("url") }
        var request = URLRequest(url: target)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONBody.data(json)
        return request
    }

    private static func sendOrUnreachable(_ request: URLRequest,
                                          sending: Sender = { try await sendLive($0, $1) }) async throws -> (Data, Int) {
        do {
            return try await send(request, redirects: readRedirects, sending: sending)
        } catch {
            throw unreachable(error, host: request.url?.host ?? "?")
        }
    }

    /// What a request without an answer throws: the person's cancel as it
    /// is, everything else as the host that was not reached.
    private static func unreachable(_ error: Error, host: String) -> Error {
        if error.isCancellation { return error }
        Logger.rss.error("POCKETCASTS unreachable: \(host, privacy: .public) reason=\(FailureReason.of(error), privacy: .public)")
        return PocketCastsError.unreachable
    }

    /// The last response with its status; a URL-level failure throws.
    private static func send(_ request: URLRequest, redirects: RedirectGuard, sending: Sender) async throws -> (Data, Int) {
        let (data, response) = try await sending(request, redirects)
        return (data, response?.statusCode ?? 0)
    }
}
