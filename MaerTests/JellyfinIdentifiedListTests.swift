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
    private func code(_ path: String) throws -> String {
        try String(contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8)
    }

    /// The text of the function named `name` in `code`, to the end of its
    /// body (the first closing brace at the indent of a member).
    private func function(_ name: String, in code: String) throws -> Substring {
        let start = try #require(code.range(of: "func \(name)("))
        let rest = code[start.upperBound...]
        let end = rest.range(of: "\n    }\n")?.lowerBound ?? rest.endIndex
        return rest[..<end]
    }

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

    @Test("Fence: every Jellyfin item list leaves out what has no id", .needsTheSources)
    func everyListIsIdentified() throws {
        let models = try code("Sources/Models/JellyfinModels.swift")
        #expect(models.contains("nonisolated struct JFItem: IdentifiedEntry"), "an item without an id fails its whole list")
        #expect(models.contains(".identified(JFItem.self, forKey: .items)"), "the items of an answer go around the rule")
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

    @Test("Fence: the audiobooks are listed counted, and the library hands on whether it is whole", .needsTheSources)
    func theLibraryAsksTheRule() throws {
        let client = try code("Sources/Networking/JellyfinClient.swift")
        #expect(try function("audioBooks", in: client).contains("allPagesCounted("),
                "the audiobooks end at a page that lost a file")
        let provider = try code("Sources/Providers/JellyfinProvider.swift")
        #expect(provider.contains("JellyfinBookFold.listingTotal("), "a library that lost books stands as whole")
    }

    // MARK: A book that lost a file is not shown

    @Test("a book that lost a file is not shown: its positions would point elsewhere")
    func aBookThatLostAFileIsNotShown() {
        #expect(!JellyfinBookFold.mayShow(lostFiles: 1), "a book with a part missing writes wrong positions")
        #expect(JellyfinBookFold.mayShow(lostFiles: 0))
    }

    @Test("Fence: the folded book asks whether a file was lost, and refuses with the sentence there is", .needsTheSources)
    func theFoldedBookAsksTheRule() throws {
        let detail = try function("foldedBookDetail", in: try code("Sources/Providers/JellyfinProvider.swift"))
        #expect(detail.contains("JellyfinBookFold.mayShow(") && detail.contains("throw JellyfinClient.JellyfinError.decoding"),
                "a book that lost a file is shown with its parts shifted")
    }
}
#endif
