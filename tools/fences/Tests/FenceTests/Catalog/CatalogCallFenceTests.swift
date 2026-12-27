// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import TreeReader

/// A call that must stand where it stands, as often as counted: a rule or a
/// step the catalogue and the search rely on. The count covers the whole
/// tree, so a new caller is seen like one that went.
struct CountedCall: Sendable, CustomTestStringConvertible {
    /// The call as its callers write it; its declaration does not count.
    let call: String
    /// What the listener loses when a caller goes.
    let why: String
    let stock: [String: Int]

    init(_ call: String, _ why: String, _ stock: [String: Int]) {
        self.call = call
        self.why = why
        self.stock = stock
    }

    var testDescription: String { call }

    func findings(in files: [TreeFile]) -> [String] {
        var counts: [String: Int] = [:]
        for file in files {
            let all = file.code.components(separatedBy: call).count - 1
            let declared = file.code.components(separatedBy: "func " + call).count - 1
            if all > declared { counts[file.path] = all - declared }
        }
        return StockDrift.findings(counts: counts, stock: stock).map { "\($0): \(why)" }
    }
}

extension SourceFences {
    @Suite struct CatalogCallFenceTests {
        static let calls: [CountedCall] = [
            // The stocks of the catalogue.
            CountedCall(".loadDiagnosed(", "a stock file is read in the one load of the service, off the main thread", [
                "Sources/ViewModels/CatalogStockService.swift": 1]),
            CountedCall("indexOnceTheAccessReads(", "the index runs once the sync access reads, after the start and after the first unlock", [
                "Sources/ViewModels/AppHousekeeping.swift": 2]),
            CountedCall("if AccessFollowers.followOnceTheAccessReads(by: \"scene active\") {",
                        "the index runs only when the access was read just now, not at every return", [
                "Sources/ViewModels/AppHousekeeping.swift": 1]),
            CountedCall("read: () -> MaerSyncAccessRead = { MaerSyncAccess.read() }", "the run reads the access now, never the one noted at the start", [
                "Sources/Networking/MaerSyncCatalog.swift": 1]),
            // Gutenberg plays with estimated durations first.
            CountedCall("readRealDurationsAgain(by: \"scene active\"", "the return to the app reads the real durations", [
                "Sources/ViewModels/AppHousekeeping.swift": 1]),
            CountedCall("readRealDurationsAgain(by: \"network back\"", "a returned network reads the real durations", [
                "Sources/Views/LibraryView.swift": 1]),
            CountedCall("readRealDurationsAgain(by: \"start\"", "a start reads the real durations", [
                "Sources/ViewModels/PlayerViewModel.swift": 1]),
            CountedCall("readRealDurationsAgain(by: \"next part\"", "the next part reads the real durations", [
                "Sources/ViewModels/PlayerViewModel.swift": 1]),
            CountedCall("self.saveLocalStand(", "the clock keeps the stand of a playback that does not end", [
                "Sources/ViewModels/PlayerViewModel.swift": 1]),
            // Musopen: the next movement comes from the whole catalog.
            CountedCall("MusopenReload.run(", "the end of a movement reads the catalog when nothing follows", [
                "Sources/ViewModels/PlayerCoordinator.swift": 1]),
            CountedCall("musopenPrefetch.begin(title: item.title, readToEnd: MusopenLoader.musopenReadToEnd)", "a movement begins the reading, so its end does not wait for it", [
                "Sources/ViewModels/PlayerCoordinator.swift": 1]),
            CountedCall("musopenPrefetch.result", "the end waits for the reading that runs", [
                "Sources/ViewModels/PlayerCoordinator.swift": 1]),
            CountedCall("ForEach(reading.ordered)", "the page shows composer, then work", [
                "Sources/Views/Music/MusopenViews.swift": 1]),
            CountedCall("if reading.showsFailedLine", "a failure below the rows is said", [
                "Sources/Views/Music/MusopenViews.swift": 1]),
            CountedCall("LoadFailedView(form: .line) { Task { await readAll() } }", "the line below the rows asks again", [
                "Sources/Views/Music/MusopenViews.swift": 1]),
            CountedCall("await MusopenLoader.readAll(reading, using: clients) { reading = $0 }", "a retry reads on from where the page stood and shows each answer", [
                "Sources/Views/Music/MusopenViews.swift": 1]),
            CountedCall("if reading.readsOnAppear", "a page left halfway reads on", [
                "Sources/Views/Music/MusopenViews.swift": 1]),
            CountedCall("MusopenCover(title: parts.title, composer: parts.composer)", "a recording's cover is drawn once, behind its address", [
                "Sources/Views/Music/MusopenViews.swift": 1]),
            CountedCall("Self.flavor(itemId: itemId, form: catalogFacts.archiveForm(itemId), route: flavor)", "a work of Gutenberg opens as an album", ["Sources/Views/CatalogSourcePage.swift": 1]),
            CountedCall("$0.page(playerCoordinator: playerCoordinator)", "a route of music opens no page", ["Sources/Views/Music/MusicNavigation.swift": 1]),
            // The rows of a day.
            CountedCall("Self.musicShare(of: rows, musopen: AppStorageKeys.musopenActive)",
                        "Start mixes the free music, Musopen only while its source is on", ["Sources/Views/HomeView.swift": 1]),
            CountedCall("jamendoOffset(remembered: JamendoClient.rememberedFullCount(tags: [], filter: .none), day: Date())",
                        "the row turns with the day inside the number Jamendo named", ["Sources/ViewModels/FreeCatalogLoader.swift": 1]),
            // The search.
            CountedCall("commitQuery(", "a search is a recent one when it is sent or a hit is chosen", [
                "Sources/Views/LibraryView.swift": 1, "Sources/Views/SearchScreen.swift": 1]),
            CountedCall("RecentSearches.record($0)", "only a committed search is noted", [
                "Sources/ViewModels/GlobalSearchModel.swift": 1]),
            CountedCall("Self.gutenbergResults(books, provider: provider)", "the search names a Gutenberg book like every other surface", [
                "Sources/ViewModels/GlobalSearchModel.swift": 1]),
            CountedCall("drill.append(.playlistsFailed)", "failed playlists say nothing", ["Sources/Views/SearchScreen.swift": 1]),
            CountedCall("ask(again: retry)", "the page of a failure asks again", ["Sources/Views/SearchScreen.swift": 1]),
            CountedCall("case .artists: go(to: .artists)", "a failed question is asked again, not another one", ["Sources/Views/SearchScreen.swift": 1]),
            CountedCall("case .playlists: go(to: .playlists)", "a failed question is asked again, not another one", ["Sources/Views/SearchScreen.swift": 1]),
            CountedCall("case .podcastGenre(let genre): openPodcastGenre(genre)", "a failed question is asked again, not another one", [
                "Sources/Views/SearchScreen.swift": 1]),
            CountedCall("SearchHitLock.locked(hits) { subs.lock(feedURL: $0) }", "a show among the hits carries its lock", [
                "Sources/Providers/ProviderSearch.swift": 1]),
            CountedCall("lock: result.lock", "the row of a hit draws its lock", ["Sources/Views/SearchScreen.swift": 1]),
            CountedCall("= NavigationPath()", "a stack is set to its root in one place, which forgets a search set aside", [
                "Sources/Views/LibraryView.swift": 1]),
            CountedCall("returnToRoot(", "Home, a tap on a tab and a new search go through the one place", [
                "Sources/Views/LibraryView.swift": 5]),
            CountedCall("searchReturn.forget(", "a search set aside comes back with a jump to the root", [
                "Sources/Views/LibraryView.swift": 3]),
            CountedCall("scopesAtSide: tabBarPlacement.isSide", "the page draws its scopes beside the column", [
                "Sources/Views/LibraryView.swift": 1]),
            CountedCall("searchScopeColumn", "the column carries the scopes while the search is open", [
                "Sources/Views/LibraryView.swift": 2]),
            CountedCall("if !scopesAtSide", "the page draws its scopes beside the column", ["Sources/Views/SearchScreen.swift": 1]),
            CountedCall("if SearchClosePlace.of(barsBelow: false, fieldFocused: searchFieldFocused) == .besideField {",
                        "the column keeps the X until the keyboard is up", ["Sources/Views/LibraryView.swift": 1]),
            CountedCall("if SearchClosePlace.of(barsBelow: barsBelow, fieldFocused: searchFieldFocused) == .besideField { searchCloseButton() }",
                        "the X stands beside the field while the column has none", ["Sources/Views/LibraryView.swift": 1]),
            // A source that does not answer.
            CountedCall("GutenbergMirror.fetch(", "a question to Gutenberg passes the mirror rule", [
                "Sources/Networking/HTTP.swift": 1, "Sources/Networking/GutenbergWorks.swift": 1]),
            CountedCall(".viaGutenbergMirror", "a stream passes the mirror rule", [
                "Sources/ViewModels/PlayerViewModel.swift": 1]),
            CountedCall("if gutenbergMirrorStep(index: index, cause: .server,", "a track whose server failed asks www", [
                "Sources/ViewModels/PlayerViewModel.swift": 1]),
            CountedCall("if gutenbergMirrorStep(index: index, cause: errorCause,", "a track that failed asks www for its own cause", [
                "Sources/ViewModels/PlayerViewModel.swift": 1]),
            CountedCall("GutenbergMirror.probe($0)", "www is asked by one step", ["Sources/ViewModels/PlayerViewModel.swift": 1]),
            CountedCall("failedView(.line, code: discoveryFailureCode)", "the failure over standing rows is said as the source's", [
                "Sources/Views/Radio/RadioView.swift": 1]),
            CountedCall("failedView(.line, code: nil)", "the failure of the region is said as the source's", [
                "Sources/Views/Radio/RadioView.swift": 1]),
            CountedCall("failedView(.page(", "the failure of an empty page is said as the source's", [
                "Sources/Views/Radio/RadioView.swift": 1]),
            // The stay of a tile: each network site of a tile's question
            // stays first, each tile marks its questions.
            CountedCall("TileDwell.stood(", "a question reaches the network without a stay", [
                "Sources/Networking/Artwork.swift": 1, "Sources/Networking/ImageCache.swift": 1,
                "Sources/Networking/ArchiveRuntimeService.swift": 1, "Sources/Networking/FreeCatalogClients.swift": 2,
                "Sources/Networking/FeedArtworkService.swift": 1, "Sources/Networking/ArtistPortraitService.swift": 1,
                "Sources/Networking/RadioLogoService.swift": 1]),
            CountedCall("TileDwell.stood(TileDwell.cover)", "a cover stays shorter than a lookup", [
                "Sources/Networking/Artwork.swift": 1, "Sources/Networking/ImageCache.swift": 1]),
            CountedCall("TileDwell.standing", "a tile asks while it flies past", [
                "Sources/Views/CachedAsyncImage.swift": 1, "Sources/Views/FeedArtwork.swift": 2,
                "Sources/Views/BrowseRow.swift": 1, "Sources/Views/Music/MusicBrowseViews.swift": 1,
                "Sources/Views/Radio/RadioArtwork.swift": 1, "Sources/Views/CatalogTrackCell.swift": 1,
                "Sources/Views/PlayQueueView.swift": 1]),
            // Covers that are not there.
            CountedCall("if notesPlaceholder(data: data, url: url) {", "a placeholder is asked again at every appearance", [
                "Sources/Networking/Artwork.swift": 1]),
            CountedCall("AbsentCovers.contains(url)", "the memory answers before the network", [
                "Sources/Networking/Artwork.swift": 1, "Sources/Views/CachedAsyncImage.swift": 1]),
            CountedCall("AbsentCovers.flush(", "the sweep writes the list", ["Sources/Networking/Artwork.swift": 1]),
            CountedCall("AbsentCovers.forgetAll(", "clearing the covers asks every address again", [
                "Sources/Networking/Artwork.swift": 1]),
            CountedCall("ArchiveRightsNote(", "every surface of archive.org carries the one notice", [
                "Sources/Views/CatalogSourcePage.swift": 1, "Sources/Views/Music/ArchiveMusicPages.swift": 2]),
            // The questions of a music tile are countable in a device log.
            CountedCall("IndexRunLine.measured(\"artistInfo\"", "a question without its line", [
                "Sources/Providers/JellyfinProvider.swift": 1, "Sources/Providers/SubsonicProvider.swift": 1]),
            CountedCall("IndexRunLine.measured(\"mosaic\"", "a question without its line", [
                "Sources/Providers/JellyfinProvider.swift": 1, "Sources/Providers/SubsonicProvider.swift": 1]),
            CountedCall("IndexRunLine.write(kind: \"portrait\"", "a question without its line", [
                "Sources/Networking/ArtistPortraitService.swift": 1]),
        ]

        @Test("a call the catalogue and the search rely on stands where it stood, as often as counted", arguments: calls)
        func theCallsStand(_ call: CountedCall) throws {
            let files = try Tree.shared.sources()
            let offenders = try call.stock.keys.sorted().map { try files.at($0).replacing(call.call, with: "gone(") }
            Fence.wholeSet(files, offenders: offenders) { call.findings(in: $0) }
        }

        @Test("a new caller is seen like one that went, and the declaration is no caller")
        func theCountSeesBothWays() {
            let call = CountedCall("rule(", "why", ["A.swift": 1])
            let home = TreeFile(path: "Home.swift", text: "static func rule(x: Int) {}")
            let one = TreeFile(path: "A.swift", text: "let a = rule(x: 1)\n// rule(x: 2)")
            #expect(call.findings(in: [home, one]).isEmpty)
            #expect(call.findings(in: [home]).count == 1)
            #expect(call.findings(in: [home, one, TreeFile(path: "B.swift", text: "rule(x: 3)")]).count == 1)
        }
    }
}
