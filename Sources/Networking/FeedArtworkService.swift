// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// Resolves a podcast feed's CHANNEL artwork lazily and caches it.
/// Curated entries carry no artwork of their own (they never touch the
/// directory search that hands the catalog rows their images). But the
/// feeds all state one. Deliberately GENERIC, not a radio-play special
/// path: every future curation and every directory hit without artwork
/// inherits it.
///
/// Manners like the other lookup chains: identifying UA, a RANGED request
/// (the channel image sits in the first KB. No full feed parse, and the
/// reading ends after the head even when a server ignores Range),
/// session cache plus a persisted one INCLUDING negatives with a TTL.
actor FeedArtworkService {
    static let shared = FeedArtworkService()

    /// The store the results live in, as a suite name opened here (a
    /// `UserDefaults` cannot be sent into an actor). A witness hands in its
    /// own suite and reads it afterwards; the app passes nothing.
    private let defaults: UserDefaults

    init(suite: String? = nil) {
        self.defaults = suite.flatMap { UserDefaults(suiteName: $0) } ?? AppStorageKeys.store
    }

    private var cache: [String: URL?] = [:]   // key of the address → artwork (nil = negative)
    private var persistedLoaded = false

    /// The curation changes rarely. A generous span, but not eternal:
    /// public-broadcast image URLs rotate, which is exactly why nothing is
    /// hard-wired into the curation data. Written down in the door's one
    /// directory under `feed|<key of the address>` (`PodcastIdentity.feedKey`),
    /// never the address: a private feed's address carries its secret, and
    /// the key name stood in the settings beside the store of the
    /// subscriptions. A negative for 7 days, a found picture for 30.
    private static let memoPrefix = "feed|"
    private static let positiveTTL: TimeInterval = 30 * 24 * 3600
    private static let negativeTTL: TimeInterval = 7 * 24 * 3600

    /// The key the cache and the directory know a feed by.
    private static func memoKey(_ feedURL: String) -> String { PodcastIdentity.feedKey(feedURL) }

    private func loadPersistedIfNeeded() {
        guard !persistedLoaded else { return }
        persistedLoaded = true
        // An entry written under an address goes: it costs one more question.
        for name in Artwork.Memo.entries(prefix: Self.memoPrefix, defaults: defaults).keys where name.contains("://") || name.contains("/") {
            _ = Artwork.Memo.forget(Self.memoPrefix + name, defaults: defaults)
        }
        for (key, answer) in Artwork.Memo.answers(prefix: Self.memoPrefix, defaults: defaults) {
            switch answer {
            case .found(let raw): cache[key] = URL(string: raw)
            case .missing: cache[key] = URL?.none
            }
        }
    }

    private func persistResult(feedURL: String, url: URL?) {
        let now = Date().timeIntervalSince1970
        Artwork.Memo.remember(Self.memoPrefix + Self.memoKey(feedURL), value: url?.absoluteString,
                              until: now + (url == nil ? Self.negativeTTL : Self.positiveTTL), now: now,
                              defaults: defaults)
    }

    /// The channel artwork for a feed; nil when the feed states none (cached
    /// as a negative, so a miss costs one request, not one per appearance).
    /// `fetch` is injectable: the failure-vs-absence decision is what the
    /// witness pins, not the transport.
    func artworkURL(feedURL: String,
                    fetch: @escaping @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse?) = { try await FeedArtworkService.head($0) }) async -> URL? {
        loadPersistedIfNeeded()
        let memo = Self.memoKey(feedURL)
        if let cached = cache[memo] { return cached }
        // Source gate for NEW lookups only. Anything already resolved keeps
        // showing (the effect line promises exactly that).
        guard ExternalSources.isAllowed(ExternalSources.feedArtwork, defaults: defaults) else { return nil }
        guard let url = PodcastFeedAddress.requestURL(feedURL),
              await Reachability.isConnected() else { return nil }
        // A tile stays a moment before the network is asked (`TileDwell`);
        // a tile that left asks nothing.
        guard await TileDwell.stood(TileDwell.lookup) else { return nil }
        // Asked again after the waits, with nothing awaited between the
        // question and the flight: two tiles of one feed that appeared
        // before the first answer both passed the cache and both fetched
        // the head. The second now waits for the first one's flight.
        if let cached = cache[memo] { return cached }
        if let running = inFlight[memo] { return await running.value }
        let flight = Task { await self.fetchHead(feedURL: feedURL, url: url, fetch: fetch) }
        inFlight[memo] = flight
        let resolved = await flight.value
        inFlight[memo] = nil
        return resolved
    }

    /// The head of an answer: the reading ends once enough arrived, which
    /// cancels the rest of a feed whose server ignores the range.
    @Sendable static func head(_ request: URLRequest) async throws -> (Data, HTTPURLResponse?) {
        let (response, chunks) = try await HTTP.chunks(for: request, lane: .api, still: ExternalSources.still(ExternalSources.feedArtwork))
        var data = Data()
        for try await chunk in chunks {
            data.append(chunk)
            if data.count >= FeedArtworkLookup.headByteCount { break }
        }
        return (data, response)
    }

    /// The flights on their way, by the key of the address.
    private var inFlight: [String: Task<URL?, Never>] = [:]

    /// The head of one feed, read for its channel picture, the answer kept.
    private func fetchHead(feedURL: String, url: URL,
                           fetch: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse?)) async -> URL? {
        var request = URLRequest(url: url)
        request.setValue("bytes=0-\(FeedArtworkLookup.headByteCount - 1)", forHTTPHeaderField: "Range")
        var resolved: URL?
        let started = Date()
        do {
            let (data, http) = try await fetch(request)
            let ok = (http?.statusCode).map { (200...299).contains($0) } ?? true
            Logger.rss.notice("\(Self.fetchLine(feed: LogAddress.of(feedURL), status: http?.statusCode, bytes: data.count, ms: Int(Date().timeIntervalSince(started) * 1000), reason: ok ? "ok" : "status=\(http?.statusCode ?? 0)"), privacy: .public)")
            if let status = http?.statusCode, !(200...299).contains(status) {
                // Failure ≠ absence. Only "there is none" is an answer about
                // the picture: a feed that is gone has no channel image, and
                // that is booked like a head that names none. A refusal, a
                // pause or a server error is a failure: session-only,
                // retried next time. A 401 page read as "feed states no
                // image" once persisted a 7-day negative.
                let meaning = StatusMeaning.from(status: status)
                guard meaning.isAbsence else {
                    Logger.rss.error("HOERSPIEL artwork feed=\(LogAddress.of(feedURL), privacy: .public) → FAILED: HTTP \(status) \(String(describing: meaning), privacy: .public)")
                    return nil
                }
                resolved = nil
            } else {
                // What arrived may run past the head; only the head is read.
                let head = String(decoding: data.prefix(FeedArtworkLookup.headByteCount), as: UTF8.self)
                resolved = FeedArtworkLookup.channelImageURL(fromHead: head)
            }
        } catch {
            Logger.rss.notice("\(Self.fetchLine(feed: LogAddress.of(feedURL), status: nil, bytes: 0, ms: Int(Date().timeIntervalSince(started) * 1000), reason: ArchiveOrgClient.fetchReason(error)), privacy: .public)")
            // A failed fetch is NOT a negative result. No caching, the next
            // appearance may well succeed (offline, transient 5xx).
            Logger.rss.error("HOERSPIEL artwork feed=\(LogAddress.of(feedURL), privacy: .public) → FAILED: \(FailureReason.of(error), privacy: .public)")
            return nil
        }
        cache[Self.memoKey(feedURL)] = resolved
        persistResult(feedURL: feedURL, url: resolved)
        Logger.rss.notice("HOERSPIEL artwork feed=\(LogAddress.of(feedURL), privacy: .public) → \(resolved == nil ? "miss" : "hit", privacy: .public)")
        return resolved
    }

    /// One line per network fetch of a feed head, in the shape of the
    /// catalogue's metadata line, so a device log counts both the same way:
    /// runs, and why each one ended. The feed address comes in the form
    /// of the log (`LogAddress`), without its query and without access in the path.
    nonisolated static func fetchLine(feed: String, status: Int?, bytes: Int, ms: Int, reason: String) -> String {
        "FEEDART fetch feed=\(feed) status=\(status.map(String.init) ?? "-") bytes=\(bytes) ms=\(ms) reason=\(reason)"
    }
}
