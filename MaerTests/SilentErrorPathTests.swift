// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The silent error paths: each `try?` in the named files says what failed
/// in a line, or carries its reason at the spot ("bearable, because …"), and
/// each fallback says why it falls back. The counts are what stays in each
/// file. The fallbacks that end in a `catch` are held over the whole tree by
/// `SilentCatchFenceTests` in `tools/fences`.
@MainActor
struct SilentErrorPathTests {
    @Test("a file that cannot take its right ending is played under the old one, and a line says so")
    func aRenameThatFailedSpeaks() throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let file = try own.write(Data("fLaC0000".utf8), to: "track.m4b")
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: own.url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: own.url.path) }
        let since = Date()
        #expect(DownloadManager.repairedAudioURL(file) == file)
        #expect(try AppLogLines.library(since: since, prefix: "DOWNLOADS file kept under its old ending").isEmpty == false)
    }

    // The lines of the renamed file, the start rows and the round name
    // nothing of their case, so a neighbour's line may stand in the log too,
    // and the line of the feed episodes goes to another category: that each
    // fallback writes its own is held by `SurfacePlaceFenceTests` in
    // `tools/fences`.

    @Test("start rows of another shape fall back to none, and a line says so")
    func aSeedOfAnotherShapeSpeaks() async throws {
        let server = try await LoopbackServer.start { _ in .answer(.json(#"{"shelves": "none"}"#)) }
        defer { server.stop() }
        let since = Date()
        let seed = try await APIClient(baseURL: server.url(), token: "token").fetchLibrarySeed(libraryId: "lib")
        #expect(seed.continueListening.isEmpty && seed.recentlyAdded.isEmpty)
        let said = try AppLogLines.library(since: since, prefix: "LIBRARY start rows of another shape")
        #expect(!said.isEmpty)
    }

    @Test("feed episodes of another shape are a failure, never none, and those of the right one are read")
    func feedEpisodesOfAnotherShape() async throws {
        let server = try await LoopbackServer.start { _ in .answer(.json(#"{"podcast": {"episodes": [{"title": "Apple"}]}}"#)) }
        defer { server.stop() }
        let client = APIClient(baseURL: server.url(), token: "token")
        #expect(try await client.fetchFeedEpisodes(rssFeed: "https://feeds.example/a").count == 1)
        server.reply { _ in .answer(.json(#"{"episodes": []}"#)) }
        await #expect(throws: APIError.self) { _ = try await client.fetchFeedEpisodes(rssFeed: "https://feeds.example/a") }
    }

    @Test("a round without a feed key and without a code writes nothing, and a line says so")
    func aRoundWithoutAKeySpeaks() async throws {
        let transport = MaerSyncCarrierTests.FakeTransport()
        let keychain = FeedKeySealingTests.Keychain(code: nil, feed: nil, mine: ["a": FeedKeySealingTests.entry("anna", at: 1000)])
        let (session, runner, defaults, suite) = FeedKeySealingTests.device("dev-bare", transport, keychain)
        defer { defaults.removePersistentDomain(forName: suite) }
        let since = Date()
        runner.start(session: session, by: "witness")
        await session.refresh(by: "witness")
        await runner.settled()
        _ = await runner.noteLocalChange(by: "witness")
        #expect(FeedKeySealingTests.envelopes(transport).isEmpty, "credentials went out unsealed or sealed with nothing")
        let said = try AppLogLines.library(since: since, prefix: "FEEDAUTH round ends")
        #expect(!said.isEmpty)
    }

    @Test("a saved episode is asked for twelve times; one that never appears is said, one that does ends the asking")
    func aSaveThatNeverAppearsSpeaks() async throws {
        var asked = 0, pauses = 0
        let since = Date()
        let never = await PodcastServerSave.awaitedEpisode(pause: { pauses += 1 }) { asked += 1; return nil }
        #expect(never == nil && asked == 12 && pauses == 12)
        let said = try AppLogLines.library(since: since, prefix: "PODCAST server save: the episode did not appear")
        #expect(!said.isEmpty)
        asked = 0
        let found = await PodcastServerSave.awaitedEpisode(pause: {}) { asked += 1; return asked == 3 ? "abspod:s:e" : nil }
        #expect(found == "abspod:s:e" && asked == 3)
    }

    @Test("the lookup of a missing station that failed says its cause")
    func aFailedLookupSpeaks() async throws {
        let since = Date()
        let resolution = await RadioCoreResolve.resolveWithLookups(core: ["Nowhere FM"], pool: [], countryCode: nil) { _ in
            throw NSError(domain: "lookup", code: 482_133)
        }
        #expect(resolution.stations.isEmpty)
        let said = try AppLogLines.library(since: since, prefix: "RADIO lookup of a missing station failed: lookup=482133")
        #expect(!said.isEmpty)
    }
}
#endif
