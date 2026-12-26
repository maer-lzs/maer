// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Subscriptions of a case's own in the place of the app's: app code that
/// asks `PodcastSubscriptions.shared` meets them. They stand on a folder of
/// their own and on the settings of the case, so the case carries
/// `.ownStores`. Audiobookshelf holds no show and counts as read.
@MainActor
enum OwnPodcastStore {
    static func run<T>(_ body: (PodcastSubscriptions) async throws -> T) async throws -> T {
        let settings = AppStorageKeys.store
        try openRSS()
        let folder = try OwnFolder()
        defer { folder.remove() }
        let subs = PodcastSubscriptions(fileURL: folder.file("podcast_subscriptions.json"), database: folder.database(),
                                        defaults: settings, isTheApp: false)
        await subs.ensureLoaded()
        subs.serverShows = { [] }
        subs.serverShowsRead = { true }
        subs.serverShowsWhole = { true }
        subs.readServerShows = {}
        return try await OwnSubscriptionStore.$current.withValue(subs) {
            let result = try await body(subs)
            await subs.awaitPendingWrites()
            return result
        }
    }

    /// The switches of the RSS source on, in the settings of the case: a
    /// refresh runs only with them.
    static func openRSS() throws {
        try #require(AppStorageKeys.store !== UserDefaults.standard, "the case needs settings of its own")
        AppStorageKeys.set(true, for: AppStorageKeys.podcastsTabEnabled)
        AppStorageKeys.set(true, for: AppStorageKeys.rssEnabled)
        try #require(AppStorageKeys.rssActive)
    }

    /// A gpodder server that takes every request: no device, no episode
    /// action, and the subscriptions named. `episodes` answers an upload of
    /// actions.
    static func gpodder(subscriptions: [String] = [],
                        episodes: @escaping @Sendable () -> LoopbackServer.Answer = { .json(#"{"timestamp": 7}"#) }) async throws -> LoopbackServer {
        try await LoopbackServer.start(answers(subscriptions: subscriptions, episodes: episodes))
    }

    /// The answers of that server, also for one whose list changes while it
    /// runs (`LoopbackServer.reply`).
    static func answers(subscriptions: [String],
                        episodes: @escaping @Sendable () -> LoopbackServer.Answer = { .json(#"{"timestamp": 7}"#) }) -> @Sendable (LoopbackServer.Request) -> LoopbackServer.Reply {
        let list = "[" + subscriptions.map { "\"\($0)\"" }.joined(separator: ",") + "]"
        return { request in
            if request.path.contains("/subscriptions/") { return .answer(.json(list)) }
            guard request.path.contains("/episodes/") else { return .answer(.json("[]")) }
            return .answer(request.method == "GET" ? .json(#"{"actions": [], "timestamp": 7}"#) : episodes())
        }
    }

    /// The sign-in of the case at that server, with the switch on.
    static func signIn(to server: LoopbackServer) {
        AppStorageKeys.gpodderServerURLValue = server.url().absoluteString
        AppStorageKeys.gpodderUsernameValue = "anna"
        AppStorageKeys.setGpodderPassword("gp-value-7")
        AppStorageKeys.set(true, for: AppStorageKeys.gpodderEnabled)
    }

    /// A show as a fetch of `feedURL` brings it, with one episode.
    static func show(_ feedURL: String, title: String = "Show") -> PodcastShow {
        let key = PodcastIdentity.feedKey(feedURL)
        return PodcastShow(id: "feed:\(key)", title: title, author: "Host", artworkURL: nil, description: nil,
                           feedURL: feedURL,
                           episodes: [PodcastEpisode(guid: "rss:\(key):1", title: "Ep", audioURL: "\(feedURL).mp3",
                                                     pubDate: 1_700_000_000_000, duration: 1800)])
    }
}
#endif
