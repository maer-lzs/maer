// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// ONE message per refresh run. What it says, and where it leads.
///
/// The refresh already bundled per SHOW ("one message per show instead of one
/// per episode"), but not across them: five shows with new episodes meant five
/// messages and five sounds, because the posting loop built one content per
/// show. Bundling that stops at the show is not bundling. The run is the
/// event, so the run gets the message.
///
/// The text carries three cases, and each one says the most it honestly can:
/// a single new episode is worth naming; several episodes of one show are a
/// count under that show's name; several shows can only be counted.
///
/// The target is part of the message, not an afterthought: a message about ONE
/// show leads to that show, a collected one to the list of latest episodes.
/// "Opens the app" would put the reader back wherever they left off, which for
/// a collected message is nowhere near what it announced.
nonisolated enum NewEpisodeDigest {
    struct Show: Equatable, Sendable {
        let title: String
        let feedURL: String
        let newCount: Int
        /// The newest episode's title. Named only when it is the only one.
        let newestEpisodeTitle: String
    }

    /// Where a tap leads. Both cases are existing routes; nothing new to reach.
    enum Target: Equatable, Sendable {
        case show(feedURL: String)
        /// A show as a tapped message names it, by its feed key.
        case showOfKey(String)
        case latestEpisodes

        /// The target for a log line: which page, never the address, which
        /// may carry the access of a private feed.
        var logged: String {
            switch self {
            case .show, .showOfKey: "show"
            case .latestEpisodes: "latestEpisodes"
            }
        }
    }

    struct Message: Equatable, Sendable {
        let title: String
        let body: String
        let target: Target
    }

    /// The key a message carries its show's feed key under.
    private static let payloadKey = "maerPodcastFeedKey"
    /// The key a message of an earlier version carries the whole address
    /// under. Such a message can still stand in the notification centre.
    private static let addressKey = "maerPodcastFeedURL"

    /// What a message carries for its tap. The feed key names the show on
    /// this device and holds no address, which may carry the access of a
    /// private feed: the system keeps a delivered message outside the app.
    static func payload(of target: Target) -> [String: String] {
        switch target {
        case .show(let feedURL): [payloadKey: PodcastIdentity.feedKey(feedURL)]
        case .showOfKey(let key): [payloadKey: key]
        case .latestEpisodes: [:]
        }
    }

    /// Where the tap on a message leads, read from what it carries.
    static func target(payload: [AnyHashable: Any]) -> Target {
        if let key = payload[payloadKey] as? String { return .showOfKey(key) }
        if let feedURL = payload[addressKey] as? String { return .show(feedURL: feedURL) }
        return .latestEpisodes
    }

    /// The feed address of the page a tap opens; nil opens the latest
    /// episodes. A feed key is looked up among the shows held here. The
    /// server's are not stored, so a key none of them has is looked up again
    /// once they were read (`readsServer`). An address opens its show also
    /// when nobody follows it any more.
    @MainActor
    static func feedURL(of target: Target, feeds: @MainActor () -> [String],
                        readsServer: @MainActor () async -> Void) async -> String? {
        switch target {
        case .show(let feedURL): return feedURL
        case .latestEpisodes: return nil
        case .showOfKey(let key):
            func held() -> String? { feeds().first { !$0.isEmpty && PodcastIdentity.feedKey($0) == key } }
            if let feedURL = held() { return feedURL }
            await readsServer()
            return held()
        }
    }

    /// Groups messages of this kind in the notification centre.
    static let threadIdentifier = "maer.podcast.new-episodes"

    /// nil means there is nothing to say. Never a message about zero.
    static func message(for shows: [Show]) -> Message? {
        let withNews = shows.filter { $0.newCount > 0 }
        guard let first = withNews.first else { return nil }
        if withNews.count == 1 {
            return Message(
                title: first.title,
                body: first.newCount == 1
                    ? first.newestEpisodeTitle
                    : String(localized: "\(first.newCount) new episodes"),
                // The route to a show finds it by its feed; a show the
                // server names no feed for is reached through the list.
                target: first.feedURL.isEmpty ? .latestEpisodes : .show(feedURL: first.feedURL))
        }
        let episodes = withNews.reduce(0) { $0 + $1.newCount }
        return Message(
            title: String(localized: "New episodes"),
            body: String(localized: "\(episodes) new episodes in \(withNews.count) shows"),
            target: .latestEpisodes)
    }
}
