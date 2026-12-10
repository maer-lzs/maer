// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A Subsonic entry without an id leaves its list; the rest of the answer
/// stands. A list that lost an entry is not the whole list: it removes
/// nothing on the device and on the server.
struct SubsonicIdentifiedListTests {
    private func body(_ json: String) throws -> SubsonicBody {
        try JSONDecoder().decode(SubsonicEnvelope.self,
                                 from: Data(#"{"subsonic-response":{"status":"ok",\#(json)}}"#.utf8)).subsonicResponse
    }

    private func code(_ path: String) throws -> String {
        try String(contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8)
    }

    /// The text of the function named `name` in `code`, to its next `func`.
    private func function(_ name: String, in code: String) throws -> Substring {
        let start = try #require(code.range(of: "func \(name)("))
        let rest = code[start.upperBound...]
        let end = rest.range(of: "\n    func ")?.lowerBound ?? rest.endIndex
        return rest[..<end]
    }

    // MARK: Removing by position from a shortened list

    @Test("a playlist that lost an entry removes nothing by position: the server would remove another song")
    func aShortenedListRemovesNothing() {
        #expect(!PlaylistRemoval.mayRemove(dropped: 1), "positions after the lost entry point at other songs")
        #expect(PlaylistRemoval.mayRemove(dropped: 0))
    }

    @Test("Fence: removing from a playlist asks whether its list is whole, and refuses with the sentence there is", .needsTheSources)
    func removingAsksTheRule() throws {
        let remove = try function("removeSongs", in: try code("Sources/Providers/SubsonicProvider.swift"))
        #expect(remove.contains("PlaylistRemoval.mayRemove(") && remove.contains("throw PlaylistRemoval.Changed()"),
                "a playlist that lost an entry is still removed from by position")
    }

    // MARK: Lists keep what has an id

    @Test("an album with a song without an id keeps the other songs")
    func anAlbumWithASongWithoutIdKeepsTheOthers() throws {
        let album = try body(#""album":{"id":"al1","name":"A","song":[{"id":"s1","title":"one"},{"title":"no id"},{"id":"s3","title":"three"}]}"#).album
        #expect(album?.song?.map(\.id) == ["s1", "s3"])
    }

    @Test("a playlist with an entry without an id keeps the other entries")
    func aPlaylistWithAnEntryWithoutIdKeepsTheOthers() throws {
        let list = try body(#""playlist":{"id":"p1","name":"P","entry":[{"id":"s1"},{"title":"no id"}]}"#).playlist
        #expect(list?.entry?.map(\.id) == ["s1"])
    }

    @Test("a search keeps the songs, albums and artists that have an id")
    func searchKeepsWhatHasAnId() throws {
        let found = try body(#"""
            "searchResult3":{"artist":[{"id":"ar1","name":"X"},{"name":"no id"}],
            "album":[{"name":"no id"},{"id":"al1","name":"Y"}],
            "song":[{"id":"s1"},{"title":"no id"}]}
            """#).searchResult3
        #expect(found?.artist?.map(\.id) == ["ar1"])
        #expect(found?.album?.map(\.id) == ["al1"])
        #expect(found?.song?.map(\.id) == ["s1"])
    }

    @Test("an entry with an id that does not decode still fails, as before")
    func anEntryWithAnIdThatDoesNotDecodeStillFails() {
        #expect(throws: (any Error).self) {
            _ = try body(#""album":{"id":"al1","song":[{"id":"s1","duration":"long"}]}"#)
        }
    }

    @Test("a list in a synthesized answer keeps what has an id, as a hand-written one does")
    func aSynthesizedListKeepsWhatHasAnId() throws {
        let starred = try body(#""starred2":{"song":[{"title":"no id"},{"id":"s2"}],"album":[{"id":"al1"}]}"#).starred2
        #expect(starred?.song?.map(\.id) == ["s2"])
    }

    @Test("Fence: every list of Subsonic entries leaves out what has no id", .needsTheSources)
    func everyListIsIdentified() throws {
        // The entries that carry an id; genres, folders, bookmarks and
        // lyrics lines carry none and stay plain lists. Each of the four is
        // a `SubsonicIdentified`, which routes every decode of its lists,
        // and no hand-written decode goes around that.
        let models = try code("Sources/Models/SubsonicModels.swift")
        let unmarked = ["Song", "Album", "Artist", "Playlist"].filter {
            !models.contains("nonisolated struct Subsonic\($0): SubsonicIdentified")
        }
        #expect(unmarked.isEmpty, "entries whose lists fail whole for one without an id: \(unmarked)")
        let around = models.split(separator: "\n").filter {
            $0.range(of: #"decodeIfPresent\(\[Subsonic(Song|Album|Artist|Playlist)\]"#, options: .regularExpression) != nil
        }
        #expect(around.isEmpty, "a hand-written decode around the rule: \(around.count) places")
    }

    // MARK: A list that lost an entry is not the whole list

    private func entry(_ id: String) -> SongCatalog.Entry {
        SongCatalog.Entry(id: id, title: id, artist: nil, album: nil, albumId: nil, duration: nil,
                          created: nil, played: nil, playCount: nil)
    }

    @Test("a whole load that lost an entry adds and removes nothing that is there")
    func aWholeLoadThatDroppedKeepsWhatIsThere() throws {
        let kept = SongCatalog(entries: [entry("a"), entry("b")], wholeAt: 100, serverCount: 2, serverLastScan: nil)
        let next = try #require(SongCatalogRule.afterDroppedWhole([entry("b"), entry("c")], dropped: 1, kept: kept,
                                                                  count: 3, lastScan: nil),
                                "a list that lost an entry took the place of the whole")
        #expect(Set(next.entries.map(\.id)) == ["a", "b", "c"])
        #expect(next.wholeAt == 100, "a list that lost an entry says it is whole")
    }

    @Test("Fence: the song pages end at the number of entries that came, not at those that stayed", .needsTheSources)
    func thePagesEndAtWhatCame() throws {
        let provider = try code("Sources/Providers/SubsonicProvider.swift")
        #expect(try function("wholeSongCatalog", in: provider).contains(".received < pageSize"),
                "the whole load ends at a page that lost an entry")
        #expect(try function("songCatalogAddingNew", in: provider).contains(".received < pageSize"),
                "the new albums end at a page that lost an entry")
    }
}
#endif
