// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A mark is the person's newer word about a title: a place that waited for
/// the server from before it does not go out over it, and one heard after
/// it does.
@MainActor
@Suite(.serialized, .ownStores)
struct MarkOverQueuedStandTests {
    private static func queue(_ id: String, waits place: Double, atMs: Double) async -> SyncQueue {
        let queue = SyncQueue(storage: RewindStartTests.Waiting(), defaults: AppStorageKeys.store)
        await queue.enqueue(itemId: id, currentTime: place, duration: 600, isFinished: false, atMs: atMs)
        return queue
    }

    nonisolated enum Answer: CaseIterable, Sendable { case lands, waits, isRefused }

    @Test("a mark of a server episode takes the older place out of the queue, unless the server refuses it",
          .timeLimit(.minutes(1)), arguments: Answer.allCases, [true, false])
    func anEpisodesMark(_ answer: Answer, clockAhead: Bool) async throws {
        let server = try await PodcastServerStandIn.start(shows: ["marked"])
        defer { server.stop() }
        let provider = server.provider()
        await provider.refresh()
        let id = PodcastServerStandIn.episode(1, of: "marked")
        let item = try #require(provider.libraryItem(forEpisodeId: id), "the precondition: the episode was read")
        let queue = await Self.queue(id, waits: 300, atMs: RestoreAsksFirstTests.ago(clockAhead ? -5 : 5))
        provider.standQueue = { queue }
        if answer != .lands { server.change { $0.failing = [.write]; $0.refusal = answer == .waits ? 500 : 400 } }
        await provider.setPlayed(item, false)
        #expect((queue.pendingUpdate(itemId: id) == nil) == (answer != .isRefused))
    }

    @Test("a place heard while the mark is on its way stays queued", .timeLimit(.minutes(1)))
    func aLaterPlaceStays() async throws {
        let server = try await PodcastServerStandIn.start(shows: ["later"])
        defer { server.stop() }
        let provider = server.provider()
        await provider.refresh()
        let id = PodcastServerStandIn.episode(1, of: "later")
        let item = try #require(provider.libraryItem(forEpisodeId: id), "the precondition: the episode was read")
        let queue = await Self.queue(id, waits: 200, atMs: RestoreAsksFirstTests.ago(5))
        provider.standQueue = { queue }
        server.server.reply { _ in
            var late = LoopbackServer.Answer.json("{}")
            late.delay = .seconds(2)
            return .answer(late)
        }
        let mark = Task { await provider.setPlayed(item, false) }
        try #require(await eventually("the mark is on its way") { server.server.requests.contains { $0.method == "PATCH" } })
        await queue.enqueue(itemId: id, currentTime: 300, duration: 600, isFinished: false)
        await mark.value
        #expect(queue.pendingUpdate(itemId: id)?.currentTime == 300)
    }

    // MARK: The account changes while the mark is on its way

    private static let episode = "abspod:show:left"

    /// A server with no shows whose answer to a write comes after a second.
    private nonisolated static func answers(_ write: LoopbackServer.Answer) -> @Sendable (LoopbackServer.Request) -> LoopbackServer.Reply {
        var late = write
        late.delay = .seconds(1)
        let answer = late
        return { request in
            if request.method == "PATCH" { return .answer(answer) }
            return .answer(request.path == "/api/me" ? .json(#"{"mediaProgress":[]}"#) : .status(404))
        }
    }

    /// A device where Anna is signed in, with the source of its podcasts.
    @MainActor
    private struct Device {
        let server: LoopbackServer
        let client: APIClient
        let provider: ABSPodcastProvider
        var address: String { server.url().absoluteString }
        var queued: [String: Bool] { AppStorageKeys.dictionary(AppStorageKeys.absPendingPlayedWrites) as? [String: Bool] ?? [:] }

        init(at server: LoopbackServer) {
            self.server = server
            client = APIClient(baseURL: server.url(), token: "token-anna")
            provider = ABSPodcastProvider.witness(client: client)
            let queue = SyncQueue(storage: RewindStartTests.Waiting(), defaults: AppStorageKeys.store)
            provider.standQueue = { queue }
            AppStorageKeys.set(ABSServerScope.identity(of: server.url().absoluteString), for: AppStorageKeys.absSignedInServer)
            AppStorageKeys.set("anna", for: AppStorageKeys.absSignedInUser)
        }

        /// What a sign-out or the next sign-in notes of the one who leaves.
        func noteAnna(answered: Bool) {
            LeftAccounts(defaults: AppStorageKeys.store)
                .note(.init(id: "anna"), server: address, change: AppStorageKeys.absAccountChanges(at: address), takesMarks: true, answered: answered)
        }

        /// Another sign-in holds; nil while nobody knows whose it is.
        func signIn(_ user: String?) {
            AppStorageKeys.set(user, for: AppStorageKeys.absSignedInUser)
            AppStorageKeys.set(user == nil ? true : nil, for: AppStorageKeys.absUserUnanswered)
            AppStorageKeys.noteABSAccountChange(at: address)
            client.updateToken(Secret("token-\(user ?? "open")"))
        }

        func mark() async { await provider.setPlayed(LibraryItem(id: MarkOverQueuedStandTests.episode, media: nil, addedAt: nil), true) }

        func sent(as user: String) -> Int {
            server.requests.filter { $0.method == "PATCH" && $0.header("Authorization") == "Bearer token-\(user)" }.count
        }
    }

    nonisolated enum Next: CaseIterable, Sendable { case another, anotherWithoutANote, notKnownYet, signedOut }

    @Test("a mark whose request ends after its person left waits for them: not in the queue of the next one, not sent for them, and sent once they are back",
          .timeLimit(.minutes(1)), arguments: Next.allCases)
    func aMarkUnderWayWaitsForItsPerson(_ next: Next) async throws {
        let server = try await LoopbackServer.start(Self.answers(.status(500)))
        defer { server.stop() }
        let device = Device(at: server)
        let mark = Task { await device.mark() }
        try #require(await eventually("the mark is on its way") { device.sent(as: "anna") > 0 })
        if next != .anotherWithoutANote { device.noteAnna(answered: next == .another) }
        switch next {
        case .another, .anotherWithoutANote: device.signIn("ben")
        case .notKnownYet: device.signIn(nil)
        case .signedOut: device.client.clearToken()
        }
        if next != .notKnownYet { device.provider.forgetServerSets() }
        await mark.value
        #expect(device.queued.isEmpty, "the mark lies in the queue of the next one")
        server.reply(Self.answers(.json("{}")))
        if next == .notKnownYet || next == .signedOut { device.signIn("ben") }
        await device.provider.flushPendingPlayedWrites()
        #expect(device.sent(as: "ben") == 0, "the mark went to another person")
        let before = device.sent(as: "anna")
        device.signIn("anna")
        await device.provider.flushPendingPlayedWrites()
        #expect(device.sent(as: "anna") == before + 1, "the mark is lost for the one who made it")
    }

    @Test("the same person signs in again while their mark is on its way, a sign-out between or not: it waits in the queue and goes out",
          .timeLimit(.minutes(1)), arguments: [true, false])
    func aMarkOfTheSamePersonGoesOn(afterASignOut: Bool) async throws {
        let server = try await LoopbackServer.start(Self.answers(.status(500)))
        defer { server.stop() }
        let device = Device(at: server)
        let mark = Task { await device.mark() }
        try #require(await eventually("the mark is on its way") { device.sent(as: "anna") > 0 })
        if afterASignOut {
            device.noteAnna(answered: false)
            device.provider.forgetServerSets()
        }
        device.client.updateToken("token-again")
        await mark.value
        #expect(device.queued == [Self.episode: true])
        server.reply(Self.answers(.json("{}")))
        await device.provider.flushPendingPlayedWrites()
        #expect(device.sent(as: "again") == 1)
    }

    @Test("a mark that lands after another person signed in leaves theirs in the queue, one set just now and one out of the queue",
          .timeLimit(.minutes(1)), arguments: [true, false])
    func aLateMarkLeavesTheNextOnes(outOfTheQueue: Bool) async throws {
        let server = try await LoopbackServer.start(Self.answers(.json("{}")))
        defer { server.stop() }
        let device = Device(at: server)
        if outOfTheQueue { AppStorageKeys.set([Self.episode: true], for: AppStorageKeys.absPendingPlayedWrites) }
        let mark = Task {
            if outOfTheQueue { await device.provider.flushPendingPlayedWrites() } else { await device.mark() }
        }
        try #require(await eventually("the mark is on its way") { device.sent(as: "anna") > 0 })
        device.noteAnna(answered: true)
        device.signIn("ben")
        // The next one marks the same episode and gets no answer.
        AppStorageKeys.set([Self.episode: true], for: AppStorageKeys.absPendingPlayedWrites)
        await mark.value
        #expect(device.queued == [Self.episode: true], "the mark of the next one is gone")
    }

    /// `newer`: the note holds another word about the episode than the one
    /// that landed.
    @Test("marks out of the queue that landed while their person left do not go out again once they are back; what was not sent, or says something else, does",
          .timeLimit(.minutes(1)), arguments: [Next.another, .signedOut], [false, true])
    func aLandedMarkGoesOutOnce(_ next: Next, newer: Bool) async throws {
        let server = try await LoopbackServer.start(Self.answers(.json("{}")))
        defer { server.stop() }
        let device = Device(at: server)
        let both = [Self.episode: true, "abspod:show:second": true]
        AppStorageKeys.set(both, for: AppStorageKeys.absPendingPlayedWrites)
        let pass = Task { await device.provider.flushPendingPlayedWrites() }
        try #require(await eventually("the first mark is on its way") { device.sent(as: "anna") == 1 })
        let first = try #require(server.requests.first { $0.method == "PATCH" }).path.hasSuffix("left") ? Self.episode : "abspod:show:second"
        if newer { AppStorageKeys.set(both.merging([first: false]) { $1 }, for: AppStorageKeys.absPendingPlayedWrites) }
        device.noteAnna(answered: next == .another)
        if next == .another { device.signIn("ben") } else { device.client.clearToken() }
        device.provider.forgetServerSets()
        await pass.value
        #expect(device.sent(as: "anna") == 1, "a mark went out after its person left")

        device.signIn("anna")
        await device.provider.flushPendingPlayedWrites()
        #expect(device.sent(as: "anna") == (newer ? 3 : 2), "the mark that landed goes out again, or one that waits does not")
        #expect(device.queued.isEmpty)
    }
}
#endif
