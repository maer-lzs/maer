// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The ONE place that asks the two podcast sources for their shows and hands
/// the answer to `PodcastShowMerge`. Five call sites used to ask the pots
/// themselves; they now ask here.
///
/// The switch is asked HERE and not in the rule, because it is a fact about
/// this device at this moment and not about what „the same show" means.
@MainActor
enum PodcastShowSources {
    /// Every show the user should see right now, from both sources, each
    /// once. A source that is switched off contributes nothing.
    static func active() -> [PodcastShow] {
        PodcastShowMerge.merge(abs: absShows(), rss: rssShows())
    }

    /// The RSS side of this session, gated by its switch.
    private static func rssShows() -> [PodcastShow] {
        rssSide(PodcastSubscriptions.shared.shows, active: AppStorageKeys.rssActive)
    }

    /// The RSS side, gated by its switch like the Audiobookshelf side: with
    /// RSS off its shows are kept but shown nowhere. Pure.
    nonisolated static func rssSide(_ shows: [PodcastShow], active: Bool) -> [PodcastShow] {
        active ? shows : []
    }

    /// The ABS side alone, already gated by the source switch.
    ///
    /// `activeShows` means „not archived" and knows nothing about the switch,
    /// which is exactly the gap the three un-gated copies fell into.
    /// Whether any source shows a show, without merging them (`active()`
    /// merges every show of both sides).
    static func hasAny() -> Bool {
        !absShows().isEmpty || !rssShows().isEmpty
    }

    static func absShows() -> [PodcastShow] {
        AppStorageKeys.absPodcastsActive ? abs.activeShows : []
    }

    /// Whether `absShows` answers for this session: the source is off, or
    /// the server's shows were read. They are not stored, so before the
    /// first read an empty list says nothing (`ServerHolding.unread`).
    static func absShowsRead() -> Bool {
        !AppStorageKeys.absPodcastsActive || abs.showsRead
    }

    /// Whether a show `absShows` does not name is not on the server either:
    /// the source is off, or its last answer named every show.
    static func absShowsReadWhole() -> Bool {
        !AppStorageKeys.absPodcastsActive || abs.showsReadWhole
    }

    /// The feeds of server shows that did not read and are not held here
    /// (`ABSPodcastProvider.unreadFeedKeys`); none while the source is off.
    static func absUnreadFeedKeys() -> Set<String> {
        AppStorageKeys.absPodcastsActive ? abs.unreadFeedKeys : []
    }

    /// Whether the server's shows are missing because it did not answer.
    static func absDidNotAnswer() -> Bool { AppStorageKeys.absPodcastsActive && abs.didNotAnswer }

    /// Asks the server again because the person tapped for it.
    static func askAbsAgain() async { await abs.refresh() }

    /// Reads the server's shows unless this session already did.
    static func readAbsShows() async {
        await abs.refreshIfStale()
    }

    /// The feed address of the show a tapped message is about; nil opens the
    /// latest episodes. Asked among everything we own: a source switched off
    /// since the message still opens its show. A server that does not answer
    /// holds the tap three seconds at most.
    static func feedURL(tapped target: NewEpisodeDigest.Target) async -> String? {
        await NewEpisodeDigest.feedURL(of: target, feeds: { ownedShows().map(\.feedURL) }, readsServer: {
            guard !absShowsRead() else { return }
            await WaitLimit.wait(for: Task { await readAbsShows() }, atMost: .seconds(3))
        })
    }

    /// The one grip on the Audiobookshelf podcasts in this file.
    private static var abs: ABSPodcastProvider { ABSPodcastProvider.shared }

    /// Everything we OWN, from both sources, full lists.
    ///
    /// Deliberately not `active()`: no source switch and no archive filter,
    /// because a subscription survives both. Six places built this union by
    /// hand, every one of them to answer „which shows must NOT appear in the
    /// recommendations".
    static func ownedShows() -> [PodcastShow] {
        PodcastSubscriptions.shared.shows + abs.shows
    }

    /// The same as normalised feed addresses: the one set every surface
    /// keeps out of its recommendations and co-listened shows.
    static func ownedFeedKeys(of owned: [PodcastShow] = ownedShows()) -> Set<String> {
        PodcastShowMerge.normalizedFeeds(owned)
    }

    /// A list of found shows without the ones we own, by feed and by
    /// title: the one door for every catalog, chart and recommendation.
    static func excludingOwned(_ list: [PodcastSearchResult]) -> [PodcastSearchResult] {
        // One gathering of the owned shows serves both sets.
        let owned = ownedShows()
        return PodcastRecommendationsStore.excludingSubscribed(
            list, subscribedNormalizedFeeds: ownedFeedKeys(of: owned),
            subscribedTitles: owned.map(\.title))
    }

    /// A show's name from every stock on this device: what we own, then the
    /// listen log and the episodes kept from browsing, which remember a
    /// show nobody follows any more. The rule itself is
    /// `PodcastIdentity.showTitle(for:in:heard:)`. The stocks are the app's;
    /// a witness hands in its own.
    static func knownTitle(forShowId showId: String, owned: [PodcastShow]? = nil, log: PodcastListenLog = .shared,
                           browsed: BrowsedEpisodes = .shared, in defaults: UserDefaults = AppStorageKeys.store) -> String? {
        let heard = log.entries.values.map { (feedURL: $0.feedURL, title: $0.showTitle) }
            + browsed.allListened(defaults: defaults).map { (feedURL: $0.feedURL, title: $0.showTitle) }
        return PodcastIdentity.showTitle(for: showId, in: owned ?? ownedShows(), heard: heard)
    }


    /// Where the statistics put a show, for the person signed in now. What the
    /// device keeps is read once, at the first show of a server.
    static func statsRow(answered: AnsweredShows = .shared, log: PodcastListenLog = .shared) -> (String) -> String? {
        var known: (answered: Set<String>?, here: Set<String>)?
        return { showId in
            guard ItemNamespace.isABSPodcast(showId) else { return showId }
            let knows = known ?? (answered.shows(), Set((Array(ListeningStore.positions().keys) + Array(log.entries.keys))
                .compactMap(AppStorageKeys.podcastShowId(forEpisodeId:))))
            known = knows
            return ServerShowRow.of(showId, answered: knows.answered, heardHere: knows.here)
        }
    }

    /// The name the statistics give a show: the known one, else the show
    /// one of its heard episodes names; nil when nobody can name it.
    static func statsTitle(forShowId showId: String, episodeIds: [String]) -> String? {
        knownTitle(forShowId: showId)
            ?? episodeIds.lazy.compactMap { show(forEpisodeId: $0)?.title }.first { !$0.isEmpty }
    }

    /// Is this feed subscribed on either source? The subscribe badge and the
    /// source page asked this in their own words, in the same words.
    ///
    /// This deliberately does NOT go through `active()`, and the difference
    /// is the whole point: a subscription survives both archiving and a
    /// switched-off source. An archived ABS show is still subscribed on the
    /// server, so offering „subscribe" for it would subscribe a second time.
    /// `active()` answers what to SHOW, this answers what we OWN.
    static func isSubscribed(feedURL: String) -> Bool {
        PodcastShowMerge.contains(feedURL: feedURL, in: ownedShows())
    }

    /// The show an episode belongs to, whichever source carries it. Four
    /// surfaces asked the RSS provider by name, which knows only the RSS
    /// subscriptions: for an Audiobookshelf episode the answer was nothing,
    /// so its show badge and its premium lock never appeared.
    static func show(forEpisodeId id: String) -> PodcastShow? {
        show(forEpisodeId: id,
             subscribed: { PodcastSubscriptions.shared.episode(guid: $0)?.show },
             absShows: abs.shows)
    }

    /// The show of a page as the subscription stores know it. A show handed
    /// in by value (`seed`) ends the search: it came from a store, and the
    /// stores load asynchronously, so a page opened during a cold start
    /// would otherwise offer subscribing to a show that is subscribed.
    nonisolated static func stored(seed: PodcastShow?, normalizedFeed: String,
                                   subscribed: [PodcastShow], absShows: [PodcastShow]) -> PodcastShow? {
        if let id = seed?.id, ItemNamespace.isABSPodcast(id) {
            return absShows.first { $0.id == id } ?? seed
        }
        if let found = subscribed.first(where: {
            PodcastIdentity.normalizeFeedURL($0.feedURL) == normalizedFeed
        }) { return found }
        if let found = absShows.first(where: {
            PodcastIdentity.normalizeFeedURL($0.feedURL) == normalizedFeed
        }) { return found }
        return seed
    }

    /// The rule: the episode's id names its source, and the source is asked.
    nonisolated static func show(forEpisodeId id: String,
                                 subscribed: (String) -> PodcastShow?,
                                 absShows: [PodcastShow]) -> PodcastShow? {
        if ItemNamespace.isABSPodcast(id) {
            // The id names its show (`abspod:<show>:<episode>`): read it
            // from there; the search through every episode of every show,
            // per asked episode, stays only as the way back.
            if let named = absShows.first(where: { id.hasPrefix($0.id + ":") }) { return named }
            return absShows.first { $0.episodes.contains { $0.guid == id } }
        }
        return subscribed(id)
    }
}
