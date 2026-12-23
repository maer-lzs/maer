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

    /// The bytes of a rows file no build of this app reads stay as they are,
    /// whichever way cuts the rows; a file that reads is cut.
    @Test("the cut after a switch and the cut of a server that left leave a rows file that does not read")
    @MainActor
    func bothCutsAsk() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        try await AppGroup.$ownContainer.withValue(own.url) {
            let file = try #require(ContinueRows.url)
            let broken = Data("not json".utf8)
            try broken.write(to: file)
            await ContinueRowsWriter.keepStanding { _ in false }
            #expect(try Data(contentsOf: file) == broken, "the cut after a switch wrote over a file that did not read")
            await ContinueRowsWriter.forgetServer { _ in true }
            #expect(try Data(contentsOf: file) == broken, "the cut of a server that left wrote over a file that did not read")

            func row(_ id: String) -> WidgetSourceRow {
                WidgetSourceRow(source: .audiobooks, itemId: id, title: id, subtitle: nil, fraction: 0.5,
                                remainingText: nil, isLive: false, kindSymbol: "book", cover: nil, playedAt: 1)
            }
            #expect(ContinueRows(rows: [row("li_a"), row("li_b")], passAtMs: 1).save(), "the precondition: a file that reads")
            await ContinueRowsWriter.forgetServer { $0 == "li_a" }
            #expect(ContinueRows.load()?.rows.map(\.itemId) == ["li_b"], "a file that reads is not cut")
        }
    }

    @Test("a title whose access is not read yet stays in the rows after a switch")
    func anUnknownAccessStays() {
        #expect(ContinueBySource.sourceStands(available: false, accessUnknown: true), "a locked start drops the server's titles")
        #expect(ContinueBySource.sourceStands(available: true, accessUnknown: false))
        #expect(!ContinueBySource.sourceStands(available: false, accessUnknown: false))
    }

    // MARK: The background downloads

    @Test("the prune of the download targets writes nothing when it read nothing or removed nothing")
    func thePruneWritesOnlyARemoval() {
        #expect(DownloadDestinations.pruned(nil, active: [], live: []) == nil, "a map that did not read is written empty")
        #expect(DownloadDestinations.pruned(["1": "/a"], active: ["1"], live: []) == nil, "an unchanged map is written")
        #expect(DownloadDestinations.pruned(["1": "/a", "2": "/b", "3": "/c"], active: ["1"], live: ["3"]) == ["1": "/a", "3": "/c"])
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
        await SpotlightIndex.$ownStand.withValue(SpotlightIndex.Stand(books: books.index(),
                                                                      shows: SpotlightRecorder().index(naming: \.id))) {
            await SpotlightIndex.reconcile(books: { [alpha] }, signedIn: { true })
            books.calls = []
            await SpotlightIndex.reconcile(books: { nil }, signedIn: { true })
            #expect(books.calls.isEmpty, "an unknown offer empties the index: \(books.calls)")
        }
    }

    /// The pass as the app asks it, over rows and tags of the test's own.
    @Test("the app's pass of the books keeps the index when the rows or the tags do not read, and sets it when they do")
    @available(iOS 27, *)
    @MainActor
    func theBooksPassAsksTheRule() async throws {
        let rows = try await LibraryRowStore(connection: try SQLiteConnection(path: ":memory:"))
        _ = try await rows.replaceAll(LibraryDiskCache(items: [CatalogDatabaseTests.item("li_a", title: "Alpha")], progress: [:]))
        let owners = OutwardSamples.owners(["li_a": OutwardSamples.serverA])
        let tags: @Sendable () -> ((String) -> String?)? = { OutwardServerTag.tagOf(owners: owners, salt: OutwardSamples.saltA) }
        let books = SpotlightRecorder()
        await SpotlightIndex.$ownStand.withValue(SpotlightIndex.Stand(books: books.index(),
                                                                      shows: SpotlightRecorder().index(naming: \.id))) {
            await BookStock.$own.withValue(BookStock(rows: { rows }, tags: tags)) {
                await SpotlightIndex.reconcile(signedIn: { true })
            }
            #expect(books.calls == ["remove", "add li_a"], "the pass offers no book the rows hold: \(books.calls)")
            books.calls = []
            await BookStock.$own.withValue(BookStock(rows: { throw URLError(.cannotOpenFile) }, tags: tags)) {
                await SpotlightIndex.reconcile(signedIn: { true })
            }
            #expect(books.calls.isEmpty, "rows that did not read empty the search: \(books.calls)")
            await BookStock.$own.withValue(BookStock(rows: { rows }, tags: { nil })) {
                await SpotlightIndex.reconcile(signedIn: { true })
            }
            #expect(books.calls.isEmpty, "a device without its tags empties the search: \(books.calls)")
        }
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
        let shows = SpotlightRecorder()
        let both: @MainActor () -> [PodcastShowEntity] = { [PodcastShowEntity(id: "s1", title: "Eins"),
                                                             PodcastShowEntity(id: "s2", title: "Zwei")] }
        await SpotlightIndex.$ownStand.withValue(SpotlightIndex.Stand(books: SpotlightRecorder().index(),
                                                                      shows: shows.index(naming: \.id))) {
            await SpotlightIndex.reconcileShows(shows: both, showsRead: { true })
            #expect(shows.calls == ["remove", "add s1,s2"], "the precondition: the index holds both")
            shows.calls = []
            await SpotlightIndex.reconcileShows(shows: { [PodcastShowEntity(id: "s1", title: "Eins")] }, showsRead: { false })
            #expect(shows.calls.isEmpty, "a pass before the server's shows took the server's show out: \(shows.calls)")
        }
    }
}
#endif
