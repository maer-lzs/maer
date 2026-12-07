// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// What the widget's rows, the background downloads and the device's search
/// keep when a reading finds nothing: a reading that failed or is not known
/// yet is no empty stock, and nothing writes an empty one over it.
struct SourcesWidgetsWriteTests {
    private func code(_ path: String) throws -> String {
        SyncContractFenceTests.stripped(try SourceTree.text(SourceTree.root.appendingPathComponent(path)))
    }

    // MARK: The widget's rows

    @Test("a rows file that does not read is no empty list, and a cut leaves it")
    func anUnreadableRowsFileStays() throws {
        #expect(ContinueRows.read(data: nil) == .absent)
        #expect(ContinueRows.read(data: Data("not json".utf8)) == .unreadable, "a file that does not read reads as no file")
        let rows = ContinueRows(rows: [], passAtMs: 5)
        #expect(ContinueRows.read(data: try JSONEncoder().encode(rows)) == .rows(rows))
        #expect(!ContinueRows.mayCut(.unreadable), "a cut writes over a file that did not read")
        #expect(ContinueRows.mayCut(.absent))
        #expect(ContinueRows.mayCut(.rows(rows)))
    }

    @Test("both cuts of the rows ask whether they may write", .needsTheSources)
    func bothCutsAsk() throws {
        let writer = try code("Sources/Providers/ContinueRowsWriter.swift")
        #expect(writer.components(separatedBy: "ContinueRows.mayCut(").count - 1 == 2,
                "the cut after a switch and the cut of a server that left both ask the rule")
    }

    @Test("a title whose access is not read yet stays in the rows after a switch")
    func anUnknownAccessStays() {
        #expect(ContinueBySource.sourceStands(available: false, accessUnknown: true), "a locked start drops the server's titles")
        #expect(ContinueBySource.sourceStands(available: true, accessUnknown: false))
        #expect(!ContinueBySource.sourceStands(available: false, accessUnknown: false))
    }

    @Test("the switch asks the rule with the source's access, the server's podcasts answer it too", .needsTheSources)
    func theSwitchAsksTheAccess() throws {
        let session = try code("Sources/AppSession.swift")
        let switchBody = session.components(separatedBy: "func reconfigureSources() {").dropFirst().first?
            .components(separatedBy: "\n    }\n").first ?? ""
        #expect(switchBody.contains("ContinueBySource.sourceStands("), "the switch reads only isAvailable")
        #expect(switchBody.contains(".accessUnknown"))
        #expect(try code("Sources/Providers/ABSPodcastProvider.swift").contains("var accessUnknown: Bool"),
                "the server's podcasts answer the default, false")
    }

    // MARK: The background downloads

    @Test("the prune of the download targets writes nothing when it read nothing or removed nothing")
    func thePruneWritesOnlyARemoval() {
        #expect(DownloadDestinations.pruned(nil, active: [], live: []) == nil, "a map that did not read is written empty")
        #expect(DownloadDestinations.pruned(["1": "/a"], active: ["1"], live: []) == nil, "an unchanged map is written")
        #expect(DownloadDestinations.pruned(["1": "/a", "2": "/b", "3": "/c"], active: ["1"], live: ["3"]) == ["1": "/a", "3": "/c"])
    }

    @Test("the start of the downloader prunes through the rule", .needsTheSources)
    func theStartPrunesThroughTheRule() throws {
        let downloader = try code("Sources/Networking/FileDownloader.swift")
        let start = downloader.components(separatedBy: "session.getAllTasks").dropFirst().first?
            .components(separatedBy: "\n    }\n").first ?? ""
        #expect(start.contains("DownloadDestinations.pruned("), "the prune filters and writes by itself")
    }

    // MARK: The device's search

    @Test("rows that did not read, or a device without its tags, offer no known books")
    @available(iOS 27, *)
    func anUnknownReadingOffersNothing() {
        let book = BookEntity(id: "r1", itemId: "a", title: "Alpha", author: "A", narrator: nil, series: nil, genres: [])
        #expect(SpotlightIndex.knownOffer([], rowsRead: false, tagsKnown: true) == nil, "a failed read empties the search")
        #expect(SpotlightIndex.knownOffer([], rowsRead: true, tagsKnown: false) == nil, "a device without its tags empties the search")
        #expect(SpotlightIndex.knownOffer([book], rowsRead: true, tagsKnown: true)?.map(\.id) == ["r1"])
        #expect(SpotlightIndex.knownOffer([], rowsRead: true, tagsKnown: true)?.isEmpty == true, "a library read empty is known")
    }

    @Test("an offer that is not known leaves the books in the index")
    @available(iOS 27, *)
    @MainActor
    func anUnknownOfferLeavesTheBooks() async {
        let books = SpotlightRecorder()
        let alpha = BookEntity(id: "r1", itemId: "a", title: "Alpha", author: "A", narrator: nil, series: nil, genres: [])
        await SpotlightIndex.$taskIndex.withValue(books.index()) {
            await SpotlightIndex.forget()
            await SpotlightIndex.reconcile(books: { [alpha] }, signedIn: { true })
            books.calls = []
            await SpotlightIndex.reconcile(books: { nil }, signedIn: { true })
            #expect(books.calls.isEmpty, "an unknown offer empties the index: \(books.calls)")
            await SpotlightIndex.forget()
        }
    }

    @Test("the pass of the books reads through the rule", .needsTheSources)
    func theBooksPassAsksTheRule() throws {
        let shortcuts = try code("Sources/AppShortcuts.swift")
        let pass = shortcuts.components(separatedBy: "static func reconcile(books:").dropFirst().first?
            .components(separatedBy: "signedIn:").first ?? ""
        #expect(pass.contains("SpotlightIndex.knownOffer(") || pass.contains("knownOffer("),
                "the pass offers whatever the rows gave")
    }

    @Test("before the server's shows are read, the shows on offer are not known")
    @available(iOS 27, *)
    func showsBeforeTheServerAreNotKnown() {
        let show = PodcastShowEntity(id: "s1", title: "Eins")
        #expect(SpotlightIndex.showsOffer([show], serverShowsRead: false) == nil, "the subscriptions alone replace the shows")
        #expect(SpotlightIndex.showsOffer([show], serverShowsRead: true)?.map(\.id) == ["s1"])
    }

    @Test("a pass of the shows before the server's are read leaves the index")
    @available(iOS 27, *)
    @MainActor
    func theShowsWaitForTheServer() async {
        let kept = SpotlightIndex.showIndex
        defer { SpotlightIndex.showIndex = kept }
        let shows = SpotlightRecorder()
        SpotlightIndex.showIndex = shows.index(naming: \.id)
        let both: @MainActor () -> [PodcastShowEntity] = { [PodcastShowEntity(id: "s1", title: "Eins"),
                                                             PodcastShowEntity(id: "s2", title: "Zwei")] }
        await SpotlightIndex.reconcileShows(shows: both, showsRead: { true })
        shows.calls = []
        await SpotlightIndex.reconcileShows(shows: { [PodcastShowEntity(id: "s1", title: "Eins")] }, showsRead: { false })
        #expect(shows.calls.isEmpty, "a pass before the server's shows took the server's show out: \(shows.calls)")
    }
}
#endif
