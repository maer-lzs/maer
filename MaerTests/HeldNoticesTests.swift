// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Every line of the notices names the title it is about. Those of
/// Audiobookshelf are the person's who was signed in there; nobody else reads
/// them, and they are back with that person.
extension SignOutSuites {
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles)
struct HeldNoticesTests {
    private typealias SignIn = SyncQueueSignInTests

    @MainActor
    private final class Stock {
        let folder: OwnFolder
        let notices: PlaybackNotices
        let held: HeldHistory

        /// `rests`: the lines follow the account of the sync, as in the app.
        init(after former: Stock? = nil, rests: Bool = false) throws {
            let folder = try former?.folder ?? OwnFolder()
            let ablage = Ablage(directory: folder.url), database = folder.database()
            let notices = PlaybackNotices(ablage: ablage, shelf: rests ? RestingShelf(directory: folder.url.appendingPathComponent("rest")) : nil,
                                          identity: { nil })
            self.folder = folder
            self.notices = notices
            held = HeldHistory(history: ListenHistory(database: database, identity: { nil }), log: PodcastListenLog(database: database, identity: { nil }),
                               notices: notices, ablage: ablage)
        }

        var said: [String] { notices.log.map { $0.title ?? "none" } }
    }

    private func signsIn(_ user: String?, _ server: LoopbackServer, _ device: SignIn.Device) async throws {
        server.reply(SignIn.answers(user))
        try await device.signIn(at: server)
    }

    /// Anna is signed in, and lines of everything were said.
    private func annasDevice(_ stock: Stock) async throws -> (server: LoopbackServer, device: SignIn.Device) {
        let server = try await LoopbackServer.start(SignIn.answers(SignIn.anna))
        let device = SignIn.Device(at: server, user: SignIn.anna, heldHistory: stock.held)
        stock.notices.show(.saved, title: "book", itemId: "li_book")
        stock.notices.show(.bookmarkRefused, title: "bookmark", itemId: "li_book")
        stock.notices.show(.loadFailed(.server), title: "episode", itemId: "abspod:show:one")
        stock.notices.show(.saved, title: "song", itemId: "sub:song:1")
        stock.notices.show(.streamFailed, title: "station", itemId: "radio:one")
        stock.notices.show(.saved, title: "feed", itemId: "rss:feed:one")
        // Said by a build that noted no title's id.
        stock.notices.show(.saved, title: "old")
        stock.notices.show(.offline, title: nil)
        try #require(stock.said.count == 8, "the precondition: \(stock.said)")
        return (server, device)
    }

    @Test("the next person reads no title of the one before; music, radio and feeds stay; the one before finds every line again, across a restart")
    func whatWasSaidOfTheirTitlesIsTheirs() async throws {
        let search = ABSSignInSwitchTests.Stand(), stock = try Stock()
        defer { search.restore(); stock.folder.remove() }
        let (server, device) = try await annasDevice(stock)
        defer { server.stop() }
        let all = stock.said
        try await signsIn(SignIn.ben, server, device)
        #expect(stock.said == ["song", "station", "feed", "none"], "Ben reads \(stock.said)")
        stock.notices.show(.saved, title: "bens", itemId: "li_ben")
        await stock.notices.awaitPendingSave()

        let later = try Stock(after: stock)
        #expect(later.said == ["song", "station", "feed", "none", "bens"], "after a restart Ben reads \(later.said)")
        let next = SignIn.Device(at: server, user: SignIn.ben, heldHistory: later.held)
        try await signsIn(SignIn.anna, server, next)
        #expect(later.said == all, "Anna's lines did not come back as they were: \(later.said)")
    }

    @Test("the account of the sync changes first and Audiobookshelf after it: each person reads their own lines")
    func theSyncChangesFirst() async throws {
        let search = ABSSignInSwitchTests.Stand(), stock = try Stock(rests: true)
        defer { search.restore(); stock.folder.remove() }
        func follow(_ owner: String) { #expect(stock.notices.follow(owner: owner), "the lines do not follow") }
        follow("account-a")
        let (server, device) = try await annasDevice(stock)
        defer { server.stop() }
        let all = stock.said
        follow("account-b")
        try #require(stock.said.isEmpty, "the precondition: Anna's lines rest with the account")
        try await signsIn(SignIn.ben, server, device)
        follow("account-a")
        #expect(stock.said == ["song", "station", "feed", "none"], "Ben reads \(stock.said)")
        stock.notices.show(.saved, title: "bens", itemId: "li_ben")
        try await signsIn(SignIn.anna, server, device)
        #expect(stock.said == all, "Anna reads \(stock.said)")
        try await signsIn(SignIn.ben, server, device)
        #expect(stock.said == ["song", "station", "feed", "none", "bens"], "Ben reads \(stock.said)")
    }

    @Test("one person who signs in again keeps every line")
    func onePersonKeepsEveryLine() async throws {
        let search = ABSSignInSwitchTests.Stand(), stock = try Stock()
        defer { search.restore(); stock.folder.remove() }
        let (server, device) = try await annasDevice(stock)
        defer { server.stop() }
        let all = stock.said
        try await signsIn(SignIn.anna, server, device)
        await device.auth.learnUser()
        #expect(stock.said == all)
    }

    @Test("two hundred lines of the next person push none of the one before out")
    func aFullLogOfTheNextPersonTakesNothing() async throws {
        let search = ABSSignInSwitchTests.Stand(), stock = try Stock()
        defer { search.restore(); stock.folder.remove() }
        let (server, device) = try await annasDevice(stock)
        defer { server.stop() }
        try await signsIn(SignIn.ben, server, device)
        for number in 0..<NoticeLogEntry.limit { stock.notices.show(.saved, title: "b\(number)", itemId: "li_ben") }
        #expect(stock.said.count == NoticeLogEntry.limit)
        try await signsIn(SignIn.anna, server, device)
        #expect(stock.said.contains("book") && stock.said.contains("episode"), "Anna's lines are gone")
        #expect(!stock.said.contains { $0.hasPrefix("b0") }, "Anna reads Ben's")
    }

    @Test("a document that does not read at the change: its lines are of the one before once it does")
    func anUnreadDocumentIsTakenLater() async throws {
        let search = ABSSignInSwitchTests.Stand(), stock = try Stock()
        defer { search.restore(); stock.folder.remove() }
        let (server, _) = try await annasDevice(stock)
        defer { server.stop() }
        await stock.notices.awaitPendingSave()
        let file = stock.folder.file(PlaybackNotices.documentName).path
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file)
        let later = try Stock(after: stock)
        let device = SignIn.Device(at: server, user: SignIn.anna, heldHistory: later.held)
        try #require(later.said.isEmpty, "the precondition: the document does not read")
        try await signsIn(SignIn.ben, server, device)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file)
        later.notices.show(.saved, title: "bens", itemId: "li_ben")
        #expect(later.said == ["song", "station", "feed", "none", "bens"], "Ben reads \(later.said)")
    }

    @Test("a line of a build before reads as it was, and one of this build names its title")
    func theFormOnTheDisk() throws {
        let old = #"[{"id":"2B0E3D8A-5C1F-4C39-9C52-0B8A5A3A0001","at":1700000000,"kind":"saved","label":"Saved","icon":"checkmark","title":"Old"}]"#
        let lines = try JSONDecoder().decode(NoticeLogLines.self, from: Data(old.utf8)).lines
        #expect(lines.map(\.title) == ["Old"] && lines.first?.itemId == nil && lines.first?.heldFor == nil)
    }

    @Test("the player's notices and the bookmarks a server refused name their title's id", .heldTrack)
    func everyLineNamesItsTitle() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let notices = PlaybackNotices(ablage: Ablage(directory: folder.url))
        notices.bookmarksRefused([(itemId: "li_book", title: "Book")])
        #expect(notices.log.map(\.itemId) == ["li_book"])
    }
}
}
#endif
