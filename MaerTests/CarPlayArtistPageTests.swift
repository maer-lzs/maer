// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The page of an artist in the car: every title of the artist, a section
/// per album, two levels before the player as on every other way.
struct CarPlayArtistPageTests {
    private typealias Page = (sections: [CarPlayLayout.AlbumSection<String>], missing: Int)

    private static func page(_ albums: [(name: String, titles: [String]?)], maxItems: Int = 100,
                             maxSections: Int = 50) -> Page {
        CarPlayLayout.artistPage(albums, maxItems: maxItems, maxSections: maxSections)
    }

    @Test("the sections follow the albums, each with its titles in order")
    func theSectionsFollowTheAlbums() {
        let page = Self.page([("First", ["a", "b"]), ("Second", ["c"])])
        #expect(page.sections.map(\.name) == ["First", "Second"])
        #expect(page.sections.map(\.titles) == [["a", "b"], ["c"]])
    }

    @Test("over the limit of rows the page is cut at its end, and an album left without a row is gone")
    func theRowLimitCutsAtTheEnd() {
        let page = Self.page([("First", ["a", "b"]), ("Second", ["c", "d"]), ("Third", ["e"])], maxItems: 3)
        #expect(page.sections.map(\.titles) == [["a", "b"], ["c"]])
        #expect(page.sections.map(\.name) == ["First", "Second"], "an album without a row stands as an empty head")
    }

    @Test("over the limit of sections the later albums are gone")
    func theSectionLimitDropsTheLaterAlbums() {
        let page = Self.page([("First", ["a"]), ("Second", ["b"]), ("Third", ["c"])], maxSections: 2)
        #expect(page.sections.map(\.name) == ["First", "Second"])
    }

    @Test("an album without titles gets no section")
    func anEmptyAlbumHasNoSection() {
        let page = Self.page([("First", ["a"]), ("Empty", []), ("Third", ["c"])])
        #expect(page.sections.map(\.name) == ["First", "Third"])
    }

    @Test("an album that failed to load is not dropped in silence: the page counts it for its last line")
    func aFailedAlbumIsCounted() {
        let page = Self.page([("First", ["a"]), ("Failed", nil), ("Third", ["c"])])
        #expect(page.sections.map(\.name) == ["First", "Third"])
        #expect(page.missing == 1, "the page does not say that an album is missing")
        let tight = Self.page([("First", ["a", "b"]), ("Failed", nil)], maxItems: 2)
        #expect(tight.sections.map(\.titles) == [["a"]], "the line of the missing albums takes a row of the list")
    }
}

struct CarPlayArtistPageFenceTests {
    private static func source() throws -> String {
        SyncContractFenceTests.stripped(try SourceTree.text(
            SourceTree.root.appendingPathComponent("Sources/CarPlay/CarPlaySceneDelegate.swift")))
    }

    /// The body of one function, up to the next function of the type; empty
    /// without the function, so each expectation below says what is missing.
    private static func body(_ name: String) throws -> String {
        guard let after = try source().components(separatedBy: "func \(name)(").dropFirst().first else { return "" }
        return after.components(separatedBy: "\n    private func ").first ?? after
    }

    @Test("Fence: an artist opens its page of sections, not the list of its albums", .needsTheSources)
    func theArtistOpensItsPage() throws {
        let artists = try Self.body("pushArtists")
        #expect(artists.contains("pushArtistPage(") && !artists.contains("pushList(artist.name"),
                "an artist opens the list of its albums again, and a title under it is out of reach")
        let page = try Self.body("pushArtistPage")
        #expect(page.contains("prefix(Int(CPListTemplate.maximumSectionCount))"),
                "the page asks more albums than it can show")
    }

    @Test("Fence: a title on the artist's page and on the album's page is one row that plays from it", .needsTheSources)
    func oneRowOfATitle() throws {
        let row = try Self.body("titleRow")
        #expect(row.contains("SharedRows.playAlbum(") && row.contains("fromTrackAt:"))
        #expect(try Self.body("pushTitles").contains("titleRow(") && Self.body("pushArtistPage").contains("titleRow("),
                "a title is built twice")
    }
}
#endif
