// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The rows the app's tabs and the car both show, each asked in one place:
/// a tab and the car never answer the same question from two copies.
@MainActor
enum SharedRows {
    /// What the podcast server says about its episodes, by the item's id.
    static var knownServerStands: [String: BookProgress] { ABSPodcastProvider.shared.episodeProgress }

    /// Last-played moment of an item from the local position store, 0 if
    /// none.
    static func localTimestamp(_ id: String) -> Double {
        ProgressMark.timestamp(ListeningStore.backup(id)) ?? 0
    }

    /// The moment an episode was last heard, as its card names it: the
    /// newer of the local and the server's stand. Hiding it, its place on
    /// Continue and its row in the podcast tab read this one clock.
    static func episodeMoment(_ id: String, serverStands: [String: BookProgress]) -> Double {
        HomeSections.lastPlayedMs(
            local: localTimestamp(id),
            server: serverStands[id]?.lastUpdate ?? 0,
            // What plays is the newest thing: its stand is written every
            // thirty seconds, and a stand arriving from another device
            // between two writes does not push it down the row.
            playingNowMs: PlayingNow.momentMs(forId: id))
    }

    /// Takes an episode off Continue, from the entry of its menu.
    static func hideEpisode(_ id: String, serverStands: [String: BookProgress] = knownServerStands) {
        ContinueHiddenStore.hide(id: id, lastUpdate: episodeMoment(id, serverStands: serverStands))
    }

    /// The episodes that are not hidden from Continue, for the rows of the
    /// podcast tab.
    static func notHidden(_ episodes: [LibraryItem], hidden: [String: Double] = ContinueHiddenStore.markers(),
                          serverStands: [String: BookProgress] = knownServerStands) -> [LibraryItem] {
        guard !hidden.isEmpty else { return episodes }
        return episodes.filter {
            !ContinueHidden.isHidden(id: $0.id, lastUpdate: episodeMoment($0.id, serverStands: serverStands), markers: hidden)
        }
    }

    /// The two streams of Continue, books and episodes, each on one clock
    /// (ms) by last played; `episodesShown` without the hidden ones. Books
    /// come filtered from the view model.
    static func continueStreams(books: [LibraryEntry], episodes followedEpisodes: [LibraryItem],
                                hidden: [String: Double],
                                browsed: [LibraryItem] = browsedEpisodes(),
                                serverStands: [String: BookProgress] = knownServerStands)
        -> (books: [(id: String, ts: Double)], episodes: [(id: String, ts: Double)],
            episodesShown: [(id: String, ts: Double)]) {
        // The episodes of the followed shows, then the ones begun of shows
        // nobody follows (`ContinueSources.startedEpisodes`), each once.
        let followedIds = Set(followedEpisodes.map(\.id))
        let episodes = followedEpisodes + browsed.filter { !followedIds.contains($0.id) }
        let bookStream = books.map {
            (id: $0.id, ts: HomeSections.lastPlayedMs(
                local: localTimestamp($0.id),
                server: $0.progress?.lastUpdate ?? 0,
                playingNowMs: PlayingNow.momentMs(forId: $0.id)))
        }
        let episodeStream = episodes.map { (id: $0.id, ts: episodeMoment($0.id, serverStands: serverStands)) }
        // The marker acts on the whole mixed row, so hiding works the same
        // for a book and an episode; episodes are filtered here, where the
        // streams meet.
        let shown = episodeStream.filter {
            !ContinueHidden.isHidden(id: $0.id, lastUpdate: $0.ts, markers: hidden)
        }
        return (bookStream, episodeStream, shown)
    }

    /// The episodes begun of shows nobody follows, as items: the fourth
    /// source of Continue (`ContinueSources.startedEpisodes`); an episode
    /// this device cannot name any more stays out. The episode's duration
    /// from its feed tells its end where the entry carries none.
    static func browsedEpisodes() -> [LibraryItem] {
        let session = AppSession.shared
        // Once per run, not once per stand: the own feeds and the feed
        // table (measured on a device, both per stand were most of a
        // switch to Start).
        let owned = PodcastShowSources.ownedFeedKeys()
        let feeds = PodcastSubscriptions.shared.episodeFeeds()
        return ContinueSources.startedEpisodes(positions: ListeningStore.positions(),
                                               episodeIsFollowed: { episodeIsFollowed($0, feeds: feeds, owned: owned) },
                                               feedDuration: { session.playableItem(forId: $0)?.media?.duration ?? 0 })
            .compactMap { session.playableItem(forId: $0.id) }
    }

    /// Whether an episode belongs to a show this device follows, in either
    /// home: its feed, from the subscriptions or the browsed halves, among
    /// the followed feeds. An episode whose feed is unknown counts as
    /// followed and stays out, because this device cannot name it: its
    /// title comes from the same three places as its feed
    /// (`RSSProvider.libraryItem(forEpisodeId:)`), so it would stand in no
    /// row either way.
    static func episodeIsFollowed(_ episodeId: String, feeds: EpisodeFeedLookup, owned: Set<String>) -> Bool {
        guard let feed = feeds.feed(of: episodeId) else { return true }
        return owned.contains(PodcastIdentity.normalizeFeedURL(feed))
    }

    /// Continue across books and episodes, ranked by last played, as ids.
    static func continueIds(limit: Int) async -> [String] {
        let shows = PodcastAutoContinue.allShows()
        let sections = await PodcastSections.computeDetached(
            shows: shows, snapshot: PodcastSections.snapshot(shows: shows))
        let streams = continueStreams(books: AppSession.shared.libraryViewModel.continueListening,
                                      episodes: sections.nextUp,
                                      hidden: ContinueHiddenStore.markers())
        return HomeSections.byRecency([streams.books, streams.episodesShown], limit: limit)
    }

    /// Continue in the podcast tab: the episodes under way, the most
    /// recently played first, without what the person hid from Continue.
    static func continueEpisodeIds(limit: Int) async -> [String] {
        let shows = PodcastAutoContinue.allShows()
        let sections = await PodcastSections.computeDetached(
            shows: shows, snapshot: PodcastSections.snapshot(shows: shows))
        let streams = continueStreams(books: [], episodes: sections.nextUp,
                                      hidden: ContinueHiddenStore.markers())
        return HomeSections.byRecency([streams.episodesShown], limit: limit)
    }

    /// The newest episode of every show, own and listened along.
    static func newEpisodeIds(limit: Int = 30) -> [String] {
        newEpisodeIds(shows: PodcastShowSources.active() + CoListenedShows.shows(), limit: limit)
    }

    /// The newest episode per show for given shows, remembered while the
    /// shows stay the same: Home and the car ask again and again, and the
    /// row went through every episode of every show each time. The key
    /// costs one pass over the shows: id, number of episodes, the first and
    /// the last episode.
    static func newEpisodeIds(shows: [PodcastShow], limit: Int) -> [String] {
        let key = shows.map { "\($0.id)|\($0.episodes.count)|\($0.episodes.first?.guid ?? "")|\($0.episodes.last?.guid ?? "")" }
        if let memo = newEpisodeMemo, memo.key == key, memo.limit == limit { return memo.ids }
        newEpisodeBuilds += 1
        let ids = PodcastSections.newestPerShow(shows: shows, limit: limit)
        newEpisodeMemo = (key, limit, ids)
        return ids
    }

    private static var newEpisodeMemo: (key: [String], limit: Int, ids: [String])?

    /// How often the row was built, for the witness.
    private(set) static var newEpisodeBuilds = 0

    /// A show's episodes in the order its page shows them, by its stored
    /// sort.
    static func showEpisodes(_ show: PodcastShow, defaults: UserDefaults = AppStorageKeys.store) -> [LibraryItem] {
        let preferences = PodcastShowPreferences.load(showId: show.id, mode: PodcastEpisodeOrder.mode(of: show), defaults: defaults)
        return PodcastEpisodeOrder.ordered(show, newestFirst: preferences.newestFirst)
    }

    /// The albums and server playlists the music rows stand on: a server's
    /// shelf of recently played albums, then the started albums and heard
    /// server playlists Start resolved beside it, which "Listen Again"
    /// carries too. None without a music server.
    static func musicHeard(shelf: [LibraryItem]) -> [LibraryItem] {
        guard AppStorageKeys.musicServerActive else { return [] }
        return LateMusicValues.merged(shelf: shelf, started: LateMusicValues.shared.recentAlbums)
    }

    /// The music tab's "Recently Played": the albums and server playlists
    /// heard (`musicHeard`) and the catalogue titles started as album
    /// tracks, merged by time, each dated like in "Listen Again".
    static func musicRecentlyPlayed(heard: [LibraryItem]) -> [RecentlyPlayedRow.Entry] {
        let positions = ListeningStore.positions()
        let tracks = ContinueSources.positionless(positions: positions,
                                                  serverKnows: [],
                                                  hiddenMarkers: ContinueHiddenStore.markers())
        return RecentlyPlayedRow.merged(
            albums: heard.map(\.id),
            albumTimes: RecentlyPlayedRow.shelfMoments(heard, server: LateMusicValues.shared.progress,
                                                       positions: positions, plays: PlaylistPlaysStore.moments()),
            continued: [], stations: [], stationTimes: [:],
            catalog: tracks.map(\.id), catalogTimes: RecentlyPlayedRow.catalogTimes(tracks),
            limit: Int.max)
    }

    /// The own list a tile of "Listen Again" stands for.
    static func listenAgainList(_ id: String) -> MaerPlaylists.Playlist? {
        MaerPlaylists.shared.playlist(id: id)
    }

    /// What "Remove from Listen Again" marks for a tile of the row: an own
    /// list at the moment it was heard, a server playlist at its stand or
    /// its shuffle from the card, whichever is newer; an album of the
    /// server's shelf (handed in) at its newest listen, which the row reads
    /// the same way, so the mark holds until a newer one.
    static func listenAgainTile(_ id: String, album: LibraryItem? = nil) -> ListenAgainTile? {
        let plays = PlaylistPlaysStore.moments()
        if listenAgainList(id) != nil {
            return ListenAgainTile(id: id, momentMs: plays[id] ?? 0)
        }
        let server = LateMusicValues.shared.progress[id]
        if let album {
            let moment = RecentlyPlayedRow.albumMomentMs(server: server, position: ListeningStore.positions()[id], album: album)
            return ListenAgainTile(id: id, momentMs: max(moment, plays[id] ?? 0))
        }
        guard AppSession.shared.musicProvider(for: id).kind(of: id) == .playlist else { return nil }
        return ListenAgainTile(id: id, momentMs: max(server?.lastUpdate ?? 0, plays[id] ?? 0))
    }

    /// "Listen Again", the one row Start, the page behind it and the car
    /// read: the albums and server playlists a surface holds (`albums`),
    /// the stations, the catalogue titles heard before and the own lists
    /// whose home is music, merged by time, without what Continue already
    /// shows. A server playlist shuffled from its card is dated by that
    /// moment. Returns the moments too, for the widget's rows.
    /// The moments of the lists are read from `defaults` at each call, and
    /// `ownLists` are the device's; a test hands in its own.
    static func listenAgain(albums: [LibraryItem], continued: Set<String>, limit: Int,
                            defaults: UserDefaults = AppStorageKeys.store,
                            ownLists: [MaerPlaylists.Playlist]? = nil) -> (entries: [RecentlyPlayedRow.Entry], times: [String: Double]) {
        let heard = AppStorageKeys.musicServerActive ? albums : []
        let shelf = heard.map(\.id)
        let positions = ListeningStore.positions()
        let hidden = ContinueHiddenStore.markers()
        let plays = PlaylistPlaysStore.moments(defaults: defaults)
        let tracks = ContinueSources.positionless(positions: positions, serverKnows: [], hiddenMarkers: hidden)
        // Dated like the music tab's row: the server's progress, this
        // device's, the shelf's own listen (also another client's) and a
        // shuffle from the card.
        let albumTimes = RecentlyPlayedRow.shelfMoments(heard, server: LateMusicValues.shared.progress,
                                                        positions: positions, plays: plays)
        let ids = RecentlyPlayedRow.shelfAlbums(shelf, times: albumTimes, hidden: hidden)
        let lists = (ownLists ?? MaerPlaylists.shared.playlists).map { (id: $0.id, home: $0.home) }
        let heardLists = RecentlyPlayedRow.ownListTimes(lists, plays: plays, hidden: hidden)
        let stationTimes = RadioStore.recentTimes()
        let catalogTimes = RecentlyPlayedRow.catalogTimes(tracks)
        let entries = RecentlyPlayedRow.merged(
            albums: ids, albumTimes: albumTimes, continued: continued,
            stations: RadioStore.recents().map(\.id), stationTimes: stationTimes,
            catalog: tracks.map(\.id), catalogTimes: catalogTimes,
            ownLists: heardLists, limit: limit)
        let times = albumTimes.merging(stationTimes) { first, _ in first }
            .merging(catalogTimes) { first, _ in first }.merging(heardLists) { first, _ in first }
        return (entries, times)
    }

    /// The device lists that stand at `home`, the most recently changed
    /// first.
    static func playlists(at home: PlaylistHome) -> [MaerPlaylists.Playlist] {
        PlaylistPresentation.sortedByChanged(MaerPlaylists.shared.playlists.filter { $0.home == home }) {
            Date(timeIntervalSince1970: $0.updatedAt)
        }
    }

    /// The music tab's one playlist row: the server's lists and the device
    /// lists whose home is music, newest change first.
    static func musicPlaylists(server: [MusicPlaylist], router: ItemRouter = .live) -> [PlaylistCardSource] {
        let serverSources = server.map { PlaylistCardSource.server($0, sourceLabel: router.sourceLabel($0.itemId)) }
        let device = playlists(at: .music).map { PlaylistCardSource.device($0, router: router) }
        return musicPlaylists(of: serverSources, and: device)
    }

    /// The same row from its two halves.
    static func musicPlaylists(of server: [PlaylistCardSource], and device: [PlaylistCardSource]) -> [PlaylistCardSource] {
        PlaylistPresentation.sortedByChanged(server + device) {
            $0.changedAtMs.map { Date(timeIntervalSince1970: $0 / 1000) }
        }
    }

    /// The downloaded episodes the podcast downloads page shows, in the app
    /// and in the car: the episodes of the shows held, in the order of a
    /// downloads page.
    static func podcastDownloads(item: (String) -> LibraryItem?, isDownloaded: (String) -> Bool) -> [LibraryItem] {
        DownloadKind.podcasts.ordered(PodcastShowSources.ownedShows()
            .flatMap(\.episodes)
            .compactMap { item($0.guid) }
            .filter { isDownloaded($0.id) })
    }

    /// The downloaded songs the music downloads page shows, in the app and
    /// in the car: per download, the music source that owns it. With two
    /// music servers set up, one source answered `owns` with false for
    /// everything the other holds.
    static func musicDownloads(_ downloaded: some Sequence<String>,
                               source: (String) -> any MusicProvider) -> [LibraryItem] {
        DownloadKind.music.ordered(downloaded.compactMap { id -> LibraryItem? in
            let music = source(id)
            return music.owns(itemId: id) ? music.libraryItem(forId: id) : nil
        })
    }

    /// Plays an album or a server list from the song at `start` (its
    /// chapter offset).
    static func playAlbum(_ item: LibraryItem, fromTrackAt start: Double, on coordinator: PlayerCoordinator) async {
        await coordinator.open(item: item, thenSeekTo: start)
    }
}
