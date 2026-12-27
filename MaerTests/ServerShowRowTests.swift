// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The seconds of the statistics are of the account of the sync, which two
/// people of one Audiobookshelf can share. The rows name no show that is only
/// the other one's, and nothing of the person's own goes.
@Suite struct ServerShowRowTests {
    @Test("a show of the person's own keeps its row, one that is only another's has none, and before any answer the unknown ones are one row")
    func theRule() {
        func row(_ show: String, _ answered: Set<String>?) -> String? { ServerShowRow.of(show, answered: answered, heardHere: ["abspod:here"]) }
        #expect(row("abspod:mine", ["abspod:mine"]) == "abspod:mine")
        #expect(row("abspod:here", ["abspod:mine"]) == "abspod:here", "a show heard on this device went")
        #expect(row("abspod:theirs", ["abspod:mine"]) == nil)
        #expect(row("abspod:theirs", []) == nil, "an empty answer is one")
        #expect(row("abspod:theirs", nil) == ServerShowRow.unnamed && row("abspod:other", nil) == ServerShowRow.unnamed)
        #expect(row("abspod:here", nil) == "abspod:here")
        #expect(row("rss:feed", nil) == "rss:feed" && row("rss:feed", []) == "rss:feed", "a feed is nobody's alone")
    }

    @Test("the page: the unknown ones sum in one row with a sentence, one that is another's takes no place, and Total stays")
    @MainActor func thePage() {
        let stats = OwnStats.make()
        for (id, seconds) in [("abspod:theirs:1", 9_000), ("abspod:a:1", 600), ("abspod:b:1", 300), ("abspod:mine:1", 500), ("rss:feed:1", 400)] {
            stats.addSeconds(seconds, itemId: id)
        }
        func rows(_ row: @escaping (String) -> String?) -> [String] {
            StatsView.topShows(of: stats, title: { show, _ in show }, row: row).map { "\($0.title) \(Int($0.seconds))" }
        }
        let unknown: (String) -> String? = { ServerShowRow.of($0, answered: nil, heardHere: ["abspod:mine"]) }
        #expect(rows(unknown) == ["\(String(localized: "Podcasts on your server, not named yet")) 9900", "abspod:mine 500", "rss:feed 400"])
        let answered: (String) -> String? = { ServerShowRow.of($0, answered: ["abspod:a"], heardHere: ["abspod:mine"]) }
        #expect(rows(answered) == ["abspod:a 600", "abspod:mine 500", "rss:feed 400"])
        #expect(stats.itemSeconds(matching: ItemNamespace.isPodcastEpisode).values.reduce(0, +) == 10_800, "a second left Total")
    }
}

extension SignOutSuites {
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles)
struct AnsweredShowsTests {
    private typealias SignIn = SyncQueueSignInTests

    @Test("each person's last answer is kept, across a restart and without a network; who never got one has none; an answer in the doubt whose it is counts for nobody")
    func theAnswerIsThePersons() async throws {
        let search = ABSSignInSwitchTests.Stand(), folder = try OwnFolder()
        defer { search.restore(); folder.remove() }
        let server = try await LoopbackServer.start(SignIn.answers(SignIn.anna))
        defer { server.stop() }
        let device = SignIn.Device(at: server, user: SignIn.anna)
        let answered = AnsweredShows(ablage: Ablage(directory: folder.url))
        #expect(answered.shows() == nil, "an answer nobody gave")
        answered.note(["abspod:one:1", "abspod:one:2", "abspod:two:1"])
        #expect(answered.shows() == ["abspod:one", "abspod:two"])

        server.reply(SignIn.answers(SignIn.ben))
        try await device.signIn(at: server)
        #expect(answered.shows() == nil, "Ben has Anna's answer")
        answered.note([])
        #expect(answered.shows() == [], "an empty answer is one")

        server.reply(SignIn.answers(SignIn.anna))
        try await device.signIn(at: server)
        #expect(AnsweredShows(ablage: Ablage(directory: folder.url)).shows() == ["abspod:one", "abspod:two"], "Anna's answer went")
        AppStorageKeys.set(true, for: AppStorageKeys.absUserUnanswered)
        defer { AppStorageKeys.set(nil, for: AppStorageKeys.absUserUnanswered) }
        answered.note(["abspod:three:1"])
        AppStorageKeys.set(nil, for: AppStorageKeys.absUserUnanswered)
        #expect(answered.shows() == ["abspod:one", "abspod:two"], "an answer nobody can name replaced hers")
    }

    @Test("the podcasts of the server hand their answer on")
    func theProviderTellsIt() async throws {
        let search = ABSSignInSwitchTests.Stand(), folder = try OwnFolder()
        defer { search.restore(); folder.remove() }
        let server = try await LoopbackServer.start(SignIn.answers(SignIn.anna))
        defer { server.stop() }
        _ = SignIn.Device(at: server, user: SignIn.anna)
        server.reply { _ in
            .answer(.json(#"{"id":"\#(SignIn.anna)","mediaProgress":[{"libraryItemId":"show","episodeId":"one","currentTime":5,"duration":10}]}"#))
        }
        let answered = AnsweredShows(ablage: Ablage(directory: folder.url))
        let provider = ABSPodcastProvider.witness(client: APIClient(baseURL: server.url(), token: "token"), answered: answered)
        let read = await provider.freshEpisodeProgress()
        try #require(read?.count == 1, "the precondition: the server named one episode")
        #expect(answered.shows() == ["abspod:show"])
    }

    @Test("a document that does not read is no answer, and nothing is written over it")
    func anUnreadDocument() async throws {
        let search = ABSSignInSwitchTests.Stand(), folder = try OwnFolder()
        defer { search.restore(); folder.remove() }
        let server = try await LoopbackServer.start(SignIn.answers(SignIn.anna))
        defer { server.stop() }
        _ = SignIn.Device(at: server, user: SignIn.anna)
        AnsweredShows(ablage: Ablage(directory: folder.url)).note(["abspod:one:1"])
        let file = folder.file(AnsweredShows.documentName).path
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file)
        let later = AnsweredShows(ablage: Ablage(directory: folder.url))
        #expect(later.shows() == nil)
        later.note(["abspod:two:1"])
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file)
        #expect(AnsweredShows(ablage: Ablage(directory: folder.url)).shows() == ["abspod:one"], "the answer that did not read was written over")
    }
}
}
#endif
