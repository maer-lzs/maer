// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Code that stood twice or more now stands in one place; the copies are
/// counted by their spelling.
struct OneSharedPlaceATests {
    private static func text(_ path: String) throws -> String {
        try SourceTree.text(SourceTree.root.appendingPathComponent(path))
    }

    private static func count(_ needle: String, under folder: String) -> Int {
        ProjectFileIntegrityTests.sourceFiles()
            .filter { $0.path.contains("/\(folder)/") }
            .compactMap { try? SourceTree.text($0) }
            .reduce(0) { $0 + $1.components(separatedBy: needle).count - 1 }
    }

    @Test("a playlist maps to an entry in one place", .needsTheSources)
    func onePlaylistMapping() throws {
        #expect(!(try Self.text("Sources/Views/Music/MusicBrowseViews.swift").contains("static func item(for playlist")))
    }

    @Test("the key of a playback rate is spelled once", .needsTheSources)
    func onePlaybackRateKey() {
        #expect(Self.count("\"playbackRate.", under: "Sources") == 1)
    }

    @Test("a cancellation is asked in one place", .needsTheSources)
    func oneCancellationQuestion() {
        #expect(Self.count("SubsonicClient.isCancellation", under: "Sources") + Self.count("func isCancellation(", under: "Sources") == 0)
    }

    @Test("the columns of a cover grid stand once", .needsTheSources)
    func oneCoverColumns() {
        #expect(Self.count("GridItem(.adaptive(minimum: 108), spacing: 16)", under: "Sources") == 1)
    }

    @Test("the tile ground samples its pixels in one context", .needsTheSources)
    func oneSampleContext() throws {
        #expect(try Self.text("Sources/Views/Radio/RadioTileGround.swift").components(separatedBy: "CGContext(").count - 1 == 1)
    }

    @Test("the gpodder report line is built once, beside the report", .needsTheSources)
    func oneReportLine() throws {
        #expect(!(try Self.text("Sources/Views/GPodderSettingsView.swift").contains("positions received")))
    }

    @Test("the user and password line is built and split in one place", .needsTheSources)
    func oneCredentialLine() throws {
        let feed = try Self.text("Sources/Networking/PodcastFeedAuth.swift")
        let pinchflat = try Self.text("Sources/Networking/PinchflatClient.swift")
        #expect((feed + pinchflat).components(separatedBy: "firstIndex(of: \"\\n\")").count - 1 == 0)
        #expect(Self.count("\"\\(user)\\n\\(password)\"", under: "Sources") == 0)
    }

    @Test("values are ranked by one comparator", .needsTheSources)
    func oneRanking() {
        let spellings = ["$0.value == $1.value ? $0.key < $1.key : $0.value > $1.value",
                         "$0.value != $1.value ? $0.value > $1.value : $0.key < $1.key",
                         "lhs.value != rhs.value ? lhs.value > rhs.value : lhs.key < rhs.key"]
        #expect(spellings.reduce(0) { $0 + Self.count($1, under: "Models") } == 0)
    }

    @Test("the three round robins forward to one merge", .needsTheSources)
    func oneRoundRobin() throws {
        let forwards = try ["Sources/Models/BrowseMix.swift", "Sources/Models/HomeSections.swift", "Sources/Models/FreeCatalog.swift"]
            .map { try Self.text($0).contains("RoundRobin.merge(") }
        #expect(forwards == [true, true, true])
    }

    @Test("the round robin: fair, capped, a key drops what came before")
    func theRoundRobin() {
        #expect(RoundRobin.merge([["a", "b", "c"], ["x"], ["y", "z"]], limit: 5) == ["a", "x", "y", "b", "z"])
        #expect(RoundRobin.merge([["a", "b"]], limit: 0).isEmpty)
        #expect(RoundRobin.merge([["a", "b"], ["a", "c"]], limit: 3, key: { $0 }) == ["a", "b", "c"])
    }

    @Test("ranking: highest value first, a tie by key")
    func theRanking() {
        #expect(RankedKeys.ranked(["b": 2, "a": 2, "c": 5]).map(\.key) == ["c", "a", "b"])
        #expect(RankedKeys.top(["b": 2, "a": 2, "c": 5], limit: 2) == ["c": 5, "a": 2])
        #expect(RankedKeys.top(["a": 1], limit: 3) == ["a": 1])
    }

    @Test("the credential line: split at the first newline")
    func theCredentialLine() {
        #expect(CredentialLine.split("anna\npw\nx").map { [$0.user, $0.password] } == ["anna", "pw\nx"])
        #expect(CredentialLine.split("\npw").map { [$0.user, $0.password] } == ["", "pw"])
        #expect(CredentialLine.split("solo") == nil)
        #expect(CredentialLine.line(user: "a", password: "b") == "a\nb")
    }

    @Test("the gpodder report says its counts, its warning or its error")
    func theReportLines() {
        var counts = GPodderSync.Report()
        counts.addedLocally = 2
        counts.historyPulled = 1
        #expect(counts.countsLine == String(localized: "\(2) added from server") + " · " + String(localized: "\(1) positions received"))
        #expect(GPodderSync.Report().countsLine == String(localized: "Already in sync."))
        var failed = GPodderSync.Report()
        failed.error = "x"
        failed.warning = "w"
        #expect(failed.summaryLine == "x")
        failed.error = nil
        #expect(failed.summaryLine == "w")
    }

    @Test("rotation twins: two premium feeds of one masked identity")
    func theTwinCheck() {
        let a = (id: "1", title: "T", feedURL: "https://example.org/feed?token=a")
        let b = (id: "2", title: "T", feedURL: "https://example.org/feed?token=b")
        let collapse = PodcastIdentity.collapseKey(a.feedURL) == PodcastIdentity.collapseKey(b.feedURL)
        #expect(PodcastPremiumMatch.hasUncollapsedRotationTwins(shows: [a, b], isPremium: { _ in true }) == collapse)
        #expect(!PodcastPremiumMatch.hasUncollapsedRotationTwins(shows: [a], isPremium: { _ in true }))
    }

    @Test("rotation twins are found by one check", .needsTheSources)
    func oneTwinCheck() throws {
        #expect(!(try Self.text("Sources/Providers/PodcastPremiumMatch.swift").contains("var maskedSeen")))
    }
}
#endif
