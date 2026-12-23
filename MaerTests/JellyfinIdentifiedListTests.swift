// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A Jellyfin item without an id leaves its list; the rest of the answer
/// stands. A listing that lost an item is not the whole library, and a
/// book that lost a file is not shown with its parts shifted.
struct JellyfinIdentifiedListTests {
    private func items(_ count: Int, from first: Int = 0) throws -> [JFItem] {
        try (first..<(first + count)).map {
            try JSONDecoder().decode(JFItem.self, from: Data(#"{"Id":"f\#($0)"}"#.utf8))
        }
    }

    // MARK: Lists keep what has an id

    @Test("a list with an item without an id keeps the other items")
    func aListWithAnItemWithoutIdKeepsTheOthers() throws {
        let wire = #"{"Items":[{"Id":"a","Name":"one"},{"Name":"no id"},{"Id":"c"}],"TotalRecordCount":3}"#
        let result = try JSONDecoder().decode(JFItemsResult.self, from: Data(wire.utf8))
        #expect(result.items?.map(\.id) == ["a", "c"])
    }

    @Test("an item with an id that does not decode still fails, as before")
    func anItemWithAnIdThatDoesNotDecodeStillFails() {
        #expect(throws: (any Error).self) {
            _ = try JSONDecoder().decode(JFItemsResult.self, from: Data(#"{"Items":[{"Id":"a","Name":7}]}"#.utf8))
        }
    }

    // MARK: A listing that lost an item is not the whole library

    @Test("a page that lost an item for want of an id is no last page")
    func thePagesEndAtWhatCame() async throws {
        let files = try items(5)
        var starts: [Int] = []
        let listing = try await JellyfinClient.allPagesCounted(limit: 3) { start, _ in
            starts.append(start)
            // The first page came with three items, one without an id.
            if start == 0 { return (Array(files[0..<2]), nil, 1) }
            return (Array(files[2..<5].prefix(2)), nil, 0)
        }
        #expect(starts.count == 2, "the listing ended at a page that lost an item: \(starts)")
        #expect(listing.items.count == 4)
    }

    @Test("a listing that lost an item is not the whole library")
    func aListingThatLostItemsIsNotWhole() async throws {
        let files = try items(2)
        let listing = try await JellyfinClient.allPagesCounted(limit: 500) { _, _ in (files, nil, 1) }
        #expect(!listing.whole, "a listing that lost an item stood as the whole library")
        let clean = try await JellyfinClient.allPagesCounted(limit: 500) { _, _ in (files, nil, 0) }
        #expect(clean.whole)
    }

    @Test("the books of a listing that lost files name a total above them, so the load is not whole")
    func theLibraryOfALosingListingIsNotWhole() {
        #expect(JellyfinBookFold.listingTotal(books: 3, lostFiles: 1) > 3, "a library that lost books stood as whole")
        #expect(JellyfinBookFold.listingTotal(books: 3, lostFiles: 0) == 3)
    }

    /// Two files of one book, and with `lost` a third that came without an id.
    private static func listing(lost: Bool) -> String {
        let whole = #"{"Id":"f1","Name":"One","Type":"AudioBook","ParentId":"folder","Album":"Book","IndexNumber":1,"RunTimeTicks":1000000000},{"Id":"f2","Name":"Two","Type":"AudioBook","ParentId":"folder","Album":"Book","IndexNumber":2,"RunTimeTicks":1000000000}"#
        let nameless = #",{"Name":"Three","Type":"AudioBook","ParentId":"folder","Album":"Book","IndexNumber":3}"#
        return #"{"Items":[\#(whole)\#(lost ? nameless : "")]}"#
    }

    @Test("the provider's books library names a total above its books after a listing that lost a file, else their number",
          arguments: [true, false])
    @MainActor func theLibraryAsksTheRule(lost: Bool) async throws {
        let stand = try await JellyfinStand.start(["/Users/u/Items?ParentId=v-books": Self.listing(lost: lost)])
        defer { stand.stop() }
        let page = try await stand.provider.fetchLibraryItemsPage(libraryId: JellyfinProvider.libraryId(booksViewId: "v-books"),
                                                                  limit: 500, page: 0)
        #expect(page.items.count == 1)
        #expect((page.total > page.items.count) == lost, "total \(page.total) of \(page.items.count) books")
    }

    // MARK: A book that lost a file is not shown

    @Test("a book that lost a file is not shown: its positions would point elsewhere")
    func aBookThatLostAFileIsNotShown() {
        #expect(!JellyfinBookFold.mayShow(lostFiles: 1), "a book with a part missing writes wrong positions")
        #expect(JellyfinBookFold.mayShow(lostFiles: 0))
    }

    @Test("the page of a folded book opens whole and is refused when its folder lost a file")
    @MainActor func theFoldedBookAsksTheRule() async throws {
        let stand = try await JellyfinStand.start(["/Users/u/Items/folder": #"{"Id":"folder","Name":"Book","Type":"Folder"}"#,
                                                   "/Users/u/Items?ParentId=folder": Self.listing(lost: false)])
        defer { stand.stop() }
        let itemId = "jf:book:" + JellyfinBookFold.foldedRawId(parentId: "folder", album: "Book")
        #expect(try await stand.provider.fetchItemDetail(itemId: itemId).media.tracks?.map(\.contentUrl) == ["f1", "f2"])
        stand.answer("/Users/u/Items?ParentId=folder", Self.listing(lost: true))
        await #expect(throws: JellyfinClient.JellyfinError.decoding, "a book that lost a file is shown with its parts shifted") {
            _ = try await stand.provider.fetchItemDetail(itemId: itemId)
        }
    }
}
#endif
