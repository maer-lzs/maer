// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

/// A passage that stands in one file exactly so often: the wire between a
/// view or a default of the app and the rule a case runs with a value of its
/// own. Read in the code with every run of whitespace as one space.
struct CatalogPassage: Sendable {
    let path: String
    let text: String
    /// 0 for a passage that must not stand there.
    let count: Int

    init(_ path: String, _ text: String, _ count: Int = 1) {
        self.path = path
        self.text = text
        self.count = count
    }

    func finding(in files: [TreeFile]) throws -> String? {
        let found = try files.at(path).squeezed.components(separatedBy: text).count - 1
        return found == count ? nil : "\(path) holds \(found) instead of \(count): \(text)"
    }
}

extension Fence {
    /// Holds the passages. The offenders are made from the table: each file
    /// with one passage more, and with a fixed value in place of each.
    static func catalogPassages(_ passages: [CatalogPassage], sourceLocation: SourceLocation = #_sourceLocation) throws {
        let files = try Tree.shared.files(Set(passages.map(\.path)).sorted())
        let offenders = try passages.flatMap { one -> [TreeFile] in
            let file = try files.at(one.path)
            let more = file.appending("\n\(one.text)\n")
            guard one.count > 0 else { return [more] }
            return [more, TreeFile(path: one.path, text: file.squeezed.replacingOccurrences(of: one.text, with: "fixedValue"))]
        }
        try wholeSet(files, offenders: offenders, sourceLocation: sourceLocation) { files in
            try passages.compactMap { try $0.finding(in: files) }
        }
    }
}

extension SourceFences {
    /// Where the catalogues are wired: what a page hands to its rule, and
    /// what the app takes where a case hands in a value of its own.
    @Suite struct CatalogPassageFenceTests {
        private static let browse = "Sources/Views/BrowseRow.swift"
        private static let sourcePage = "Sources/Views/CatalogSourcePage.swift"
        private static let layout = "Sources/Views/TabContentLayout.swift"

        @Test("the Browse page starts its loads together, and each lane is filled by its own load")
        func theBrowsePageLoadsTogether() throws {
            try Fence.catalogPassages([
                CatalogPassage(Self.browse, "await BrowseLoad.together(wanted.map(step))"),
                CatalogPassage(Self.browse, "case .sources: return { await freeCatalogStore.ensureSourcesLoaded() }"),
                CatalogPassage(Self.browse, "case .recommendations: return { await recommendations.refreshIfNeeded() }"),
                CatalogPassage(Self.browse, "case .oldRecords: return { let answer = await ShellacSection.rowTitles() "
                    + "if let titles = answer.value { oldRecords = titles } note(.oldRecords, failed: answer.failed) }"),
                CatalogPassage(Self.browse, "case .charts: return { guard let chip = CatalogGenreAxis.hoerspielChips.first else { return } "
                    + "let answer = await CatalogGenreAxis.chartPool(for: chip) if let pool = answer.value { charts = pool } "
                    + "note(.charts, failed: answer.failed) }"),
            ])
        }

        @Test("Browse recommends no show the person already follows")
        func browseLeavesOwnShowsOut() throws {
            try Fence.catalogPassages([
                CatalogPassage(Self.browse, "case .recommendations: return PodcastShowSources.excludingOwned(recommendations.results).map(BrowseTile.recommendation)"),
            ])
        }

        /// Without the area the page behind a tab shows every area, and
        /// without the switch a source that is off stands again.
        @Test("the page behind a tab shows the area of the tab, and page and row leave out a source that is switched off")
        func thePageTakesItsArea() throws {
            try Fence.catalogPassages([
                CatalogPassage("Sources/Views/LibraryView.swift", ".navigationDestination(for: BrowseRoute.self) { route in "
                    + "BrowsePage(freeCatalogStore: freeCatalogStore, playerCoordinator: playerCoordinator, area: route.area) }"),
                CatalogPassage(Self.browse, "BrowseSection.shown(in: area, isAllowed: Self.isAllowed)"),
                CatalogPassage(Self.browse, "BrowseMix.interleave(BrowseSection.shown(in: area, isAllowed: isAllowed).map(lane), limit: RowPreview.limit * 2)"),
            ])
        }

        /// A default that asked for the picture would turn a refusal and a
        /// dropped connection into "no cover" for the whole session.
        @Test("the services that remember a missing cover ask the picture door for its verdict")
        func theRememberersAskForTheVerdict() throws {
            let services = ["Sources/Networking/CoverArtArchive.swift", "Sources/Networking/RadioArtworkService.swift"]
            try Fence.catalogPassages(services.flatMap { path in
                [CatalogPassage(path, "verdict: @escaping @Sendable (URL) async -> Artwork.Verdict = { await Artwork.verdict(for: $0) }"),
                 CatalogPassage(path, "Artwork.image(", 0)]
            })
        }

        @Test("every way of the picture cache to the network passes its answer through the one rule")
        func everyWayOfTheCacheAsksTheRule() throws {
            let cache = "Sources/Networking/ImageCache.swift"
            try Fence.catalogPassages([
                CatalogPassage(cache, "Artwork.bytes(from:", 3),
                CatalogPassage(cache, "Artwork.accepted(data: fetched, response: response, url:", 2),
                CatalogPassage(cache, "Artwork.accepted(data: answer.data, response: answer.response, url: coverURL)", 1),
            ])
        }

        /// The playing song's own cover stands first, or a playlist shows
        /// one cover for all its songs. Two loads and the declaration: a
        /// further load under the same key could replace the feed's picture.
        @Test("the lock screen shows the song's cover before the entry's, and loads one cover per way")
        func theLockScreenTakesTheSongsCover() throws {
            let lock = "Sources/ViewModels/PlayerViewModel+NowPlaying.swift"
            try Fence.catalogPassages([
                CatalogPassage(lock, "loadArtwork(coverURL: songCoverURL ?? item.flatMap { provider.largeCoverURL(forItemId: $0.id) })"),
                CatalogPassage(lock, "loadArtwork(coverURL:", 3),
            ])
        }

        /// The draw is the task of its page: it ends with the page, and one
        /// that comes back does not draw again by itself.
        @Test("every area page draws from its own catalogue, as a task of the page that its menu shows")
        func everyPageDrawsFromItsCatalogue() throws {
            let archive = "Sources/Views/Music/ArchiveMusicPages.swift"
            try Fence.catalogPassages([
                CatalogPassage(archive, ".catalogShuffleActions { await CatalogShuffle.play(area: area, coordinator: playerCoordinator) }"),
                CatalogPassage(archive, ".catalogShuffleActions { await CatalogShuffle.play(area: ArchiveMusicCatalog.shellacAll, coordinator: playerCoordinator) }"),
                CatalogPassage("Sources/Views/Music/MusicLibraryPages.swift",
                        ".catalogShuffleActions { await CatalogShuffle.playJamendo(coordinator: playerCoordinator) }"),
                CatalogPassage(Self.sourcePage, ".catalogShuffleActions(shown: !source.isFeedBased) { "
                    + "await CatalogShuffle.playBook(source: source, coordinator: playerCoordinator) }"),
                CatalogPassage(Self.layout, ".pageActions(\"catalog-actions\", shown: shown, busy: request != nil) { "
                    + "CatalogShuffleEntry(busy: request != nil) { request = UUID() } }"),
                CatalogPassage(Self.layout, ".task(id: request) { guard let running = request else { return } await draw() "
                    + "if request == running { request = nil } }"),
                CatalogPassage(Self.layout, ".onDisappear { request = nil }"),
                CatalogPassage(Self.layout, "Task { await draw() }", 0),
                CatalogPassage("Sources/Views/DetailHeader.swift", "if busy { ProgressView() } else { Image(systemName: \"ellipsis.circle\") }"),
            ])
        }

        /// Without a key the draw names that cause; an empty key would pass
        /// the check and end as "found nothing".
        @Test("the Jamendo draw checks the app's own key, from the menu and from the row button")
        func theJamendoDrawTakesTheAppsKey() throws {
            try Fence.catalogPassages([
                CatalogPassage("Sources/Providers/CatalogShuffle.swift", "clientId: String? = JamendoClient.clientId()"),
                CatalogPassage(Self.layout, "copy.accessoryDraw = { await CatalogShuffle.playJamendo(tags: tags, coordinator: coordinator) }"),
            ])
        }

        @Test("the app keeps its catalogue titles in its documents and hears the reader of the index")
        func theAppsCatalogueKeepsItsHome() throws {
            try Fence.catalogPassages([
                CatalogPassage("Sources/Providers/FreeCatalogProvider.swift", "FreeCatalogProvider(ablage: .documents, reader: CatalogIndexShelfReader.shared,"),
            ])
        }

        /// On a device in German a title typed in German passes every case
        /// that compares it with the catalogue of texts.
        @Test("the title of each decade comes from the catalogue of texts")
        func theDecadesAreTranslated() throws {
            try Fence.catalogPassages(["1930s", "1940s", "1950s", "1960s"].map {
                CatalogPassage("Sources/Models/CatalogGenreAxis.swift", "(\"\($0)\", String(localized: \"\($0)\"))")
            })
        }

        /// A pass that starts by itself keeps the gap of a failed shelf; the
        /// person's Retry does not wait for it, nor does the one later question.
        @Test("the source page hands its shelves the gap after a failure, and Retry and the later question go past it")
        func theShelvesKeepTheirGap() throws {
            try Fence.catalogPassages([CatalogPassage(Self.sourcePage, "failed: .session, asksAgain: caller == \"retry\" || caller == \"later\", ask: ask)")])
        }

        /// The page can stay open while its switch goes off in the settings.
        @Test("the source page asks its switch before the pause of the later question, after it, and between its two questions")
        func theLaterQuestionKeepsToTheSwitch() throws {
            try Fence.catalogPassages([
                CatalogPassage(Self.sourcePage, "asked: askedLater, online: isOnline && source.isAllowed)"),
                CatalogPassage(Self.sourcePage, "await CatalogLaterAsk.run(allowed: { source.isAllowed }) {"),
                CatalogPassage(Self.sourcePage, "guard source.isAllowed else { return } await loadShelves(by: \"later\")"),
            ])
        }

        /// A LibriVox title is served by archive.org and hangs on LibriVox.
        @Test("the tile of an archive.org title hands the source of the title to the runtime")
        func theRuntimeKnowsItsSource() throws {
            let tile = "Sources/Views/FeedArtwork.swift"
            try Fence.catalogPassages([
                CatalogPassage(tile, "let source = catalogFacts.archiveSource(item.id)"),
                CatalogPassage(tile, "runtimeSeconds(identifier: identifier, of: source)"),
            ])
        }

        /// The page of a source and the full list behind it can stay open
        /// while their switch goes off. What the device holds is still drawn;
        /// a pass the switch broke off is not booked, so it runs again later.
        @Test("the source page and its full list ask their switch before the first request, and a pass broken off by it is not booked")
        func theOpeningKeepsToTheSwitch() throws {
            try Fence.catalogPassages([
                CatalogPassage(Self.sourcePage, "guard !source.isFeedBased, sourceIsOn, !isLoading, !paging.reachedEnd else { return }"),
                CatalogPassage(Self.sourcePage, "guard sourceIsOn, !isLoading, !paging.reachedEnd else { return }"),
                CatalogPassage(Self.sourcePage, "keptIndex: keptIndex) guard source.isAllowed else { return }"),
                CatalogPassage(Self.sourcePage, "started -= 1 } guard source.isAllowed else { break }"),
                CatalogPassage(Self.sourcePage, "guard source.isAllowed else { shelfFailures = failures return }"),
                CatalogPassage(Self.sourcePage, "shelfFailures = failures guard source.isAllowed else { return } let counts"),
            ])
        }

        /// The settings lie over the open pages of Jamendo and Musopen, so a
        /// page watches its switch: a kept copy says "switched off" with the
        /// source on again, and nothing starts the load.
        @Test("the pages of Jamendo and Musopen watch their switch, load when it turns and ask it before a load")
        func theMusicPagesKeepToTheirSwitch() throws {
            let jamendo = "Sources/Views/Music/MusicLibraryPages.swift", musopen = "Sources/Views/Music/MusopenViews.swift"
            let watched = ".storageKey, store: AppStorageKeys.store) private var sourceIsOn = true"
            try Fence.catalogPassages([
                CatalogPassage(jamendo, "@AppStorage(ExternalSources.jamendo" + watched, 2),
                CatalogPassage(jamendo, ".loads(whileOn: sourceIsOn) { _ in if items.isEmpty { await loadAll() }"),
                CatalogPassage(jamendo, ".loads(whileOn: sourceIsOn) { _ in await load() }"),
                CatalogPassage(jamendo, "guard sourceIsOn else { return }", 3),
                CatalogPassage(musopen, "@AppStorage(ExternalSources.musopen" + watched),
                CatalogPassage(musopen, ".loads(whileOn: sourceIsOn) { _ in if reading.readsOnAppear { await readAll() } }"),
                CatalogPassage(musopen, "guard sourceIsOn else { return }"),
            ])
        }

        /// The settings lie over the open page of a source and its full list too.
        @Test("the source page and its full list watch their switch and load when it turns")
        func theSourcePagesWatchTheirSwitch() throws {
            try Fence.catalogPassages([
                CatalogPassage(Self.sourcePage, "private let switches = CatalogSourceSwitches()", 3),
                CatalogPassage(Self.sourcePage, ".loads(whileOn: switches.isOn(source)) { _ in await open() }"),
                CatalogPassage(Self.sourcePage, ".loads(whileOn: switches.isOn(source)) { turnedOn in let asks = paging.asksOnAppear"),
            ])
        }

        /// The folder is made and kept out of the backup on that way only.
        @Test("the app opens its catalogue database through its marked folder")
        func theAppsDatabaseLiesInItsFolder() throws {
            try Fence.catalogPassages([
                CatalogPassage("Sources/Storage/CatalogRowStore.swift", "guard let directory = CatalogRowStore.directory else { "
                    + "throw SQLiteError.open(\"no Application Support\") } return try await CatalogRowStore.open(in: directory)"),
            ])
        }

        @Test("the rights section hands licence and year to the rule")
        func theSectionAsksWithBoth() throws {
            let section = "Sources/Views/CatalogDetailExtras.swift"
            try Fence.catalogPassages([
                CatalogPassage(section, "CatalogRightsLine.of(itemId: itemId, licence: licence, year: year)"),
                CatalogPassage(section, "self.init(itemId: item.id, year: item.media?.metadata?.publishedYear?.value, licence: licence)"),
            ])
        }

        /// The page of a release and the player hand in the year, or the
        /// line on the age of a recording is gone. This holds the call, not
        /// the answer: for a song of a release the player asks under the
        /// song's id, and whether the register knows its licence there is
        /// not held here.
        static let rightsSection = OneDecision(
            "CatalogRightsSection(", in: "Sources/Views/CatalogDetailExtras.swift",
            askedIn: [
                "Sources/Views/BookDetailScreen.swift": ["CatalogRightsSection(item: entry.item, licence: catalogFacts.licence(entry.id))"],
                "Sources/Views/CatalogSourcePage.swift": ["CatalogRightsSection(itemId: itemId, year: detail.media.metadata?.publishedYear?.value, licence: catalogFacts.licence(itemId), linksSource: false)"],
                "Sources/Views/PlayerView.swift": ["CatalogRightsSection(itemId: id, year: viewModel.item?.media.metadata?.publishedYear?.value, licence: catalogFacts.licence(id), font: .footnote, alignment: .leading, linksSource: false)"],
            ])

        @Test("each surface hands its title's year and licence to the rights section")
        func theSurfacesHandInTheYear() throws { try Fence.decision(Self.rightsSection, in: Tree.shared.sources()) }

        /// With a wrong count the page would play a shorter album and miss
        /// nothing.
        static let releaseSongs = OneDecision(
            "ArchiveMusicLoader.albumSongs(", in: "Sources/ViewModels/ArchiveMusicLoader.swift",
            askedIn: [
                "Sources/Providers/CatalogShuffle.swift": ["ArchiveMusicLoader.albumSongs(albumId: $0)"],
                "Sources/Providers/CatalogShuffleSongs.swift": ["ArchiveMusicLoader.albumSongs(albumId: $0)"],
                "Sources/Views/CatalogSourcePage.swift": ["ArchiveMusicLoader.albumSongs(albumId: itemId, count: tracks.count)"],
                "Sources/Views/Music/MusicView.swift": ["ArchiveMusicLoader.albumSongs(albumId: $0)"],
            ])

        @Test("the songs of a release are asked with the count the page shows, a tile asks without one")
        func theSongsAreAskedWithTheirCount() throws { try Fence.decision(Self.releaseSongs, in: Tree.shared.sources()) }

        @Test("the loader takes count and songs of a release from one answer, no detail beside it")
        func theLoaderAsksNoDetail() throws {
            try Fence.catalogPassages([CatalogPassage("Sources/ViewModels/ArchiveMusicLoader.swift", "fetchItemDetail", 0)])
        }

        @Test("the shared menu of the collections and the page of a release draw the download entry of music")
        func theDownloadEntryIsDrawn() throws {
            try Fence.catalogPassages([
                CatalogPassage("Sources/Views/Music/MusicView.swift", "if let musicDownload { MusicDownloadMenuItems(itemId: musicDownload) }"),
                CatalogPassage(Self.sourcePage, "if Self.offersMusicDownload(itemId, isAlbum: effectiveFlavor == .album) { MusicDownloadMenuItems(itemId: itemId) }"),
            ])
        }

        /// A music title of Browse without a known form opens as an album.
        static let detailsPage = OneDecision(
            "CatalogDetailsPage.open(", in: "Sources/Views/FreeCatalogRows.swift",
            askedIn: ["Sources/Views/BrowseRow.swift": ["CatalogDetailsPage.open(itemId: item.id, unstartedForm: .album, pushMusicRoute: pushMusicRoute.run, pushFreeAudiobooksRoute: pushFreeAudiobooksRoute.run)"]])

        @Test("a music tile of Browse opens the page of its title, as an album while its form is unknown")
        func aBrowseTileOpensItsPage() throws { try Fence.decision(Self.detailsPage, in: Tree.shared.sources()) }

        @Test("the door of a catalogue failure asks the device's reach, and the cell that only logs asks for the measured reason")
        func theDoorAsksTheReach() throws {
            let door = "Sources/ViewModels/CatalogPageFailure.swift"
            try Fence.catalogPassages([
                CatalogPassage(door, "let online = await Reachability.isConnected()"),
                CatalogPassage(door, "FreeCatalog.failureReason(error, online: online)"),
                CatalogPassage("Sources/Views/CatalogTrackCell.swift", "guard let reason = FreeCatalog.logReason(error) else { return }"),
            ])
        }

        @Test("the notice of a ready stock says the date it was handed")
        func theNoticeSaysTheDate() throws {
            try Fence.catalogPassages([
                CatalogPassage("Sources/Views/CatalogStockNotice.swift", "case .ready: if let lastUpdated { line(icon: \"clock.arrow.circlepath\", "
                    + "text: Text(\"Last updated on \\(lastUpdated.formatted(date: .abbreviated, time: .omitted)).\")) }"),
            ])
        }

        @Test("the settings draw the sentence on responsibility")
        func theSettingsDrawTheSentence() throws {
            try Fence.catalogPassages([CatalogPassage("Sources/Views/SettingsView.swift", "Text(verbatim: UserResponsibility.sentence)")])
        }
    }
}
