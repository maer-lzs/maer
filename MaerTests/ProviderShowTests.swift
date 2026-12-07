// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Package 6, points 18 to 27: providers that show what is not so or say
/// nothing, and the access and cost of what a feed names.
@Suite(.serialized)
struct ProviderShowTests {
    private func source(_ path: String) throws -> String {
        try FetchAnswerTests.squeezedSource(path)
    }

    private func body(_ path: String, after head: String, length: Int = 1500) throws -> Substring {
        let text = try source(path)
        let start = try #require(text.range(of: head), "\(head) is gone, the witness measures nothing")
        return text[start.upperBound...].prefix(length)
    }

    @Test("point 18: a change of server or account empties the music sources' memories", .needsTheSources)
    func aChangeOfServerEmptiesTheMemories() throws {
        let subsonic = try body("Sources/Providers/SubsonicProvider.swift", after: "func reloadConfig() {")
        for reset in ["starredAlbumIds = nil", "songsByItemId = [:]", "playCountsByItemId = [:]",
                      "playlistMosaicCache = [:]", "playlistArtistCache = [:]"] {
            #expect(subsonic.contains(reset), "the Subsonic memory survives a change of server: \(reset)")
        }
        let jellyfin = try body("Sources/Providers/JellyfinProvider.swift", after: "func reloadConfig() {")
        for reset in ["favoriteAlbumIds = nil", "songsByItemId = [:]", "playCountsByItemId = [:]", "playlistMosaicCache = [:]"] {
            #expect(jellyfin.contains(reset), "the Jellyfin memory survives a change of server: \(reset)")
        }
    }

    @Test("point 19: a failed fetch of the favorites is no empty set", .needsTheSources)
    func aFailedFavoritesFetchIsNoEmptySet() throws {
        #expect(!(try source("Sources/Providers/SubsonicProvider.swift")).contains("Set((try? await client.starredAlbums("),
                "a failed fetch of the starred albums counts as none starred")
        #expect(!(try source("Sources/Providers/JellyfinProvider.swift")).contains("Set((try? await client.favoriteAlbums("),
                "a failed fetch of the favorite albums counts as none")
    }

    @Test("point 20: a source that failed keeps its last stands in the union's progress")
    func aFailedSourceKeepsItsStands() {
        let a = ["sub:1": BookProgress(fraction: 0.2, isFinished: false, lastUpdate: 1)]
        let b = ["jf:2": BookProgress(fraction: 0.6, isFinished: false, lastUpdate: 1)]
        let merged = MusicUnion.progress(answers: ["sub": a], failed: ["jf"], last: ["sub": a, "jf": b])
        #expect(merged["sub:1"] != nil)
        #expect(merged["jf:2"] != nil, "the stands of the source that failed vanished for this pass")
    }

    @Test("point 20: the union asks the rule and says a failed source's stands are not known", .needsTheSources)
    func theUnionAsksTheProgressRule() throws {
        let union = try source("Sources/Providers/MusicUnion.swift")
        #expect(union.contains("Self.progress(answers:") && union.contains("func progressKnown(itemId:"),
                "the union's progress is the answer of the sources that answered")
    }

    @Test("point 21: a file of endless length gives a finite chapter end")
    func anEndlessFileGivesAFiniteEnd() {
        #expect(LocalLibrary.chapterEnd(start: 10, duration: 50) == 60)
        #expect(LocalLibrary.chapterEnd(start: 10, duration: .infinity).isFinite, "an endless file gives an endless chapter")
        #expect(LocalLibrary.chapterEnd(start: 10, duration: .nan).isFinite)
    }

    @Test("point 21: the local library takes the chapter end by the rule", .needsTheSources)
    func theLibraryAsksTheChapterRule() throws {
        #expect(try source("Sources/Providers/LocalLibrary.swift").contains("Self.chapterEnd(start:"),
                "the chapter end adds a length that may be endless")
    }

    @Test("point 22: a length or a time mark that is endless or no number is none")
    func anEndlessNumberIsNone() {
        #expect(FreeCatalog.seconds("1:30") == 90)
        #expect(FreeCatalog.seconds("inf") == nil, "an endless track length is taken")
        #expect(FreeCatalog.seconds("nan") == nil)
        #expect(PodcastTranscript.timestamp("00:01:02.5") == 62.5)
        #expect(PodcastTranscript.timestamp("00:00:inf") == nil, "an endless time mark is taken")
        #expect(PodcastTranscript.timestamp("nan") == nil)
    }

    @Test("point 23: an expired dead mark does not keep an item from being marked dead again")
    func anExpiredMarkMarksAgain() throws {
        let suite = "dead-items-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        DeadCatalogItems.note(.dead, for: "archive:gone", now: start, defaults: defaults)
        let later = start.addingTimeInterval((DeadCatalogItems.ttlDays + 1) * 86_400)
        #expect(!DeadCatalogItems.isDead("archive:gone", now: later, defaults: defaults), "the precondition: the mark expired")
        DeadCatalogItems.note(.dead, for: "archive:gone", now: later, defaults: defaults)
        #expect(DeadCatalogItems.isDead("archive:gone", now: later, defaults: defaults),
                "an expired mark kept the item from being marked dead again")
    }

    @Test("point 24: a refresh that did not get its answers keeps the list it holds and stamps nothing")
    func aFailedRefreshKeepsTheList() {
        #expect(PodcastRecommendationsStore.lands(failedQueries: 0, held: 12, sameRound: true) == (true, true))
        #expect(PodcastRecommendationsStore.lands(failedQueries: 0, held: 0, sameRound: true) == (true, true))
        let failed = PodcastRecommendationsStore.lands(failedQueries: 2, held: 12, sameRound: true)
        #expect(failed.take == false && failed.stamp == false, "a thin pool replaced a good list for six hours")
        let moved = PodcastRecommendationsStore.lands(failedQueries: 0, held: 12, sameRound: false)
        #expect(moved.take == false && moved.stamp == false, "a change of language during the run was written over")
    }

    @Test("point 24: the refresh counts its failed questions and asks the rule", .needsTheSources)
    func theRefreshAsksTheRule() throws {
        let store = try source("Sources/Providers/PodcastRecommendationsStore.swift")
        #expect(store.contains("Self.lands(failedQueries:"), "the refresh takes any pool and stamps it fresh")
    }

    @Test("point 25: charts whose every storefront failed are a failure, not an empty list")
    func failedChartsThrow() {
        #expect(DirectoryCharts.failed(answered: 0, asked: 3), "every storefront failed and the charts are empty")
        #expect(!DirectoryCharts.failed(answered: 1, asked: 3))
        #expect(!DirectoryCharts.failed(answered: 0, asked: 0))
    }

    @Test("point 25: the charts ask the rule", .needsTheSources)
    func theChartsAskTheRule() throws {
        #expect(try source("Sources/Providers/PodcastDirectory.swift").contains("DirectoryCharts.failed("),
                "the charts answer an empty list when every storefront failed")
    }

    @Test("point 26: a redirect to another origin leaves the feed's access behind")
    func aRedirectToAnotherOriginDropsTheAccess() throws {
        var request = URLRequest(url: try #require(URL(string: "https://cdn.example/feed.xml")))
        request.setValue("Basic c2VjcmV0", forHTTPHeaderField: "Authorization")
        let away = ServerHeaderRule.redirected(request, from: URL(string: "https://feeds.example/private.xml"), entries: [])
        #expect(away.value(forHTTPHeaderField: "Authorization") == nil, "the access goes to another origin")
        var home = URLRequest(url: try #require(URL(string: "https://feeds.example/moved.xml")))
        home.setValue("Basic c2VjcmV0", forHTTPHeaderField: "Authorization")
        let same = ServerHeaderRule.redirected(home, from: URL(string: "https://feeds.example/private.xml"), entries: [])
        #expect(same.value(forHTTPHeaderField: "Authorization") != nil, "the access stays on its own origin")
    }

    /// Point 26, the decision on it, measured at the wire: the session drops
    /// `Authorization` at every redirect, its own origin too (measured with
    /// local servers), so a private feed that redirects on its own server
    /// arrived there without its access. It comes back on the same origin,
    /// as on Android, and never goes to another.
    @Test("point 26: at the wire, a redirect on the feed's own origin carries its access once, to another port none")
    @MainActor
    func theAccessFollowsOnlyItsOwnOrigin() async throws {
        let origin = try HeaderRedirectMeasureTests.RecordingHost(body: Data("<rss/>".utf8), contentType: "application/rss+xml")
        let other = try HeaderRedirectMeasureTests.RecordingHost(body: Data("<rss/>".utf8), contentType: "application/rss+xml")
        try await origin.start()
        try await other.start()
        defer { origin.stop(); other.stop() }
        let value = "Basic cHJvYmU6cHJvYmU="
        for (tag, finalURL, host) in [("home", "http://127.0.0.1:\(origin.port)/final-home.xml", origin),
                                      ("away", "http://127.0.0.1:\(other.port)/final-away.xml", other)] {
            origin.redirect(to: try #require(URL(string: finalURL)))
            var request = URLRequest(url: try #require(URL(string: "http://127.0.0.1:\(origin.port)/start-\(tag)")))
            request.setValue(value, forHTTPHeaderField: "Authorization")
            // bearable, because the measured fact is the head the host recorded, not the answer
            _ = try? await RequestRetryPolicy.fetch(request, once: true)
            let finals = host.recorded.filter { $0.contains("/final-\(tag).xml") }
            try #require(!finals.isEmpty, "the redirect target was asked: \(tag)")
            let carried = finals.map { $0.components(separatedBy: "authorization: \(value.lowercased())").count - 1 }
            if tag == "home" {
                #expect(carried.allSatisfy { $0 == 1 }, "the feed's own origin lost its access at the redirect: \(carried)")
            } else {
                #expect(carried.allSatisfy { $0 == 0 }, "another origin got the feed's access: \(carried)")
            }
        }
    }

    @Test("point 27: a transcript is fetched only over https and read only up to its limit")
    func aTranscriptIsFetchedOnlyWhereItMay() throws {
        #expect(PodcastTranscript.fetchable(try #require(URL(string: "https://cdn.example/t.vtt"))))
        #expect(!PodcastTranscript.fetchable(try #require(URL(string: "file:///etc/hosts"))), "a feed names a file of the device")
        #expect(!PodcastTranscript.fetchable(try #require(URL(string: "http://cdn.example/t.vtt"))), "a transcript goes in clear")
        #expect(PodcastTranscript.accepts(byteCount: 200_000))
        #expect(!PodcastTranscript.accepts(byteCount: 50_000_000), "a transcript of any size is read whole")
    }

    @Test("point 27: the transcript asks both rules and the directory follows no foreign redirect", .needsTheSources)
    func theTranscriptAndTheDirectoryAskTheirRules() throws {
        let transcript = try source("Sources/Providers/PodcastTranscript.swift")
        #expect(transcript.contains("Self.fetchable(") || transcript.contains("PodcastTranscript.fetchable("),
                "the transcript fetches any address")
        #expect(transcript.contains("accepts(byteCount:"), "the transcript reads any size")
        let fetches = try String(contentsOf: SourceTree.root.appendingPathComponent("Sources/Providers/PodcastDirectory.swift"),
                                 encoding: .utf8)
            .components(separatedBy: "\n").filter { $0.contains("RequestRetryPolicy.fetch(") }
        #expect(!fetches.isEmpty, "the directory no longer fetches, the witness measures nothing")
        let free = fetches.filter { !$0.contains("redirects:") }
        #expect(free.isEmpty, "the directory follows every redirect: \(free.count) places")
    }
}
#endif
