// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Combine
import OSLog

/// Process-wide playback/library session. Coordinator and LibraryViewModel used
/// to live as @StateObject in LibraryView. On a CarPlay COLD START (the app is
/// woken only for the car scene, no UI) they did not exist at all. Here they
/// belong to the process; UI and CarPlay scene share the same instances (one
/// player, one queue).
@MainActor
final class AppSession: ObservableObject {
    static let shared = AppSession()

    /// Source configuration as an OBSERVABLE state. Bumped whenever a
    /// source's availability may have changed (toggle, credential change,
    /// probe result). The tab bar derives `availableMediaTypes` from
    /// `isAvailable` on every render; without this signal nothing re-rendered
    /// after a settings change, so a toggled source only appeared/disappeared
    /// on the next incidental re-render (or app restart).
    @Published private(set) var sourcesVersion = 0

    func notifySourcesChanged() {
        // A provider's FIRST touch can happen inside a body render (the tab
        // bar reads `allProviders` while rendering) and its init calls
        // reloadConfig → here. Publishing during a view update is illegal.
        // Defer the bump out of the update cycle.
        Task { @MainActor in
            // Whoever is signed in at a server now finds their places again.
            HeldStands(defaults: AppStorageKeys.store).settleLastTitles()
            HeldStands(defaults: AppStorageKeys.store).settle()
            self.heldHistory.settle()
            self.sourcesVersion += 1
        }
    }

    /// TF bib-toggles: apply a tab-master / source toggle change. Rebuilds the
    /// Subsonic client for its new active state (nil when off, so its calls
    /// stop) and refreshes the tab bar. Every library toggle in Settings calls
    /// this. The ONE entry point so a flipped toggle takes effect everywhere.
    func reconfigureSources() {
        subsonicProvider.reloadConfig()   // rebuilds/nils client + notifies
        jellyfinProvider.reloadConfig()
        notifySourcesChanged()            // toggles that don't touch the music clients
        // The widget's rows may name titles the home page no longer shows;
        // they go (`ContinueBySource.standsAfterSwitch`: a station, an RSS
        // episode and a catalogue title stay with their source off), the
        // rest stays until the next home pass.
        Task {
            await ContinueRowsWriter.keepStanding(provider: { self.provider(for: $0) })
        }
        // The switch of the server's podcasts changes the shows on offer.
        if #available(iOS 27, *) { SpotlightIndex.showsChanged() }
    }

    /// Owns the APIClient (built from the keychain). Base URL and token are
    /// updated IN PLACE on login, so the objects below stay valid.
    let authViewModel: AuthViewModel

    /// What people who left their Audiobookshelf heard there.
    let heldHistory = HeldHistory(history: .shared, log: .shared, notices: AppSession.shared.playerCoordinator.notices) { ListeningRevision.shared.bump("held history") }

    /// The server provider (Audiobookshelf). Basis for login, library choice,
    /// settings. `apiClient` remains for the ABS-specific sign-in.
    var provider: any AudioProvider { authViewModel.apiClient }
    var apiClient: APIClient { authViewModel.apiClient }

    /// Local files as a second source (always present, no login).
    var localProvider: LocalProvider { LocalProvider.shared }

    /// Podcasts (RSS feeds) as a source of type `.podcasts`.
    var rssProvider: RSSProvider { RSSProvider.shared }

    /// Audiobookshelf podcasts (server-synced) as a second podcast source.
    var absPodcastProvider: ABSPodcastProvider { ABSPodcastProvider.shared }

    /// Subsonic/Navidrome music as a source of type `.music`.
    var subsonicProvider: SubsonicProvider { SubsonicProvider.shared }

    /// Jellyfin music as a second source of type `.music`.
    var jellyfinProvider: JellyfinProvider { JellyfinProvider.shared }

    /// A music sign-in that cannot be read yet (the device not unlocked
    /// since it started), Subsonic or Jellyfin: the map of the sources says
    /// so, as for the audiobooks.
    var musicAccessUnknown: Bool { subsonicProvider.accessUnknown || jellyfinProvider.accessUnknown }

    /// Every return of the scene reads the music sign-ins again while they
    /// are unknown.
    func rereadUnknownMusicAccess() {
        subsonicProvider.rereadIfUnknown()
        jellyfinProvider.rereadIfUnknown()
    }

    /// THE music access point for the UI: views and view models talk to this
    /// protocol, never to a concrete server type. With one active music
    /// source it is that source's provider; with BOTH it is `MusicUnion`,
    /// which asks both for every list and routes every id to its server.
    var musicProvider: any MusicProvider { musicProvider(serving: musicServing) }

    /// The music servers a play may wait for: both, also one that serves only
    /// audiobooks now. One without a sign-in or a waiting play asks nothing.
    var playCountingServers: [any MusicProvider] { [subsonicProvider, jellyfinProvider] }

    /// Which music servers serve music now. A Subsonic source can serve
    /// music, audiobooks or both; only the music half decides anything here.
    private var musicServing: MusicSourceRule.Serving {
        MusicSourceRule.serving(
            subsonicServesMusic: AppStorageKeys.subsonicActive(for: .music),
            jellyfinServesMusic: AppStorageKeys.jellyfinActive(for: .music))
    }

    /// The union of both music servers, one instance: its lists keep their
    /// paging state, and its signal relays both sources.
    private static let musicUnion = MusicUnion(sources: [SubsonicProvider.shared, JellyfinProvider.shared])

    /// The music servers that serve music now, Subsonic first.
    var activeMusicServers: [MusicSourceRule.Server] {
        MusicSourceRule.active(subsonicServesMusic: AppStorageKeys.subsonicActive(for: .music),
                               jellyfinServesMusic: AppStorageKeys.jellyfinActive(for: .music))
    }

    /// The source capsule of a music entry: its server's name while
    /// both music servers are active, nil with one. Every music surface
    /// asks here and hands the answer to the carrier it already has.
    func musicSourceLabel(forItemId itemId: String) -> String? {
        let source = musicProvider(for: itemId)
        guard let name = source.sourceNames[source.providerId] else { return nil }
        return MusicSourceName.capsule(forItemId: itemId, serving: musicServing, name: name)
    }

    /// The music servers the search can be narrowed to; empty
    /// unless two serve music.
    var searchableMusicServers: [MusicServerChoice] {
        MusicSourceRule.searchChoices(serving: musicServing, active: activeMusicServers,
                                      names: musicProvider.sourceNames)
    }

    /// The provider for a serving answer. With ONE source it is exactly
    /// that source's provider, the object of before the union.
    func musicProvider(serving: MusicSourceRule.Serving) -> any MusicProvider {
        switch serving {
        case .one(let server): provider(of: server)
        case .both: Self.musicUnion
        }
    }

    /// The device's music server, by the one rule `MusicSourceRule`.
    private var deviceMusicServer: MusicSourceRule.Server {
        MusicSourceRule.device(subsonicServesMusic: AppStorageKeys.subsonicActive(for: .music),
                               jellyfinServesMusic: AppStorageKeys.jellyfinActive(for: .music))
    }

    private func provider(of server: MusicSourceRule.Server) -> any MusicProvider {
        switch server {
        case .subsonic: SubsonicProvider.shared
        case .jellyfin: JellyfinProvider.shared
        }
    }

    /// The music provider OF AN ITEM, not the configured one.
    ///
    /// `musicProvider` above answers „which music source does this device
    /// use", and with both servers active Subsonic wins for now. That is the
    /// right answer for a library listing and the wrong one for a title that
    /// carries its source in its id: the album page is reached from the full
    /// player as well, so a playing `jf:` album can open while the configured
    /// answer is Subsonic, and every question about that id then goes to a
    /// server that never heard of it.
    ///
    /// Same shape as `provider(for:)`, one level narrower.
    func musicProvider(for itemId: String) -> any MusicProvider {
        // No music namespace (a playlist id built here, a seeded item): the
        // configured source is the only sensible answer; the rule says so.
        provider(of: MusicSourceRule.item(itemId, device: deviceMusicServer))
    }

    /// Internet radio (Radio Browser catalog + manual streams), type `.radio`.
    var radioProvider: RadioProvider { RadioProvider.shared }

    /// All active sources.
    var allProviders: [any AudioProvider] {
        [provider, localProvider, rssProvider, absPodcastProvider, subsonicProvider,
         jellyfinProvider, radioProvider, FreeCatalogProvider.shared]
    }

    /// Routes an item to its source by id prefix. This is the ONLY place allowed
    /// to know id namespaces (the router).
    /// Which server owns a queued position, and under which name.
    ///
    /// Beside the router, because it IS the router asked for one purpose:
    /// the offline queue holds one entry per title and used to hand all of
    /// them to whatever client the caller had, which was always the main
    /// one. A `jf:` position was then offered to the library server.
    ///
    /// Nil where nobody owns the namespace. The router answers such an id
    /// with a provider that REFUSES, and sending the write there would be
    /// the same mistake one step later.
    func progressTarget(for itemId: String) -> ProgressTarget? {
        let owner = provider(for: itemId)
        guard !(owner is UnknownSourceProvider) else { return nil }
        return ProgressTarget(key: owner.providerId, client: owner)
    }

    func provider(for itemId: String) -> any AudioProvider {
        // A chapter entry is its book's.
        if let entry = ItemNamespace.chapterEntry(itemId) { return provider(for: entry.bookId) }
        // The one rule of the namespaces; the catalogue asks its SOURCE for
        // its namespaces, a literal list went stale when Gutenberg arrived.
        switch ItemNamespace.source(of: itemId) {
        case .local: return localProvider
        case .absPodcast: return absPodcastProvider
        case .rss: return rssProvider
        case .subsonic: return subsonicProvider
        case .jellyfin: return jellyfinProvider
        case .radio: return radioProvider
        case .catalog: return FreeCatalogProvider.shared
        case nil: break
        }
        // The ROUTER now follows the rule too, not just the two
        // callers that asked. An id whose namespace belongs to nobody gets a
        // provider that refuses (and says so). So all eleven callers, and any
        // future one, are covered without making the return type optional.
        guard ItemNamespace.mayReachLibraryServer(itemId) else {
            return UnknownSourceProvider.shared
        }
        return provider
    }

    /// Cover URL of any item via ITS source. Views must never assume a fixed
    /// provider (else wrong/no cover for local files and podcast episodes).
    func coverURL(forItemId itemId: String) -> URL? {
        // A routine's rule or a show in a folder shows its show's picture;
        // it has no source to ask.
        if ItemNamespace.standsForShow(itemId) { return RoutinePlayback.coverURL(forRule: itemId) }
        if let entry = ItemNamespace.chapterEntry(itemId) { return coverURL(forItemId: entry.bookId) }
        // An id from an unknown namespace must NEVER turn
        // into a request to the library server. This is the path that produced
        // the 404 storm (FeedArtwork → here → ABS, token in the query string),
        // so the guard sits here, not only in the prefix list above.
        guard ItemNamespace.isKnown(itemId) else {
            Logger.library.warning(
                "ROUTER: unknown namespace \(ItemNamespace.of(itemId) ?? "-", privacy: .public) — no cover request")
            return nil
        }
        return provider(for: itemId).coverURL(forItemId: itemId)
    }

    /// The cover of a large view via the item's source, behind the same
    /// namespace guard as `coverURL`.
    func largeCoverURL(forItemId itemId: String) -> URL? {
        if ItemNamespace.standsForShow(itemId) { return RoutinePlayback.coverURL(forRule: itemId) }
        // A chapter entry shows its book's cover.
        let id = ItemNamespace.bookOrSelf(itemId)
        guard ItemNamespace.isKnown(id) else { return nil }
        return provider(for: id).largeCoverURL(forItemId: id)
    }

    /// The access for a picture its signed-in server refused without it, for
    /// the header of the second request (`Artwork.bytes`); nil for every other
    /// address. Subsonic gives none: its protocol signs in by the query.
    func pictureAuthorization(for url: URL) -> String? {
        apiClient.imageAuthorization(for: url) ?? jellyfinProvider.imageAuthorization(for: url)
    }

    /// Asks the sources of these ids for the cover addresses they have not
    /// named yet. Only the music server's songs need it (`learnSongCovers`);
    /// every other source derives a cover from the id. True when something
    /// was learned, so a surface draws its covers again.
    func learnCovers(forItemIds itemIds: [String]) async -> Bool {
        let songs = itemIds.filter { ItemNamespace.source(of: $0) == .subsonic }
        guard !songs.isEmpty else { return false }
        return await subsonicProvider.learnSongCovers(itemIds: songs)
    }

    /// Finds the `LibraryItem` for an id across ALL sources. For the global
    /// Up-Next queue (render + cross-media auto-continue), resume/restore, the
    /// widget and CarPlay. Type-complete: podcast episodes from their
    /// provider, music from the Subsonic item cache, audiobooks/local titles
    /// from the loaded library list. Best-effort. An id never seen yet is nil,
    /// which every caller already tolerates.
    func libraryItem(forId itemId: String) -> LibraryItem? {
        // A chapter entry shows as its chapter under its book's title.
        if ItemNamespace.chapterEntry(itemId) != nil {
            return bookChapters.entryItem(itemId)
        }
        switch ItemNamespace.source(of: itemId) {
        case .rss: return rssProvider.libraryItem(forEpisodeId: itemId)   // O(1) via the guid index
        case .absPodcast: return absPodcastProvider.libraryItem(forEpisodeId: itemId)
        case .subsonic: return subsonicProvider.libraryItem(forId: itemId)
        case .jellyfin: return jellyfinProvider.libraryItem(forId: itemId)
        case .radio: return radioProvider.libraryItem(forId: itemId)
        case .catalog: return FreeCatalogProvider.shared.libraryItem(forId: itemId)
        // A local title stands in the library list, below.
        case .local, nil: break
        }
        // An unknown namespace is nobody's, and a routine's rule or a show
        // in a folder is no title. Do not look either up in the library.
        guard ItemNamespace.isKnown(itemId), !ItemNamespace.standsForShow(itemId) else { return nil }
        // Audiobooks / local titles from the loaded library list.
        return libraryViewModel.libraryItem(forId: itemId)
    }

    /// The item to hand the PLAYER for an id. Where "not in memory" must not
    /// mean "does not exist".
    ///
    /// A catalogue id is self-describing: `fetchItemDetail` can resolve it at
    /// any time, the session cache is only a shortcut. Three surfaces treated
    /// the cache miss as nonexistence. The playlist row went dead, the queue
    /// went visually empty, the advancer ended silently. For entries the app
    /// could have fetched a second later. A music server song with its server
    /// set up here is self-describing the same way (the Jellyfin song queued
    /// before this run listed it). For every other namespace the cache answer
    /// stays authoritative (a server title without its server really is
    /// unavailable here).
    func playableItem(forId itemId: String) -> LibraryItem? {
        resolve(forId: itemId, carried: nil).item
    }

    // MARK: - The sync seam (SyncCarried), wired to what this device knows

    /// What an item carries when it travels: taken from what this device
    /// knows about it right now. Nil when it cannot name it.
    func carried(forId itemId: String) -> CarriedItem? {
        if ItemNamespace.standsForShow(itemId) { return RoutinePlayback.carried(forRule: itemId) }
        return SyncCarried.snapshot(forId: itemId, known: libraryItem(forId: itemId),
                                    coverURL: coverURL(forItemId: itemId), premium: feedPaidState(of: itemId))
    }

    /// The paid state of a podcast episode's feed, for the picture its
    /// snapshot may carry. Nil when it cannot be read now or the episode's
    /// show is not followed here (a browsed episode): its picture stays home.
    func feedPaidState(of itemId: String) -> Bool? {
        guard ItemNamespace.isRSS(itemId), let show = rssProvider.show(forEpisodeId: itemId) else { return nil }
        return PodcastSubscriptions.premiumAnswer(show.feedURL)
    }

    /// What this device makes of an id plus its carried snapshot: a
    /// playable item, or the reason it is not playable here. THE answer
    /// every surface that shows travelled entries asks (playlists, queue,
    /// standby); no surface decides on its own what resolves.
    func resolve(forId itemId: String, carried: CarriedItem?) -> ItemResolution {
        SyncCarried.resolve(itemId: itemId, carried: carried,
                            known: libraryItem(forId: itemId),
                            sourceConfigured: provider(for: itemId).isAvailable)
    }

    /// THE asynchronous resolver: the seam's answer, and when it has none, a
    /// detail fetch from the id's provider (a server song the session cache
    /// does not carry, a catalogue id fetched for its metadata). The three
    /// resolvers of old (session, library route, standby) are this one.
    func resolveItem(forId itemId: String) async -> LibraryItem? {
        // A chapter entry asks its book's source with the book's id, never
        // with its own.
        if let entry = ItemNamespace.chapterEntry(itemId) {
            guard let book = await resolveItem(forId: entry.bookId) else { return nil }
            await bookChapters.learn(entry.bookId)
            return ChapterEntryRules.carrier(entryId: itemId, book: book,
                                             chapters: bookChapters.chapters(of: entry.bookId) ?? [],
                                             bookPosition: bookChapters.position(of: entry.bookId))
        }
        if let item = resolve(forId: itemId, carried: nil).item, item.media != nil { return item }
        do {
            let detail = try await provider(for: itemId).fetchItemDetail(itemId: itemId)
            return LibraryItem(id: detail.id, media: detail.media, addedAt: nil)
        } catch {
            // A failed fetch falls back like before; the line keeps why, so an
            // open that resolves nothing can be read from the log.
            if !error.isCancellation {
                Logger.player.notice("RESOLVE detail failed item=\(itemId, privacy: .private(mask: .hash)) reason=\(FailureReason.of(error), privacy: .public)")
            }
        }
        // A catalogue stub without a fetchable detail still plays from its id.
        return resolve(forId: itemId, carried: nil).item
    }

    private(set) lazy var libraryViewModel = LibraryViewModel(provider: provider, upNext: PlayQueue.shared, heldUnfinished: HeldUnfinished(database: .shared, kind: .books))
    private(set) lazy var playerCoordinator: PlayerCoordinator = {
        let player = PlayerCoordinator(provider: provider)
        // The automatic downloads delete no file under the player.
        PodcastAutoDownload.Place.app.inPlayer = { [weak player] in
            Set([player?.activeItem?.id, player?.viewModel?.item?.id].compactMap { $0 })
        }
        return player
    }()

    /// The chapters and the stand of a book for its chapter entries.
    private(set) lazy var bookChapters = BookChapterSource(
        playing: { [unowned self] in
            guard let model = playerCoordinator.viewModel, let id = model.item?.id else { return nil }
            return (id, model.chapters, model.currentTime)
        },
        listed: { [unowned self] in libraryItem(forId: $0) },
        listedPosition: { [unowned self] in libraryViewModel.playedStand(of: $0) },
        storedPosition: { ListeningStore.position($0) },
        fetch: { [unowned self] in try await chapterDetail($0) },
        changed: {
            PlayQueue.shared.objectWillChange.send()
            ListeningRevision.shared.bump("chapters of a book learned")
        })

    /// The detail a book's chapters are read from, for the chain and the
    /// rows of its entries: a downloaded book's saved detail first, as the
    /// open reads it (`BookChapterSource.detail`).
    func chapterDetail(_ bookId: String) async throws -> LibraryItemDetail {
        let downloads = DownloadManager.shared
        await downloads.ensureScanned()
        return try await BookChapterSource.detail(
            isDownloaded: downloads.isDownloaded(itemId: bookId),
            cached: { downloads.loadCachedDetail(forItemId: bookId) },
            fetch: { try await provider(for: bookId).fetchItemDetail(itemId: bookId) })
    }

    private init() { authViewModel = AuthViewModel(heldHistory: heldHistory) }
}
