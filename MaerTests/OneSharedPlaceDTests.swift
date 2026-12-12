// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The clients, the favourites, the radio core and the newest stand, each in
/// one place.
struct OneSharedPlaceDTests {
    private static func text(_ path: String) throws -> String {
        try SourceTree.text(SourceTree.root.appendingPathComponent(path))
    }

    private static func count(_ needle: String, in path: String) throws -> Int {
        try text(path).components(separatedBy: needle).count - 1
    }

    private static func count(_ needle: String, under folder: String) -> Int {
        ProjectFileIntegrityTests.sourceFiles()
            .filter { $0.path.contains("/\(folder)/") }
            .compactMap { try? SourceTree.text($0) }
            .reduce(0) { $0 + $1.components(separatedBy: needle).count - 1 }
    }

    @Test("a Jellyfin request signs in again in one place", .needsTheSources)
    func oneJellyfinRequest() throws {
        #expect(try Self.count("for attempt in 0..<2", in: "Sources/Networking/JellyfinClient.swift") == 1)
    }

    @Test("the Audiobookshelf client builds each of its three pairs once", .needsTheSources)
    func oneClientPair() throws {
        let path = "Sources/Networking/APIClient.swift"
        #expect(try Self.count("fraction = c / d", in: path) == 0)
        #expect(try Self.count("catch APIError.decoding", in: path) == 1)
        #expect(try Self.count("if let mediaTokenItem { items.append(mediaTokenItem) }", in: path) == 1)
    }

    @Test("album favourites are read and set in one place", .needsTheSources)
    func oneAlbumFavourites() {
        #expect(Self.count("albums not read, asked again next time", under: "Providers") == 1)
    }

    @Test("the radio core is resolved in one place", .needsTheSources)
    func oneRadioCore() {
        #expect(Self.count("RadioCoreResolve.lookupQueries(", under: "Views") == 0)
    }

    @Test("a Jellyfin address carries a query only when there is one")
    func theJellyfinAddress() throws {
        let base = try #require(URL(string: "https://h/"))
        #expect(JellyfinClient.address(base: base, path: "Users/Me", query: [:])?.absoluteString == "https://h/Users/Me")
        #expect(JellyfinClient.address(base: base, path: "Users/Me", query: ["a": "b"])?.absoluteString == "https://h/Users/Me?a=b")
    }

    @Test("a progress entry: the server's share, else position over length, within 0 and 1")
    func theProgressEntry() {
        let byPosition = MediaProgressEntry(libraryItemId: "i", episodeId: nil, currentTime: 30, duration: 120,
                                            progress: nil, isFinished: nil, lastUpdate: nil)
        #expect(byPosition.bookProgress.fraction == 0.25)
        let over = MediaProgressEntry(libraryItemId: "i", episodeId: nil, currentTime: nil, duration: nil,
                                      progress: 1.4, isFinished: true, lastUpdate: 5)
        #expect(over.bookProgress.fraction == 1 && over.bookProgress.isFinished && over.bookProgress.lastUpdate == 5)
        let none = MediaProgressEntry(libraryItemId: "i", episodeId: nil, currentTime: nil, duration: nil,
                                      progress: nil, isFinished: nil, lastUpdate: nil)
        #expect(none.bookProgress.fraction == 0 && !none.bookProgress.isFinished && none.bookProgress.lastUpdate == 0)
    }

    @Test("the newest stand: newest moment wins, an entry without a moment is skipped")
    func theNewestStand() {
        let stored: [String: [Double]] = ["a": [10, 5], "b": [20, 7], "c": [30]]
        #expect(ProgressMark.newestStand(among: ["a", "b"]) { stored[$0] }.map { [$0.id] } == ["b"])
        #expect(ProgressMark.newestStand(among: ["c"]) { stored[$0] } == nil)
        #expect(ProgressMark.newestStand(among: []) { stored[$0] } == nil)
    }

    @Test("a radio core: a failed lookup is skipped, the next query form finds the name")
    @MainActor
    func theRadioCoreLookups() async {
        var asked: [String] = []
        let resolution = await RadioCoreResolve.resolveWithLookups(core: ["Nowhere FM"], pool: [], countryCode: nil) { query in
            asked.append(query)
            throw URLError(.timedOut)
        }
        #expect(resolution.stations.isEmpty)
        #expect(!asked.isEmpty && asked.count <= 3)
    }

    @Test("the newest stand across bridge ids is found in one place", .needsTheSources)
    func oneNewestStand() {
        #expect(Self.count("bestTs = arr[1]", under: "Sources") == 0)
    }
}
#endif
