// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The catalog's chain asks whether a reading is heard, a LibriVox book keeps
/// the names of its sections, and the download and the book's page read a
/// detail's tracks and chapters the way the player does.
struct CatalogChainCleanupTests {
    @Test("a reading whose mark stands at its end or says played is heard; one in the middle or without a mark is not")
    func aHeardReading() {
        let atTheEnd = ProgressMark.entry(position: 1200, duration: 1200, nowMs: 1)
        let inTheMiddle = ProgressMark.entry(position: 600, duration: 1200, nowMs: 1)
        #expect(ChapterEntryRules.heardToTheEnd(stored: atTheEnd), "a reading heard to its end counts as unheard")
        #expect(!ChapterEntryRules.heardToTheEnd(stored: inTheMiddle))
        #expect(!ChapterEntryRules.heardToTheEnd(stored: nil))
    }

    @Test("tracks stand in one order for the download and the player: by the server's index, else by their place, equal ones as they came")
    func tracksStandInOneOrder() {
        func track(_ index: Int?, _ name: String) -> ABSAudioTrack {
            ABSAudioTrack(index: index, startOffset: nil, duration: 1, contentUrl: name, metadata: nil)
        }
        let byIndex = ChapterModel.ordered([track(3, "c"), track(1, "a"), track(2, "b")])
        #expect(byIndex.map(\.contentUrl) == ["a", "b", "c"])
        let byPlace = ChapterModel.ordered([track(nil, "a"), track(nil, "b"), track(nil, "c")])
        #expect(byPlace.map(\.contentUrl) == ["a", "b", "c"])
        let equal = ChapterModel.ordered([track(1, "a"), track(1, "b"), track(0, "first")])
        #expect(equal.map(\.contentUrl) == ["first", "a", "b"], "equal places changed their order")
    }

    @Test("a LibriVox book's sections keep their names as the names of its parts")
    func theSectionsKeepTheirNames() throws {
        let book = try JSONDecoder().decode(LibriVoxBook.self, from: Data(ChapterChainCatalogTests.book.utf8))
        let tracks = FreeCatalog.tracks(from: book.sections)
        #expect(tracks.map { $0.metadata?.title } == ["Peter Breaks Through", "The Shadow"],
                "the sections lost their names")
        let chapters = ChapterModel.trackChapters(tracks, duration: 1200)
        #expect(chapters.map(\.title) == ["Peter Breaks Through", "The Shadow"])
    }
}
#endif
