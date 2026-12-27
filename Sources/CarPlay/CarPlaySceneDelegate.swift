// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import CarPlay
import Combine
import OSLog
import UIKit

/// CarPlay scene: the app's small sibling for every medium. Tabs for the
/// sources that are set up (`CarPlayLayout.tabs`): Start, Audiobooks,
/// Podcasts, Music and Radio while the system allows a fifth tab. Every
/// list asks the app's own rules (`SharedRows`, `PlayQueue`, `PlaylistHome`,
/// `RoutinePlayback`), never a copy, and follows every change while the car
/// is connected. A tap passes at most a list and its content before the
/// player; the player's content and buttons come from
/// MPNowPlayingInfoCenter/RemoteCommands, and books and episodes add Up Next
/// and the speed.
///
/// Works on a COLD START in the car (phone in the pocket): the library loads
/// here itself (falls back to the disk cache offline).
///
/// Explicitly @MainActor: CPInterfaceController is main-thread-only. The
/// `Task { @MainActor in }` hops inside the CPListItem handlers stay: the
/// handler property is a nonisolated block, so the hop is the type-safe way
/// back onto the actor.
@MainActor
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate, CPNowPlayingTemplateObserver {
    private var interfaceController: (any CarStack)?
    private(set) var tabBar: CPTabBarTemplate?
    private var roots: [CarPlayLayout.Tab: CPListTemplate] = [:]
    private var shownTabs: [CarPlayLayout.Tab] = []
    private var radioOnStart = false
    /// The server's recently played albums and playlists, kept across
    /// rebuilds while the sources and the playing title stay
    /// (`CarPlayRebuild.refetches`), and what they were asked under.
    private var recentAnswer: FetchAnswer<[LibraryItem]>?
    private var playlistsAnswer: FetchAnswer<[MusicPlaylist]>?
    private var answersKey: CarPlayRebuild.FetchKey?
    private var signals: Set<AnyCancellable> = []
    private var pendingRebuild: Task<Void, Never>?
    /// The first build after a connect, held so a disconnect ends it: a
    /// build that went on after the disconnect set the tab bar on a scene
    /// that was gone, and a reconnect on the same object found it set and
    /// set no root (an empty screen), its signals twice.
    private(set) var connectTask: Task<Void, Never>?
    /// An Up Next list is being put together; a second tap waits for it.
    private var upNextPushing = false
    /// The Up Next list on top, if it is: a tap then pushes none over it.
    private weak var upNextList: CPListTemplate?
    /// The speed of the player that plays now; a new player replaces it.
    private var rateSignal: AnyCancellable?
    private var ratePlayer: ObjectIdentifier?
    // The stores the car reads, held once.
    private let session = Reads.app
    private let queue = PlayQueue.shared
    private var playlistStore: MaerPlaylists { reads.lists() }
    private var context: PlaybackContext { reads.player().context }
    private let downloads = DownloadManager.shared
    private let subscriptions = PodcastSubscriptions.shared
    private let nowPlaying = CPNowPlayingTemplate.shared
    /// What the scene asks of the app; a witness hands in its own before
    /// the car connects.
    var reads = Reads()

    /// The app's side of the scene: what a build waits for and shows, the
    /// titles, the player, and the way to a picture.
    struct Reads {
        var prepare: @MainActor (CarPlaySceneDelegate) async -> Void = { await $0.prepare() }
        var layout: @MainActor (CarPlaySceneDelegate, Bool) -> (tabs: [CarPlayLayout.Tab], radioOnStart: Bool) = { $0.tabLayout(read: $1) }
        var sections: @MainActor (CarPlaySceneDelegate, CarPlayLayout.Tab) async -> [CPListSection] = { await $0.sections(for: $1) }
        /// What follows the first build: the app's signals and the player's extras.
        var follow: @MainActor (CarPlaySceneDelegate) -> Void = {
            $0.observe()
            $0.updatePlayerExtras()
        }
        /// How long a burst of changes settles before the lists are rebuilt.
        var settling: RunLoop.SchedulerTimeType.Stride = .seconds(1.5)
        var player: @MainActor () -> PlayerCoordinator = { Reads.app.playerCoordinator }
        var library: @MainActor () -> LibraryViewModel = { Reads.app.libraryViewModel }
        /// The music source the pages of albums and artists ask.
        var music: @MainActor () -> any MusicProvider = { Reads.app.musicProvider }
        var musicOn: @MainActor () -> Bool = { AppStorageKeys.musicServerActive }
        /// An artist's albums, asked of the source the artist came from.
        var artistAlbums: @MainActor (MusicArtist) async throws -> [LibraryItem] = {
            try await Reads.app.musicProvider(for: $0.itemId).artistAlbums(artistId: $0.id)
        }
        var stations: @MainActor () -> (favorites: [RadioStation], recents: [RadioStation]) = {
            (RadioStore.favorites(), RadioStore.recents())
        }
        /// The shows of both podcast sources, each once.
        var shows: @MainActor () -> [PodcastShow] = { PodcastShowSources.active() }
        /// A station's picture and its own icon, both through the app's gate.
        var stationPicture: @MainActor (URL?, String) async -> UIImage? = {
            await RadioArtwork.gatedImage(for: $0, stationID: $1)
        }
        var stationIcon: @MainActor (URL?, String) async -> UIImage? = {
            await RadioArtwork.faviconImage(for: $0, stationID: $1)
        }
        var lists: @MainActor () -> MaerPlaylists = { MaerPlaylists.shared }
        /// The one start of every list.
        var startList: @MainActor (MaerPlaylists.Playlist, MaerPlaylists, PlayerCoordinator) async -> Void = {
            await RoutinePlayback.startOrSay($0, in: $1, on: $2)
        }
        var playAlbum: @MainActor (LibraryItem, Double, PlayerCoordinator) async -> Void = {
            await SharedRows.playAlbum($0, fromTrackAt: $1, on: $2)
        }
        /// Reads what the locked device kept back.
        var rereadAccess: @MainActor () -> Void = { AppHousekeeping.rereadAfterUnlock() }
        var detail: @MainActor (String) async throws -> LibraryItemDetail = { id in
            try await ItemRouter.live.provider(id).fetchItemDetail(itemId: id)
        }
        var picture: @MainActor (URL) async -> UIImage? = { await Artwork.thumbnail(for: $0) }
        var coverAddress: @MainActor (String) -> URL? = { Reads.app.coverURL(forItemId: $0) }
        /// What a list of the car can show, as the system names it: its
        /// rows, its sections, and the size of a row's picture.
        var items: @MainActor () -> Int = { Int(CPListTemplate.maximumItemCount) }
        var sectionCount: @MainActor () -> Int = { Int(CPListTemplate.maximumSectionCount) }
        var pictureSize: @MainActor () -> CGSize = { CPListItem.maximumImageSize }

        fileprivate static let app = AppSession.shared
    }

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController
    ) {
        connect(interfaceController)
    }

    func connect(_ interfaceController: any CarStack) {
        self.interfaceController = interfaceController
        nowPlaying.add(self)
        nowPlaying.upNextTitle = String(localized: "Up Next")
        showLoadingTabs()
        connectTask?.cancel()
        connectTask = Task {
            await self.reads.prepare(self)
            guard Self.isSame(self.interfaceController, interfaceController) else {
                Logger.player.notice("CARPLAY first build dropped: the scene disconnected while it prepared")
                return
            }
            await self.rebuild()
            guard Self.isSame(self.interfaceController, interfaceController) else { return }
            self.reads.follow(self)
        }
    }

    /// Whether two references name the same object, none being no match:
    /// the build of a connect still serves the scene's controller, the
    /// list on top is the Up Next list.
    nonisolated static func isSame(_ one: AnyObject?, _ other: AnyObject?) -> Bool {
        guard let one, let other else { return false }
        return one === other
    }

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didDisconnectInterfaceController interfaceController: CPInterfaceController
    ) {
        disconnect()
    }

    func disconnect() {
        signals.removeAll()
        rateSignal = nil
        ratePlayer = nil
        answersKey = nil
        connectTask?.cancel()
        connectTask = nil
        pendingRebuild?.cancel()
        nowPlaying.remove(self)
        self.interfaceController = nil
        tabBar = nil
        roots = [:]
        shownTabs = []
    }

    /// Podcast subscriptions load asynchronously at app start. On a CarPlay
    /// cold start (car scene only, no UI) wait for them, or the podcast tab
    /// would silently be missing. Same for the download scan. The library
    /// and the last session come by the app's own start path, paused, so
    /// the player has a title to show.
    private func prepare() async {
        await subscriptions.ensureLoaded()
        await downloads.ensureScanned()
        await session.playerCoordinator.restoreAtColdStart(library: session.libraryViewModel)
    }

    // MARK: - Following the app

    /// Every store a list reads: a change rebuilds the lists once, a moment
    /// later, so a burst of changes costs one rebuild.
    private func observe() {
        followUnlock()
        let changes: [AnyPublisher<Void, Never>] = [
            ListeningRevision.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            // The running chapter entry decides the shown queue as much as
            // the entries do.
            queue.shownChanges,
            playlistStore.$playlists.map { _ in () }.eraseToAnyPublisher(),
            subscriptions.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            session.libraryViewModel.$continueListening.map { _ in () }.eraseToAnyPublisher(),
            session.$sourcesVersion.map { _ in () }.eraseToAnyPublisher(),
            // The downloads pages of Podcasts and Music come and go with them.
            downloads.stock.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            // Favourites and the stations last heard: the radio tab and Start.
            NotificationCenter.default.publisher(for: .radioStationsChanged).map { _ in () }.eraseToAnyPublisher(),
            // The first unlock after a restart: the library and the sign-in
            // read now what they could not before.
            NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)
                .map { _ in () }.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(changes)
            .debounce(for: reads.settling, scheduler: RunLoop.main)
            .sink { [weak self] in self?.scheduleRebuild() }
            .store(in: &signals)
        // The player's extras follow the title, the orders, the rest of what was started, the player that
        // carries the title and that player's speed. The player arrives
        // after its title, so it is a signal of its own.
        reads.player().$activeItem
            .combineLatest(queue.shownChanges, context.$ids, reads.player().$viewModel)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _, _, model in
                guard let self else { return }
                // One subscription per player; its current speed is already
                // in the update below, so the subscription skips it.
                let player = model.map(ObjectIdentifier.init)
                if CarPlayRebuild.resubscribes(current: self.ratePlayer, new: player) {
                    self.ratePlayer = player
                    self.rateSignal = model?.$playbackRate
                        .dropFirst()
                        .removeDuplicates()
                        .receive(on: RunLoop.main)
                        .sink { [weak self] _ in self?.updatePlayerExtras() }
                }
                self.updatePlayerExtras()
            }
            .store(in: &signals)
    }

    /// The first unlock after a restart, heard from `center`: the sign-ins
    /// and the library are read again. The app does it when it comes back;
    /// a process started by the car has no such return.
    func followUnlock(in center: NotificationCenter = .default) {
        center.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reads.rereadAccess() }
            .store(in: &signals)
    }

    /// A newer rebuild replaces one still running; the old one stops
    /// before it writes another tab.
    private func scheduleRebuild() {
        pendingRebuild?.cancel()
        pendingRebuild = Task { [weak self] in await self?.rebuild() }
    }

    /// The tabs for the sources set up now, each filled anew. A tab that
    /// stays keeps its template, so the car does not jump back to the top.
    func rebuild() async {
        guard interfaceController != nil else { return }
        // The server's answers stand while the sources and the playing
        // title stay: play and pause rebuild from what the device holds.
        let key = CarPlayRebuild.FetchKey(sources: session.sourcesVersion,
                                          playing: reads.player().activeItem?.id)
        let lastFailed = recentAnswer?.failed == true || playlistsAnswer?.failed == true
        if CarPlayRebuild.refetches(last: answersKey, now: key, lastFailed: lastFailed) {
            recentAnswer = nil
            playlistsAnswer = nil
            answersKey = key
        }
        coversAsked = 0
        // One line per rebuild that ran to its end: what it cost, for a count on a device.
        defer {
            if !Task.isCancelled {
                Logger.player.notice("CARPLAY rebuild covers=\(self.coversAsked, privacy: .public)")
            }
        }
        let layout = reads.layout(self, true)
        radioOnStart = layout.radioOnStart
        for tab in layout.tabs {
            let template = roots[tab] ?? rootTemplate(tab)
            roots[tab] = template
            let filled = await reads.sections(self, tab)
            guard !Task.isCancelled else { return }
            template.updateSections(filled)
            // Shown only while the tab holds nothing.
            template.emptyViewTitleVariants = CarPlayLayout.emptyTitle(.tab(tab)).map { [$0] } ?? []
        }
        // A disconnect while the sections were read leaves nothing to set.
        guard interfaceController != nil, !Task.isCancelled else { return }
        let templates = layout.tabs.compactMap { roots[$0] }
        // The bar stands since the connect (`showLoadingTabs`); a build
        // only changes its tabs.
        if let tabBar, shownTabs != layout.tabs {
            tabBar.updateTemplates(templates)
        }
        shownTabs = layout.tabs
    }

    /// The tabs for the sources set up now. Before the stores are read
    /// (`read` false, at connect) an area counts by its settings: on, and a
    /// source for it set up; afterwards by what it holds.
    private func tabLayout(read: Bool) -> (tabs: [CarPlayLayout.Tab], radioOnStart: Bool) {
        let musicSource = session.musicProvider
        let maximum = CPTabBarTemplate.maximumTabCount
        let signedIn = session.authViewModel.isLoggedIn
        // Before the first unlock the library and the sign-in could not be
        // read: neither empty nor signed out.
        let accessUnknown = session.authViewModel.accessUnknown
        let layout = CarPlayLayout.tabs(
            audiobooks: CarPlayLayout.showsTab(enabled: MediaType.audiobooks.userMasterEnabled,
                                               holds: !session.libraryViewModel.entries.isEmpty,
                                               read: CarPlayLayout.storesRead(read: read, accessUnknown: accessUnknown),
                                               setUp: CarPlayLayout.audiobooksSetUp(signedIn: signedIn, accessUnknown: accessUnknown)),
            podcasts: CarPlayLayout.showsTab(enabled: MediaType.podcasts.userMasterEnabled,
                                             holds: !PodcastShowSources.active().isEmpty, read: read,
                                             setUp: (signedIn && AppStorageKeys.absPodcastsActive) || !subscriptions.isLoaded),
            music: MediaType.music.userMasterEnabled && musicSource.isAvailable && musicSource.mediaTypes.contains(.music),
            radio: MediaType.radio.userMasterEnabled
                && !(RadioStore.favorites().isEmpty && RadioStore.recents().isEmpty),
            maximumTabCount: maximum)
        Logger.player.notice("CARPLAY tabs read=\(read, privacy: .public) max=\(maximum, privacy: .public) shown=\(layout.tabs.map(\.rawValue).joined(separator: ","), privacy: .public) radioOnStart=\(layout.radioOnStart, privacy: .public) cut=\(layout.cut.map(\.rawValue).joined(separator: ","), privacy: .public)")
        return (layout.tabs, layout.radioOnStart)
    }

    /// The tab bar the moment the car connects, before anything is read:
    /// the tabs the settings name, each saying it loads. The first build
    /// fills them and drops a tab whose area holds nothing.
    private func showLoadingTabs() {
        let layout = reads.layout(self, false)
        radioOnStart = layout.radioOnStart
        for tab in layout.tabs {
            let template = rootTemplate(tab)
            template.emptyViewTitleVariants = [String(localized: "Loading…")]
            roots[tab] = template
        }
        let bar = CPTabBarTemplate(templates: layout.tabs.compactMap { roots[$0] })
        tabBar = bar
        shownTabs = layout.tabs
        interfaceController?.change(.root(bar), animated: false, completion: Self.settled("root"))
    }

    private func rootTemplate(_ tab: CarPlayLayout.Tab) -> CPListTemplate {
        let (title, symbol): (String, String) = switch tab {
        case .start: (String(localized: "Home"), "house")
        case .audiobooks: (String(localized: "Audiobooks"), "books.vertical")
        case .podcasts: (String(localized: "Podcasts"), "mic")
        case .music: (String(localized: "Music"), "music.note")
        case .radio: (String(localized: "Radio"), "dot.radiowaves.left.and.right")
        }
        let template = CPListTemplate(title: title, sections: [])
        template.tabImage = UIImage(systemName: symbol)
        return template
    }

    private func sections(for tab: CarPlayLayout.Tab) async -> [CPListSection] {
        switch tab {
        case .start: return await startSections()
        case .audiobooks: return await audiobookSections()
        case .podcasts: return await podcastSections()
        case .music: return await musicSections()
        case .radio: return await radioSections()
        }
    }

    // MARK: - Start

    /// Start's rows in Start's order, each a row of covers under its name:
    /// Continue across books and episodes, the routines and mixed lists of
    /// Start, Up Next, Listen Again, the latest episodes; and the radio
    /// favourites while Radio has no tab. A cover does what its tile does
    /// in the app, the row's name opens the whole list.
    private func startSections() async -> [CPListSection] {
        let session = self.session
        let reads = self.reads
        var rows: [CPListImageRowItem] = []
        let continuedIds = await SharedRows.continueIds(limit: 10)
        let continued = await tiles(continuedIds.compactMap { session.playableItem(forId: $0) })
        if !continued.isEmpty {
            rows.append(coverRow(String(localized: "Continue Listening"), continued) { [weak self] in
                let all = await SharedRows.continueIds(limit: reads.items())
                    .compactMap { session.playableItem(forId: $0) }
                await self?.pushList(String(localized: "Continue Listening"), all, empty: .continueListening)
            })
        }
        let lists = SharedRows.playlists(at: .start)
        var listRows: [CPListItem] = []
        if !lists.isEmpty {
            if CarPlayLayout.coversCarryNames {
                rows.append(await listCovers(lists))
            } else {
                listRows = lists.prefix(CarPlayLayout.sectionLimit).map(playlistRow)
            }
        }
        let next = await tiles(upNextItems())
        if !next.isEmpty {
            rows.append(coverRow(String(localized: "Up Next"), next) { [weak self] in await self?.pushUpNext() })
        }
        let again = await listenAgainTiles(continued: Set(continuedIds))
        if !again.isEmpty { rows.append(coverRow(String(localized: "Listen Again"), again)) }
        let latest = await tiles(SharedRows.newEpisodeIds(limit: Int(CPMaximumNumberOfGridImages))
            .compactMap { session.playableItem(forId: $0) })
        if !latest.isEmpty {
            rows.append(coverRow(String(localized: "Latest Episodes"), latest) { [weak self] in
                let all = SharedRows.newEpisodeIds(limit: reads.items())
                    .compactMap { session.playableItem(forId: $0) }
                await self?.pushList(String(localized: "Latest Episodes"), all, empty: .latestEpisodes)
            })
        }
        var sections: [CPListSection] = rows.isEmpty ? [] : [CPListSection(items: rows)]
        if !listRows.isEmpty {
            let title = lists.allSatisfy(\.isRoutine) ? String(localized: "Routines") : String(localized: "Playlists")
            sections.append(CPListSection(items: listRows, header: title, sectionIndexTitle: nil))
        }
        if radioOnStart {
            let favorites = RadioStore.favorites()
            if !favorites.isEmpty {
                sections.append(await stationSection(String(localized: "Favorites"),
                                                     Array(favorites.prefix(CarPlayLayout.sectionLimit))))
            }
        }
        return sections
    }

    /// One cover of a cover row: its picture, its name and what a tap does.
    private struct Tile: Sendable {
        let image: UIImage
        let title: String
        let subtitle: String?
        let tap: @MainActor @Sendable () async -> Void
    }

    /// A row of covers under its name. A cover does its tap, the name opens
    /// the whole list where the row has one. Each cover carries its name
    /// where the system draws one.
    private func coverRow(_ name: String, _ tiles: [Tile],
                          all: (@MainActor @Sendable () async -> Void)? = nil) -> CPListImageRowItem {
        let shown = Array(tiles.prefix(Int(CPMaximumNumberOfGridImages)))
        let row: CPListImageRowItem
        if #available(iOS 26.0, *) {
            let elements = shown.map { CPListImageRowItemRowElement(image: $0.image, title: $0.title, subtitle: $0.subtitle) }
            row = CPListImageRowItem(text: name, elements: elements, allowsMultipleLines: false)
        } else {
            row = CPListImageRowItem(text: name, images: shown.map(\.image))
        }
        row.listImageRowHandler = { _, index, completion in
            Task { @MainActor in
                if shown.indices.contains(index) { await shown[index].tap() }
                completion()
            }
        }
        if let all {
            row.handler = { _, completion in
                Task { @MainActor in
                    await all()
                    completion()
                }
            }
        }
        return row
    }

    /// The covers of playable titles; a tap plays the title.
    private func tiles(_ items: [LibraryItem]) async -> [Tile] {
        let shown = Array(items.prefix(Int(CPMaximumNumberOfGridImages)))
        // The covers side by side, in the order of the titles.
        let images = await InOrderLoads.all(shown.map(\.id)) { [weak self] id in await self?.cover(forItemId: id) }
        var tiles: [Tile] = []
        for (item, image) in zip(shown, images) {
            tiles.append(Tile(image: image ?? Self.noCover, title: item.title,
                              subtitle: item.media?.metadata?.authorName) { [weak self] in
                await self?.openTitle(item)
            })
        }
        return tiles
    }

    /// The picture of a title without a cover: a square of a cover's size
    /// with a symbol in it, so the title keeps its place among covers.
    private static let noCover = square(symbol: "headphones")

    private static let coverSide: CGFloat = 200

    /// A row's picture in the size the car asks for
    /// (`Reads.pictureSize`), its sides in proportion; a picture that fits
    /// already goes as it is.
    private func rowImage(_ image: UIImage?) -> UIImage? {
        guard let image else { return nil }
        let size = CarPlayRebuild.fitted(image.size, within: reads.pictureSize())
        guard size != image.size else { return image }
        return UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }

    /// A square of a cover's size with a symbol in it.
    private static func square(symbol name: String) -> UIImage {
        let side = coverSide
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            UIColor.systemGray4.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            let symbol = UIImage(systemName: name,
                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: side * 0.4, weight: .regular))?
                .withTintColor(.systemGray, renderingMode: .alwaysOriginal)
            guard let symbol else { return }
            symbol.draw(at: CGPoint(x: (side - symbol.size.width) / 2, y: (side - symbol.size.height) / 2))
        }
    }

    /// A list's picture from the covers of its titles, each once, as its
    /// card in the app shows them.
    private func mosaic(_ addresses: [URL]) async -> UIImage? {
        var seen: Set<URL> = []
        let asked = Array(addresses.filter { seen.insert($0).inserted }.prefix(PlaylistPresentation.mosaicSlots))
        // The covers side by side; the ones that load keep their order.
        let loaded = await InOrderLoads.all(asked) { [weak self] address in await self?.thumbnail(address) }
        return Self.mosaicPicture(of: loaded.compactMap { $0 })
    }

    /// The covers in the fields of the one mosaic rule; a wide field shows
    /// the upper half of its cover.
    static func mosaicPicture(of covers: [UIImage]) -> UIImage? {
        guard covers.count > 1 else { return covers.first }
        let side = coverSide
        let rows = PlaylistPresentation.mosaicRows(covers.count)
        let height = side / CGFloat(rows.count)
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            for (y, row) in rows.enumerated() {
                let width = side / CGFloat(row.count)
                for (x, index) in row.enumerated() {
                    let field = CGRect(x: CGFloat(x) * width, y: CGFloat(y) * height, width: width, height: height)
                    context.cgContext.saveGState()
                    context.clip(to: field)
                    covers[index].draw(in: CGRect(origin: field.origin, size: CGSize(width: width, height: width)))
                    context.cgContext.restoreGState()
                }
            }
        }
    }

    /// A station's picture as the app shows it: its logo by the one
    /// resolver, else the app's placeholder for that station.
    func stationImage(_ station: RadioStation) async -> UIImage {
        let address = station.faviconURL.flatMap { URL(string: $0) }
        guard let logo = await reads.stationPicture(address, station.id) else {
            return RadioArtwork.placeholderImage(stationID: station.id, name: RadioMapping.displayName(station.name),
                                                 side: Self.coverSide)
        }
        // A word mark is a line in a row of the car: the station's own
        // icon stands for it where it is closer to a square, through the
        // same gate as every picture of a station.
        if Self.isWide(logo),
           let icon = await reads.stationIcon(address, station.id),
           !Self.isWide(icon) {
            return icon
        }
        return Self.squared(logo)
    }

    private static func isWide(_ image: UIImage) -> Bool {
        guard image.size.width > 0, image.size.height > 0 else { return false }
        return max(image.size.width, image.size.height) / min(image.size.width, image.size.height) > 1.2
    }

    /// A logo in a square of a cover's size: a wide word mark stands whole
    /// on a white ground instead of shrinking to a line beside the name.
    private static func squared(_ logo: UIImage) -> UIImage {
        let side = coverSide
        guard isWide(logo) else { return logo }
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            let room = side * 0.84
            let scale = min(room / logo.size.width, room / logo.size.height)
            let size = CGSize(width: logo.size.width * scale, height: logo.size.height * scale)
            logo.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2,
                                 width: size.width, height: size.height))
        }
    }

    /// The name the app gives a group of device lists: Routines when every
    /// one is a routine, Playlists otherwise.
    private static func listsName(_ lists: [MaerPlaylists.Playlist]) -> String {
        lists.allSatisfy(\.isRoutine) ? String(localized: "Routines") : String(localized: "Playlists")
    }

    /// Device lists as a row of covers: a cover plays its list, the row's
    /// name opens the lists, each with its entries.
    private func listCovers(_ lists: [MaerPlaylists.Playlist]) async -> CPListImageRowItem {
        let shown = Array(lists.prefix(Int(CPMaximumNumberOfGridImages)))
        let tiles = await InOrderLoads.all(Array(shown.indices), atMost: 8) { @MainActor [weak self] index in
            await self?.listTile(shown[index])
        }.compactMap { $0 }
        let name = Self.listsName(lists)
        return coverRow(name, tiles) { [weak self] in self?.pushLists(name, lists) }
    }

    /// The device lists that stand at `home`, as a tab shows them: a row of
    /// covers where a cover carries its name, rows of text otherwise.
    private func listSections(at home: PlaylistHome) async -> [CPListSection] {
        let lists = SharedRows.playlists(at: home)
        guard !lists.isEmpty else { return [] }
        if CarPlayLayout.coversCarryNames { return [CPListSection(items: [await listCovers(lists)])] }
        return [CPListSection(items: lists.prefix(CarPlayLayout.sectionLimit).map(playlistRow),
                              header: Self.listsName(lists), sectionIndexTitle: nil)]
    }

    /// The page of a group of device lists: a list opens its entries.
    private func pushLists(_ name: String, _ lists: [MaerPlaylists.Playlist]) {
        let rows = lists.prefix(reads.items()).map { list in
            let row = CPListItem(text: list.name, detailText: nil, image: rowImage(Self.listSymbol))
            row.accessoryType = .disclosureIndicator
            row.handler = { [weak self] _, completion in
                Task { @MainActor [weak self] in
                    await self?.pushDeviceList(list.id)
                    completion()
                }
            }
            return row
        }
        pushRows(name, Array(rows), failed: false, empty: .listEntries)
    }

    /// A routine or a list as a cover, its picture from the covers of its
    /// entries: a tap plays it, as its card in the app.
    private func listTile(_ list: MaerPlaylists.Playlist) async -> Tile {
        let session = self.session
        let covers = list.itemIds.prefix(8).compactMap { session.coverURL(forItemId: $0) }
        let picture = await mosaic(covers)
            ?? Self.square(symbol: list.isRoutine ? "repeat" : "music.note.list")
        let id = list.id
        return Tile(image: picture, title: list.name, subtitle: nil) { [weak self] in
            await self?.startList(id: id)
        }
    }

    // MARK: - Pages

    /// A fixed page of a tab: its name, its symbol and what opens it.
    struct Page: Sendable {
        let title: String
        let symbol: String
        let open: @MainActor @Sendable () async -> Void
    }

    /// The fixed pages of a tab, in their order.
    func pages(for tab: CarPlayLayout.Tab) -> [Page] {
        switch tab {
        case .audiobooks:
            let library = reads.library()
            return [
                Page(title: String(localized: "Downloads list"), symbol: "arrow.down.circle") { [weak self] in
                    await self?.pushList(String(localized: "Downloads list"), self?.downloadedItems(.audiobooks) ?? [],
                                         empty: .tab(.audiobooks))
                },
                Page(title: String(localized: "All Books"), symbol: "books.vertical") { [weak self] in
                    // The sort runs off the main thread; what the person did
                    // while it ran decides whether it still shows.
                    guard let self else { return }
                    let asked = CarPlayRebuild.LateAsk(top: self.topTemplateId(), sort: library.sortOption.rawValue,
                                                       ascending: library.sortAscending)
                    let books = await library.sortedEntriesOffMain()
                    let now = CarPlayRebuild.LateAsk(top: self.topTemplateId(), sort: library.sortOption.rawValue,
                                                     ascending: library.sortAscending)
                    guard CarPlayRebuild.lateAnswerShows(asked: asked, now: now) else {
                        Logger.player.notice("CARPLAY late list dropped title=all-books")
                        return
                    }
                    await self.pushList(String(localized: "All Books"), books.map(\.item),
                                        empty: .tab(.audiobooks), askedTop: asked.top)
                },
            ]
        case .podcasts:
            return downloadsPage(.podcasts)
                + [Page(title: String(localized: "Shows"), symbol: "square.stack") { [weak self] in await self?.pushShows() }]
        case .music:
            let lists = CarPlayLayout.coversCarryNames ? [] : [
                Page(title: String(localized: "Playlists"), symbol: "music.note.list") { [weak self] in
                    await self?.pushPlaylists()
                },
            ]
            return downloadsPage(.music) + lists + [
                Page(title: String(localized: "Albums"), symbol: "square.stack") { [weak self] in await self?.pushAlbums() },
                Page(title: String(localized: "Artists"), symbol: "music.mic") { [weak self] in await self?.pushArtists() },
            ]
        case .start, .radio:
            return []
        }
    }

    /// The downloads of podcasts or music as a page, the titles and their
    /// order those of the app's downloads page of that kind; no page
    /// without downloads.
    private func downloadsPage(_ kind: DownloadKind) -> [Page] {
        guard !downloadedItems(kind).isEmpty else { return [] }
        return [Page(title: String(localized: "Downloads list"), symbol: "arrow.down.circle") { [weak self] in
            guard let self else { return }
            let items = self.downloadedItems(kind)
            await self.pushList(String(localized: "Downloads list"), items,
                                empty: kind == .music ? .downloadedMusic : .downloadedEpisodes)
        }]
    }

    /// The downloads of a kind as the app's downloads page of that kind
    /// shows them.
    private func downloadedItems(_ kind: DownloadKind) -> [LibraryItem] {
        switch kind {
        case .podcasts:
            SharedRows.podcastDownloads(item: ItemRouter.live.item, isDownloaded: downloads.isDownloaded(itemId:))
        case .music:
            SharedRows.musicDownloads(downloads.downloadedItemIds, source: session.musicProvider(for:))
        case .audiobooks:
            session.libraryViewModel.downloadedEntries.map(\.item)
        }
    }

    /// The pages as rows below a tab's content. The system's buttons on top
    /// of a list take a third of the screen's height, so the pages stay
    /// rows.
    private func pageSections(for tab: CarPlayLayout.Tab) -> [CPListSection] {
        let pages = pages(for: tab)
        guard !pages.isEmpty else { return [] }
        return [CPListSection(items: pages.map { pageRow($0.title, symbol: $0.symbol, open: $0.open) })]
    }

    /// Listen Again as Start merges it: an album opens its titles, a
    /// catalogue title plays, a station plays.
    private func listenAgainTiles(continued: Set<String>) async -> [Tile] {
        let session = self.session
        // The car's own shelf, then what Start resolved beside it (the
        // heard playlists and started albums), so the car shows Start's row.
        let recent = SharedRows.musicHeard(shelf: await recentAlbums().value ?? [])
        let stations = RadioStore.recents()
        // First what each entry is, in order; then the pictures of all of
        // them side by side, so the row does not wait for one after another.
        var slots: [ListenAgainSlot] = []
        for entry in SharedRows.listenAgain(albums: recent, continued: continued,
                                            limit: Int(CPMaximumNumberOfGridImages)).entries {
            switch entry {
            case .album(let id):
                if let album = recent.first(where: { $0.id == id }) { slots.append(.album(album)) }
            case .catalogTrack(let id):
                if let title = await catalogTitle(id) { slots.append(.ready(await self.tiles([title]))) }
            case .ownList(let id):
                if let list = playlistStore.playlist(id: id) { slots.append(.list(list)) }
            case .station(let id):
                if let station = stations.first(where: { $0.id == id }) { slots.append(.station(station)) }
            }
        }
        let built = await InOrderLoads.all(Array(slots.indices), atMost: 8) { @MainActor [weak self] index in
            await self?.tiles(for: slots[index], session: session) ?? []
        }
        return built.flatMap { $0 }
    }

    /// One entry of the listen-again row before its picture is loaded.
    private enum ListenAgainSlot {
        case album(LibraryItem)
        case list(MaerPlaylists.Playlist)
        case station(RadioStation)
        case ready([Tile])
    }

    private func tiles(for slot: ListenAgainSlot, session: AppSession) async -> [Tile] {
        switch slot {
        case .album(let album):
            return [Tile(image: await cover(forItemId: album.id) ?? Self.noCover, title: album.title,
                         subtitle: album.media?.metadata?.authorName) { [weak self] in
                await self?.pushTitles(of: album)
            }]
        case .list(let list):
            return [await listTile(list)]
        case .station(let station):
            return [Tile(image: await stationImage(station),
                         title: RadioMapping.displayName(station.name), subtitle: nil) { [weak self] in
                RadioPlay.play(station, playerCoordinator: session.playerCoordinator)
                self?.showNowPlaying()
            }]
        case .ready(let tiles):
            return tiles
        }
    }

    // MARK: - Audiobooks

    private func audiobookSections() async -> [CPListSection] {
        let library = session.libraryViewModel
        var sections: [CPListSection] = []
        let continued = library.continueListening.map(\.item)
        if !continued.isEmpty {
            sections.append(await section(String(localized: "Continue Listening"),
                                          continued.prefix(CarPlayLayout.sectionLimit)))
        }
        sections += await listSections(at: .library)
        return sections + pageSections(for: .audiobooks)
    }

    // MARK: - Podcasts

    private func podcastSections() async -> [CPListSection] {
        var sections: [CPListSection] = []
        // Continue comes first, as in the app's tab: the episodes under way.
        let continued = await SharedRows.continueEpisodeIds(limit: CarPlayLayout.sectionLimit)
            .compactMap { session.playableItem(forId: $0) }
        if !continued.isEmpty {
            sections.append(await section(String(localized: "Continue Listening"), continued[...]))
        }
        sections += await listSections(at: .podcasts)
        let queue = upNextItems()
        if !queue.isEmpty {
            sections.append(await section(String(localized: "Up Next"), queue.prefix(CarPlayLayout.sectionLimit)))
        }
        let latest = SharedRows.newEpisodeIds(limit: CarPlayLayout.sectionLimit)
            .compactMap { session.playableItem(forId: $0) }
        if !latest.isEmpty {
            sections.append(await section(String(localized: "New Episodes"), latest[...]))
        }
        return sections + pageSections(for: .podcasts)
    }

    func pushShows() async {
        let asked = CarPlayRebuild.LateAsk(top: topTemplateId())
        let shows = reads.shows().prefix(reads.items())
        // The shows' pictures side by side, in the order of the shows, eight
        // at once: the list is as long as the car allows.
        let images = await InOrderLoads.all(shows.map(\.artworkURL), atMost: 8) { [weak self] address in await self?.artwork(address) }
        var rows: [CPListItem] = []
        for (show, image) in zip(shows, images) {
            let row = CPListItem(text: show.title, detailText: show.author, image: rowImage(image))
            row.accessoryType = .disclosureIndicator
            row.handler = { [weak self] _, completion in
                Task { @MainActor [weak self] in
                    await self?.pushList(show.title, SharedRows.showEpisodes(show), empty: .showEpisodes)
                    completion()
                }
            }
            rows.append(row)
        }
        guard stillShows(asked) else { return }
        pushRows(String(localized: "Shows"), rows, failed: false, empty: .shows)
    }

    // MARK: - Music

    /// The server's recently played albums: Start and the music tab read
    /// the one answer, kept across rebuilds while the sources and the
    /// playing title stay (`CarPlayRebuild.refetches`).
    func recentAlbums() async -> FetchAnswer<[LibraryItem]> {
        if let recentAnswer { return recentAnswer }
        guard reads.musicOn() else { return .value([]) }
        let provider = reads.music()
        let answer = await FetchAnswer.of("carplay recent albums", logger: .music) {
            try await provider.albumShelf(shelf: .recent, size: 20)
        }
        // A rebuild cancelled meanwhile leaves the answer to the newer one.
        if CarPlayRebuild.keepsAnswer(cancelled: Task.isCancelled) { recentAnswer = answer }
        return answer
    }

    /// Recently Played as the music tab merges it, then the pages of
    /// playlists, albums and artists. A fetch that failed says so in a line
    /// of its own, apart from a library that holds nothing; every opening
    /// asks again.
    private func musicSections() async -> [CPListSection] {
        let answer = await recentAlbums()
        // The shelf, then the heard playlists and started albums Start
        // resolved beside it, as the music tab's row stands on them.
        let recent = SharedRows.musicHeard(shelf: answer.value ?? [])
        let recentFailed = answer.failed
        let recentCode = answer.code
        var played: [LibraryItem] = []
        for entry in SharedRows.musicRecentlyPlayed(heard: recent)
        where played.count < CarPlayLayout.sectionLimit {
            switch entry {
            case .album(let id): if let album = recent.first(where: { $0.id == id }) { played.append(album) }
            case .catalogTrack(let id): if let title = await catalogTitle(id) { played.append(title) }
            case .station, .ownList: break
            }
        }
        var sections: [CPListSection] = []
        // The tab's order: the playlists on top, then what was heard.
        var listsFailed = false
        var listsCode: Int?
        if CarPlayLayout.coversCarryNames {
            let lists = await keptPlaylists()
            listsFailed = lists.failed
            listsCode = lists.code
            let cards = await playlistTiles(SharedRows.musicPlaylists(server: lists.value ?? []))
            if !cards.isEmpty {
                sections.append(CPListSection(items: [
                    coverRow(String(localized: "Playlists"), cards) { [weak self] in await self?.pushPlaylists() },
                ]))
            }
        }
        if !played.isEmpty {
            sections.append(await section(String(localized: "Recently Played"),
                                          played.prefix(CarPlayLayout.sectionLimit)))
        }
        if CarPlayLayout.emptyNote(failed: recentFailed || listsFailed) == .noAnswer {
            sections.append(CPListSection(items: [noAnswerRow(code: recentCode ?? listsCode)]))
        }
        return sections + pageSections(for: .music)
    }

    /// A catalogue title by its name: what the device knows of it, else
    /// asked from its source, as the title's tile in the app does. Without
    /// a name it is left out of the row; the next rebuild asks again.
    private func catalogTitle(_ id: String) async -> LibraryItem? {
        if let known = session.libraryItem(forId: id), known.media != nil { return known }
        do {
            _ = try await LookupOccasion.automatic {
                try await ItemRouter.live.provider(id).fetchItemDetail(itemId: id)
            }
        } catch {
            guard let reason = FreeCatalog.logReason(error) else { return nil }
            Logger.library.error("CARPLAY catalogue title \(id, privacy: .private(mask: .hash)) FAILED: \(reason, privacy: .public)")
            return nil
        }
        guard let named = session.libraryItem(forId: id), named.media != nil else { return nil }
        return named
    }

    /// The server's playlists for the tabs, kept across rebuilds while the
    /// sources and the playing title stay; a cancelled rebuild keeps nothing.
    func keptPlaylists() async -> FetchAnswer<[MusicPlaylist]> {
        if let playlistsAnswer { return playlistsAnswer }
        let answer = await serverPlaylists()
        if CarPlayRebuild.keepsAnswer(cancelled: Task.isCancelled) { playlistsAnswer = answer }
        return answer
    }

    /// The server's playlists, asked anew for the page a person opens.
    private func serverPlaylists() async -> FetchAnswer<[MusicPlaylist]> {
        let provider = reads.music()
        guard reads.musicOn() else { return .value([]) }
        return await FetchAnswer.of("carplay playlists", logger: .music) {
            try await provider.allPlaylists()
        }
    }

    /// The playlists as covers: a tap plays the list in its order, as the
    /// card's body does in the app.
    private func playlistTiles(_ sources: [PlaylistCardSource]) async -> [Tile] {
        let session = self.session
        let shown = PageRows(Array(sources.prefix(Int(CPMaximumNumberOfGridImages))))
        let pictures = await InOrderLoads.all(Array(shown.rows.indices), atMost: 8) { @MainActor [weak self] index in
            await self?.cardPicture(shown.rows[index]) ?? Self.listSymbol
        }
        var tiles: [Tile] = []
        for (source, picture) in zip(shown.rows, pictures) {
            switch source.detailRoute {
            case .album(let item):
                tiles.append(Tile(image: picture, title: source.title,
                                  subtitle: nil) { [weak self] in
                    await self?.openThenShow(item.id) {
                        await SharedRows.playAlbum(item, fromTrackAt: 0, on: session.playerCoordinator)
                    }
                })
            case .maerPlaylist(let id):
                tiles.append(Tile(image: picture, title: source.title, subtitle: nil) { [weak self] in
                    await self?.startList(id: id)
                })
            default: break
            }
        }
        return tiles
    }

    private static let listSymbol = square(symbol: "music.note.list")

    /// The picture a card shows: its covers stated by the list, else
    /// fetched with its artists, as a mosaic.
    private func cardPicture(_ source: PlaylistCardSource) async -> UIImage {
        let stated = source.covers?() ?? []
        let addresses = stated.isEmpty ? await source.mosaic().covers : stated
        return await mosaic(addresses) ?? Self.listSymbol
    }

    /// The rows of a page, held on the main actor, so the loads of their
    /// pictures can read them side by side.
    private final class PageRows<Row> {
        let rows: [Row]
        init(_ rows: [Row]) { self.rows = rows }
    }

    func pushPlaylists() async {
        let asked = CarPlayRebuild.LateAsk(top: topTemplateId())
        let answer = await serverPlaylists()
        let rows = SharedRows.musicPlaylists(server: answer.value ?? [])
            .prefix(reads.items())
            .map { source in
                let row = CPListItem(text: source.title, detailText: source.placeCapsule)
                row.accessoryType = .disclosureIndicator
                row.handler = { [weak self] _, completion in
                    Task { @MainActor [weak self] in
                        switch source.detailRoute {
                        case .album(let item): await self?.pushTitles(of: item)
                        case .maerPlaylist(let id): await self?.pushDeviceList(id)
                        default: break
                        }
                        completion()
                    }
                }
                return row
            }
        guard stillShows(asked) else { return }
        pushRows(String(localized: "Playlists"), Array(rows), failed: answer.failed, code: answer.code, empty: .playlists)
    }

    /// A device list's entries; a tap plays the entry, as on its page.
    private func pushDeviceList(_ id: String) async {
        let store = playlistStore
        guard let list = store.playlist(id: id) else { return }
        let items = list.itemIds.compactMap { store.resolution(of: $0, in: list).item }
        await pushList(list.name, items, empty: .listEntries)
    }

    func pushAlbums() async {
        let asked = CarPlayRebuild.LateAsk(top: topTemplateId())
        let provider = reads.music()
        let most = reads.items()
        let answer = await FetchAnswer.of("carplay albums", logger: .music) {
            try await provider.albumPage(sort: .nameAZ, offset: 0, size: most)
        }
        var rows: [CPListItem] = []
        let albums = answer.value ?? []
        let covers = await InOrderLoads.all(albums.map(\.id), atMost: 8) { @MainActor [weak self] id in
            await self?.cover(forItemId: id)
        }
        for (album, cover) in zip(albums, covers) {
            let row = playableItem(album, cover: cover)
            row.accessoryType = .disclosureIndicator
            row.handler = { [weak self] _, completion in
                Task { @MainActor [weak self] in
                    await self?.pushTitles(of: album)
                    completion()
                }
            }
            rows.append(row)
        }
        guard stillShows(asked) else { return }
        pushRows(String(localized: "Albums"), rows, failed: answer.failed, code: answer.code, empty: .albums)
    }

    /// An album's or a server list's songs; a tap plays from that song, as
    /// on the album page.
    func pushTitles(of item: LibraryItem) async {
        let asked = CarPlayRebuild.LateAsk(top: topTemplateId())
        let answer = await FetchAnswer.of("carplay album titles", logger: .music) {
            try await reads.detail(item.id)
        }
        let tracks = answer.value.map { MusicAlbumView.trackList(of: $0).chapters } ?? []
        let rows = tracks.prefix(reads.items()).map { titleRow($0, of: item) }
        guard stillShows(asked) else { return }
        pushRows(item.title, Array(rows), failed: answer.failed, code: answer.code, empty: .albumTracks)
    }

    /// The row of one title of an album, on the album's page and on its
    /// artist's page: a tap plays the album from that title.
    private func titleRow(_ track: ABSChapter, of item: LibraryItem) -> CPListItem {
        let row = CPListItem(text: track.title, detailText: nil)
        row.handler = { [weak self] _, completion in
            Task { @MainActor [weak self] in
                await self?.openThenShow(item.id) {
                    guard let self else { return }
                    await self.reads.playAlbum(item, track.start, self.reads.player())
                }
                completion()
            }
        }
        return row
    }

    /// The page of an artist: every title, a section per album in the order
    /// of the artist's page in the app, two levels before the player as on
    /// every way. Only the albums the list can show are asked; an album that
    /// did not load is counted in one line at the end
    /// (`CarPlayLayout.artistPage`). Without an album that loaded, the page
    /// says what `pushRows` says.
    private func pushArtistPage(_ name: String, _ albums: FetchAnswer<[LibraryItem]>, asked: CarPlayRebuild.LateAsk) async {
        let shown = Array((albums.value ?? []).prefix(reads.sectionCount()))
        let detail = reads.detail
        let titles = await InOrderLoads.all(shown.map(\.id), atMost: 8) { @MainActor id in
            await Self.albumTitles(id, detail)
        }
        guard stillShows(asked) else { return }
        // Each title carries its album, so two albums of one name stay apart.
        let page = CarPlayLayout.artistPage(zip(shown, titles).map { album, tracks in
                                                (name: album.title, titles: tracks.map { $0.map { (album, $0) } }) },
                                            maxItems: reads.items(),
                                            maxSections: reads.sectionCount())
        guard !page.sections.isEmpty else {
            pushRows(name, [], failed: albums.failed || page.missing > 0, code: albums.code, empty: .artistAlbums)
            return
        }
        var sections = page.sections.map { album in
            CPListSection(items: album.titles.map { titleRow($0.1, of: $0.0) },
                          header: album.name, sectionIndexTitle: nil)
        }
        if let line = CarPlayLayout.missingAlbums(page.missing) {
            sections.append(CPListSection(items: [noteRow(line)]))
        }
        push(CPListTemplate(title: name, sections: sections))
    }

    /// The titles of one album for the artist's page; nil when its fetch
    /// failed, so the page counts it instead of dropping it.
    private static func albumTitles(_ id: String, _ detail: @MainActor (String) async throws -> LibraryItemDetail) async -> [ABSChapter]? {
        let answer = await FetchAnswer.of("carplay artist album titles", logger: .music) {
            try await detail(id)
        }
        if answer.failed { return nil }
        return answer.value.map { MusicAlbumView.trackList(of: $0).chapters } ?? []
    }

    /// The artists; an artist opens its page of every title.
    func pushArtists() async {
        let asked = CarPlayRebuild.LateAsk(top: topTemplateId())
        let artistAlbums = reads.artistAlbums
        let provider = reads.music()
        let answer = await FetchAnswer.of("carplay artists", logger: .music) {
            try await provider.allArtists()
        }
        let rows = (answer.value ?? []).prefix(reads.items()).map { artist in
            let row = CPListItem(text: artist.name ?? "", detailText: nil)
            row.accessoryType = .disclosureIndicator
            row.handler = { [weak self] _, completion in
                Task { @MainActor [weak self] in
                    guard let self else { return completion() }
                    let asked = CarPlayRebuild.LateAsk(top: self.topTemplateId())
                    let albums = await FetchAnswer.of("carplay artist albums", logger: .music) {
                        try await artistAlbums(artist)
                    }
                    await self.pushArtistPage(artist.name ?? "", albums, asked: asked)
                    completion()
                }
            }
            return row
        }
        guard stillShows(asked) else { return }
        pushRows(String(localized: "Artists"), Array(rows), failed: answer.failed, code: answer.code, empty: .artists)
    }

    // MARK: - Radio

    func radioSections() async -> [CPListSection] {
        var sections: [CPListSection] = []
        let stations = reads.stations()
        let favorites = stations.favorites
        let favoriteIds = Set(favorites.map(\.id))
        let recents = stations.recents.filter { !favoriteIds.contains($0.id) }
        // Both sections share the list's limits, favourites first.
        let kept = CarPlayLayout.fit(counts: [favorites.count, recents.count],
                                     maxItems: reads.items(),
                                     maxSections: reads.sectionCount())
        if kept[0] > 0 {
            sections.append(await stationSection(String(localized: "Favorites"), Array(favorites.prefix(kept[0]))))
        }
        if kept[1] > 0 {
            sections.append(await stationSection(String(localized: "Recently Played"), Array(recents.prefix(kept[1]))))
        }
        return sections
    }

    private func stationSection(_ title: String, _ stations: [RadioStation]) async -> CPListSection {
        let session = self.session
        var rows: [CPListItem] = []
        // The caller fits the stations to the list's limits.
        let images = await InOrderLoads.all(stations, atMost: 8) { @MainActor [weak self] station in
            await self?.stationImage(station)
        }
        for (station, loaded) in zip(stations, images) {
            let image = loaded ?? RadioArtwork.placeholderImage(stationID: station.id, name: RadioMapping.displayName(station.name),
                                                               side: Self.coverSide)
            let row = CPListItem(text: RadioMapping.displayName(station.name), detailText: nil, image: rowImage(image))
            row.handler = { [weak self] _, completion in
                Task { @MainActor [weak self] in
                    RadioPlay.play(station, playerCoordinator: session.playerCoordinator)
                    self?.showNowPlaying()
                    completion()
                }
            }
            rows.append(row)
        }
        return CPListSection(items: rows, header: title, sectionIndexTitle: nil)
    }

    // MARK: - Rows

    /// Up Next: a cold catalogue entry stays IN the car's queue and plays on
    /// tap (open resolves it); until then it carries the placeholder title.
    private func upNextItems() -> [LibraryItem] {
        queue.shownIds.compactMap { session.playableItem(forId: $0) }
    }

    private func section(_ title: String, _ items: ArraySlice<LibraryItem>) async -> CPListSection {
        var rows: [CPListItem] = []
        let covers = await InOrderLoads.all(items.map(\.id), atMost: 8) { @MainActor [weak self] id in
            await self?.cover(forItemId: id)
        }
        for (item, cover) in zip(items, covers) { rows.append(playableItem(item, cover: cover)) }
        return CPListSection(items: rows, header: title, sectionIndexTitle: nil)
    }

    /// A routine or a mixed list: a tap plays it, as its card on Start.
    func playlistRow(_ list: MaerPlaylists.Playlist) -> CPListItem {
        let row = CPListItem(text: list.name, detailText: nil, image: rowImage(UIImage(systemName: "music.note.list")))
        let id = list.id
        row.handler = { [weak self] _, completion in
            Task { @MainActor [weak self] in
                await self?.startList(id: id)
                completion()
            }
        }
        return row
    }

    /// The one start of a list in the car: the list as the store holds it
    /// at the tap, not as it stood when the tabs were built; a list that
    /// left the store starts nothing.
    private func startList(id: String) async {
        let store = reads.lists()
        guard let list = store.playlist(id: id) else { return }
        await openThenShow(nil) {
            await reads.startList(list, store, reads.player())
        }
    }

    /// A row that opens a page.
    private func pageRow(_ title: String, symbol: String, open: @escaping @MainActor () async -> Void) -> CPListItem {
        let row = CPListItem(text: title, detailText: nil, image: rowImage(UIImage(systemName: symbol)))
        row.accessoryType = .disclosureIndicator
        row.handler = { _, completion in
            Task { @MainActor in
                await open()
                completion()
            }
        }
        return row
    }

    /// A page of playable titles. It waits for its covers; a page that
    /// arrives after the person opened another screen is not pushed over it
    /// (`CarPlayRebuild.lateAnswerShows`). `askedTop` is the screen the page
    /// was asked from when the caller waited before; by default the screen
    /// on top now.
    private func pushList(_ title: String, _ items: [LibraryItem], failed: Bool = false, code: Int? = nil,
                          empty page: CarPlayLayout.Page, askedTop: ObjectIdentifier?? = nil) async {
        let asked = CarPlayRebuild.LateAsk(top: askedTop ?? topTemplateId())
        var rows: [CPListItem] = []
        let shown = Array(items.prefix(reads.items()))
        let covers = await InOrderLoads.all(shown.map(\.id), atMost: 8) { @MainActor [weak self] id in
            await self?.cover(forItemId: id)
        }
        guard stillShows(asked) else { return }
        for (item, cover) in zip(shown, covers) { rows.append(playableItem(item, cover: cover)) }
        pushRows(title, rows, failed: failed, code: code, empty: page)
    }

    /// The template on top of the car's stack, by its identity.
    private func topTemplateId() -> ObjectIdentifier? {
        interfaceController?.topTemplate.map { ObjectIdentifier($0) }
    }

    /// Whether a page asked for under `asked` still shows after its wait: a
    /// late page does not cover the screen opened meanwhile.
    private func stillShows(_ asked: CarPlayRebuild.LateAsk) -> Bool {
        let shows = CarPlayRebuild.lateAnswerShows(asked: asked, now: CarPlayRebuild.LateAsk(top: topTemplateId()))
        if !shows { Logger.player.notice("CARPLAY late list dropped: another screen is on top") }
        return shows
    }

    /// A page of rows. A fetch that failed says so: alone on a page without
    /// rows, as a last line below rows from elsewhere. A page that only
    /// holds nothing says the sentence of its kind (`CarPlayLayout.emptyTitle`).
    private func pushRows(_ title: String, _ rows: [CPListItem], failed: Bool, code: Int? = nil,
                          empty page: CarPlayLayout.Page) {
        let note = CarPlayLayout.emptyNote(failed: failed)
        let shown = note == .noAnswer && !rows.isEmpty ? rows + [noAnswerRow(code: code)] : rows
        let template = CPListTemplate(title: title, sections: shown.isEmpty ? [] : [CPListSection(items: shown)])
        switch note {
        case .noAnswer: template.emptyViewTitleVariants = [Self.noAnswer(code: code)]
        case .nothing: template.emptyViewTitleVariants = CarPlayLayout.emptyTitle(page).map { [$0] } ?? []
        }
        push(template)
    }

    /// The sentence of a fetch that failed, with the code its server or the
    /// system reported.
    private static func noAnswer(code: Int?) -> String {
        ErrorSentence.noAnswer(code: code)
    }

    /// The line of a fetch that failed, among rows; it does nothing on a tap.
    private func noAnswerRow(code: Int?) -> CPListItem {
        noteRow(Self.noAnswer(code: code))
    }

    /// A line that says what a page could not show, among rows: the failed
    /// fetch, the albums of an artist that did not load. It does nothing
    /// on a tap.
    private func noteRow(_ text: String) -> CPListItem {
        let row = CPListItem(text: text, detailText: nil)
        row.isEnabled = false
        return row
    }

    /// Lays a list on the stack while the stack has room. A template the
    /// rule or the system refuses is not shown and leaves a log line.
    func push(_ template: CPTemplate) {
        guard let interfaceController else { return }
        let depth = interfaceController.templates.count
        guard CarPlayLayout.mayPush(depth: depth) else {
            Logger.player.notice("CARPLAY push dropped, the stack is full depth=\(depth, privacy: .public)")
            return
        }
        interfaceController.change(.push(template), animated: true, completion: Self.settled("push"))
    }

    /// The closure every change of the stack ends in. Without one the
    /// system throws when it refuses the change; with it a refusal is a
    /// log line.
    private nonisolated static func settled(_ what: String) -> @Sendable (Bool, (any Error)?) -> Void {
        { done, error in
            guard !done || error != nil else { return }
            let reason = (error as NSError?).map { "\($0.domain) \($0.code)" } ?? "refused"
            Logger.player.error("CARPLAY \(what, privacy: .public) not done reason=\(reason, privacy: .public)")
        }
    }

    /// Playable row: tap starts the title via the coordinator.
    private func playableItem(_ item: LibraryItem, cover: UIImage?) -> CPListItem {
        // A title without a cover keeps the place of one, so every title of
        // a list starts at the same edge.
        let image = cover ?? Self.noCover
        // The side line carries the server's name with two music servers:
        // "Artist · Navidrome". Episodes carry none.
        let detail = [item.media?.metadata?.authorName, session.musicSourceLabel(forItemId: item.id)]
            .compactMap { $0 }.joined(separator: " · ")
        let row = CPListItem(text: item.title, detailText: detail.isEmpty ? nil : detail, image: rowImage(image))
        row.handler = { [weak self] _, completion in
            Task { @MainActor [weak self] in
                await self?.openTitle(item)
                completion()
            }
        }
        return row
    }

    /// Covers come from the ImageCache thumbnail tier (already decoded
    /// small, just right for the car).
    private func cover(forItemId id: String) async -> UIImage? {
        guard let url = reads.coverAddress(id) else { return nil }
        return await thumbnail(url)
    }

    private func artwork(_ address: String?) async -> UIImage? {
        guard let url = address.flatMap({ URL(string: $0) }) else { return nil }
        return await thumbnail(url)
    }

    /// The covers a rebuild asked for, for its line.
    private(set) var coversAsked = 0

    /// The one way the car asks for a cover, counted for the rebuild's line.
    private func thumbnail(_ url: URL) async -> UIImage? {
        coversAsked += 1
        return await reads.picture(url)
    }

    func openTitle(_ item: LibraryItem) async {
        let coordinator = reads.player()
        await openThenShow(item.id) {
            await coordinator.open(item: item)
        }
    }

    /// Every open in the car: the open, then the player, or a hint when it
    /// started nothing (`CarPlayLayout.afterOpen`). `requested` is the
    /// title or album asked for, nil for a list, which is judged by the
    /// title active before it.
    func openThenShow(_ requested: String?, _ open: () async -> Void) async {
        let coordinator = reads.player()
        let before = coordinator.activeItem?.id
        await open()
        switch CarPlayLayout.afterOpen(requested: requested, activeBefore: before,
                                       active: coordinator.activeItem?.id, failure: coordinator.loadError) {
        case .player:
            showNowPlaying()
        case .hint(let sentence):
            showHint(sentence)
        }
    }

    /// A sentence in the car with OK, for an open that started nothing.
    private func showHint(_ sentence: String) {
        guard let interfaceController else { return }
        let ok = CPAlertAction(title: String(localized: "OK"), style: .cancel) { [weak interfaceController] _ in
            interfaceController?.change(.dismiss, animated: true, completion: Self.settled("hint closed"))
        }
        Logger.player.notice("CARPLAY open failed, hint shown")
        let hint = CPAlertTemplate(titleVariants: [sentence], actions: [ok])
        interfaceController.change(.present(hint), animated: true, completion: Self.settled("hint"))
    }

    // MARK: - Player

    /// Up Next while something waits behind the title, the speed while a
    /// book or an episode plays.
    func updatePlayerExtras() {
        let coordinator = reads.player()
        let form = coordinator.viewModel?.playingForm
        let spoken = CarPlayLayout.playerExtras(for: coordinator.activeItem?.id, markedForm: form)
        nowPlaying.isUpNextButtonEnabled = CarPlayLayout.offersUpNext(
            for: coordinator.activeItem?.id, markedForm: form, waiting: queue.shownIds.count + context.shownIds.count)
        var buttons: [CPNowPlayingButton] = []
        if spoken, let rate = coordinator.viewModel?.playbackRate {
            buttons.append(rateButton(showing: Double(rate)))
        }
        if CarPlayLayout.offersShuffle(for: coordinator.activeItem?.id, markedForm: form,
                                       waitingInContext: context.shownIds.count) {
            buttons.append(shuffleButton())
        }
        if RemoteCommandRule.kind(forItem: coordinator.activeItem?.id, markedForm: form) == .songs {
            buttons.append(repeatButton())
        }
        nowPlaying.updateNowPlayingButtons(buttons)
    }

    /// Repeat in music, the same state as the app's button: a tap goes
    /// off, list, song; the button shows whether repeat is on.
    private func repeatButton() -> CPNowPlayingButton {
        let button = CPNowPlayingRepeatButton { [weak self] _ in
            Task { @MainActor [weak self] in
                PlayerViewModel.setRepeat(AppStorageKeys.musicRepeatModeValue.next)
                self?.updatePlayerExtras()
            }
        }
        button.isSelected = AppStorageKeys.musicRepeatModeValue != .off
        return button
    }

    /// Mixes the rest of what was started, or puts it back in order; the
    /// button shows which. Nothing is kept: a new start runs in order.
    private func shuffleButton() -> CPNowPlayingButton {
        let button = CPNowPlayingShuffleButton { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.context.setShuffled(!self.context.isShuffled)
            }
        }
        button.isSelected = context.isShuffled
        return button
    }

    /// The speed button with the app's own label for the speed. The
    /// system's rate button reads no speed from the app and shows 0x.
    private func rateButton(showing rate: Double) -> CPNowPlayingButton {
        let label = SpeedMenu.label(rate) + "×"
        let size = CPNowPlayingButtonMaximumImageSize
        let font = UIFont.systemFont(ofSize: size.height * 0.62, weight: .semibold)
        let text = NSAttributedString(string: label, attributes: [.font: font, .foregroundColor: UIColor.white])
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            let fit = min(1, size.width / max(text.size().width, 1))
            let scaled = NSAttributedString(string: label, attributes: [
                .font: font.withSize(font.pointSize * fit), .foregroundColor: UIColor.white,
            ])
            let box = scaled.size()
            scaled.draw(at: CGPoint(x: (size.width - box.width) / 2, y: (size.height - box.height) / 2))
        }
        return CPNowPlayingImageButton(image: image.withRenderingMode(.alwaysTemplate)) { [weak self] _ in
            Task { @MainActor [weak self] in self?.stepRate() }
        }
    }

    /// The next of the app's speeds; the button then shows it.
    private func stepRate() {
        guard let model = session.playerCoordinator.viewModel else { return }
        let next = CarPlayLayout.nextRate(after: Double(model.playbackRate), rates: SpeedMenu.rates)
        model.setPlaybackRate(Float(next))
    }

    func nowPlayingTemplateUpNextButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {
        Task { await pushUpNext() }
    }

    /// What plays after the title, as the app's queue page lists it: the
    /// orders first, then the rest of what was started, named by its source.
    func pushUpNext() async {
        // A second tap on a short way while the first list is put together
        // lays no second list over it.
        guard !upNextPushing, !Self.isSame(interfaceController?.topTemplate, upNextList) else { return }
        upNextPushing = true
        defer { upNextPushing = false }
        var sections: [CPListSection] = []
        let orders = upNextItems()
        let rest = context.shownIds.compactMap { session.playableItem(forId: $0) }
        // One limit of rows for the list, what was queued first.
        let kept = CarPlayLayout.upNext(orders: orders.count, rest: rest.count,
                                        maxItems: reads.items(),
                                        maxSections: reads.sectionCount())
        if kept.orders > 0 {
            sections.append(await section(String(localized: "Up Next"), orders.prefix(kept.orders)))
        }
        if kept.rest > 0 {
            let header = context.sourceTitle.map { String(localized: "Continuing from \($0)") }
                ?? String(localized: "Continuing")
            sections.append(await section(header, rest.prefix(kept.rest)))
        }
        let list = CPListTemplate(title: String(localized: "Up Next"), sections: sections)
        upNextList = list
        push(list)
    }

    func nowPlayingTemplateAlbumArtistButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {}

    /// Shows the player. It lies in the stack at most once: a tap in the
    /// list the player opened goes back to it.
    func showNowPlaying() {
        guard let interfaceController else { return }
        let stack = interfaceController.templates
        let move = CarPlayLayout.playerMove(playerOnTop: interfaceController.topTemplate === nowPlaying,
                                            playerIndex: stack.firstIndex { $0 === nowPlaying },
                                            depth: stack.count)
        switch move {
        case .stay:
            break
        case .back:
            interfaceController.change(.back(to: nowPlaying), animated: true, completion: Self.settled("back to player"))
        case .push:
            interfaceController.change(.push(nowPlaying), animated: true, completion: Self.settled("player"))
        case .full:
            Logger.player.notice("CARPLAY player not shown, the stack is full depth=\(stack.count, privacy: .public)")
        }
    }
}
