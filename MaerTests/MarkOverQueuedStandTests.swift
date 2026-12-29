// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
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
            late.delay = .seconds(1)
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

    /// A server with no shows. With `holds` its answer to the first write
    /// comes after a second, so the case acts while that one is on its way;
    /// what the app sends again is answered at once.
    private nonisolated static func answers(_ write: LoopbackServer.Answer, holds: Bool = false) -> @Sendable (LoopbackServer.Request) -> LoopbackServer.Reply {
        var late = write
        late.delay = .seconds(1)
        let first = late, isHeld = Mutex(holds)
        return { request in
            if request.method == "PATCH" {
                let holdsThis = isHeld.withLock { held in
                    defer { held = false }
                    return held
                }
                return .answer(holdsThis ? first : write)
            }
            switch request.path {
            case "/api/me": return .answer(.json(#"{"mediaProgress":[]}"#))
            case "/api/libraries": return .answer(.json(#"{"libraries":[]}"#))
            default: return .answer(.status(404))
            }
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
            AppStorageKeys.absPodcastsEnabledValue = true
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

        /// One pass over the queue, as the app makes it: marks go out only
        /// once the shows of the server are read.
        func pass() async throws {
            await provider.refresh()
            try #require(provider.showsRead, "the precondition: the shows were read")
            await provider.flushPendingPlayedWrites()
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
        let server = try await LoopbackServer.start(Self.answers(.status(500), holds: true))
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
        try await device.pass()
        #expect(device.sent(as: "ben") == 0, "the mark went to another person")
        let before = device.sent(as: "anna")
        device.signIn("anna")
        try await device.pass()
        #expect(device.sent(as: "anna") == before + 1, "the mark is lost for the one who made it")
    }

    @Test("the same person signs in again while their mark is on its way, a sign-out between or not: it waits in the queue and goes out",
          .timeLimit(.minutes(1)), arguments: [true, false])
    func aMarkOfTheSamePersonGoesOn(afterASignOut: Bool) async throws {
        let server = try await LoopbackServer.start(Self.answers(.status(500), holds: true))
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
        try await device.pass()
        #expect(device.sent(as: "again") == 1)
    }

    @Test("a mark that lands after another person signed in leaves theirs in the queue, one set just now and one out of the queue",
          .timeLimit(.minutes(1)), arguments: [true, false])
    func aLateMarkLeavesTheNextOnes(outOfTheQueue: Bool) async throws {
        let server = try await LoopbackServer.start(Self.answers(.json("{}"), holds: true))
        defer { server.stop() }
        let device = Device(at: server)
        if outOfTheQueue { AppStorageKeys.set([Self.episode: true], for: AppStorageKeys.absPendingPlayedWrites) }
        let mark = Task {
            if outOfTheQueue { try await device.pass() } else { await device.mark() }
        }
        try #require(await eventually("the mark is on its way") { device.sent(as: "anna") > 0 })
        device.noteAnna(answered: true)
        device.signIn("ben")
        // The next one marks the same episode and gets no answer.
        AppStorageKeys.set([Self.episode: true], for: AppStorageKeys.absPendingPlayedWrites)
        try await mark.value
        #expect(device.queued == [Self.episode: true], "the mark of the next one is gone")
    }

    @Test("a place sent for the person before does not carry the mark of the next one over a later place of theirs; one sent for the same person does",
          .timeLimit(.minutes(1)), arguments: [true, false])
    func aSentPlaceIsOfItsPerson(another: Bool) async throws {
        let server = try await LoopbackServer.start(Self.answers(.json("{}")))
        defer { server.stop() }
        let device = Device(at: server)
        try await device.provider.updateProgress(itemId: Self.episode, currentTime: 300, duration: 600, isFinished: false)
        if another {
            device.noteAnna(answered: true)
            device.signIn("ben")
            device.provider.forgetServerSets(keepsMarks: true)
        }
        server.reply(Self.answers(.status(500)))
        await device.mark()
        try #require(device.queued == [Self.episode: true], "the precondition: the mark waits")
        // The server holds the same place with a moment after the mark: of
        // another device, or this device's own that came late.
        let after = Int(Date().timeIntervalSince1970 * 1000) + 60_000
        server.reply { request in
            switch request.path {
            case "/api/me":
                .answer(.json(#"{"mediaProgress":[{"libraryItemId":"show","episodeId":"left","currentTime":300,"duration":600,"isFinished":false,"lastUpdate":\#(after)}]}"#))
            case "/api/libraries": .answer(.json(#"{"libraries":[]}"#))
            default: .answer(.json("{}"))
            }
        }
        let before = server.requests.filter { $0.method == "PATCH" }.count
        try await device.pass()
        #expect(server.requests.filter { $0.method == "PATCH" }.count == before + (another ? 0 : 1),
                "the mark went over a later place, or lost to this device's own")
        #expect(device.queued.isEmpty)
    }

    @Test("an end that waits goes over the place this device sent, however late the server dates it, and not over one sent for the person before",
          .timeLimit(.minutes(1)), arguments: [true, false])
    func aWaitingFinishAndTheSentPlace(another: Bool) async throws {
        let server = try await LoopbackServer.start(Self.answers(.json("{}")))
        defer { server.stop() }
        let device = Device(at: server)
        try await device.provider.updateProgress(itemId: Self.episode, currentTime: 300, duration: 600, isFinished: false)
        if another {
            device.noteAnna(answered: true)
            device.signIn("ben")
            device.provider.forgetServerSets(keepsMarks: true)
        }
        let queue = SyncQueue(storage: RewindStartTests.Waiting(), defaults: AppStorageKeys.store)
        await queue.enqueue(itemId: Self.episode, currentTime: 600, duration: 600, isFinished: true)
        try #require(queue.pendingUpdate(itemId: Self.episode)?.isFinished == true, "the precondition: the end waits")
        let after = Int(Date().timeIntervalSince1970 * 1000) + 60_000
        server.reply { request in
            request.path == "/api/me"
                ? .answer(.json(#"{"mediaProgress":[{"libraryItemId":"show","episodeId":"left","currentTime":300,"duration":600,"isFinished":false,"lastUpdate":\#(after)}]}"#))
                : .answer(.json("{}"))
        }
        let before = server.requests.filter { $0.method == "PATCH" }.count
        let provider = device.provider
        await queue.flush { _ in ProgressTarget(key: "abspod", client: provider) }
        #expect(server.requests.filter { $0.method == "PATCH" }.count == before + (another ? 0 : 1),
                "the end went over a later place, or lost to this device's own")
        #expect(queue.pendingUpdate(itemId: Self.episode) == nil)
    }

    /// What the person said about the episode while its mark was on its way.
    nonisolated enum Meanwhile: CaseIterable, Sendable { case nothing, anotherWord, theSameAgain }

    @Test("marks out of the queue that landed while their person left do not go out again once they are back; what was not sent, or was said since, does",
          .timeLimit(.minutes(1)), arguments: [Next.another, .signedOut], Meanwhile.allCases)
    func aLandedMarkGoesOutOnce(_ next: Next, meanwhile: Meanwhile) async throws {
        let server = try await LoopbackServer.start(Self.answers(.json("{}"), holds: true))
        defer { server.stop() }
        let device = Device(at: server)
        let both = [Self.episode: true, "abspod:show:second": true]
        AppStorageKeys.set(both, for: AppStorageKeys.absPendingPlayedWrites)
        let pass = Task { try await device.pass() }
        try #require(await eventually("the first mark is on its way") { device.sent(as: "anna") == 1 })
        let first = try #require(server.requests.first { $0.method == "PATCH" }).path.hasSuffix("left") ? Self.episode : "abspod:show:second"
        switch meanwhile {
        case .nothing: break
        case .anotherWord: AppStorageKeys.set(both.merging([first: false]) { $1 }, for: AppStorageKeys.absPendingPlayedWrites)
        case .theSameAgain:
            let again = ABSPlayedWriteRetry.Moment(at: Date().timeIntervalSince1970 * 1000)
            AppStorageKeys.set([first: again.stored], for: AppStorageKeys.absPendingPlayedMoments)
        }
        device.noteAnna(answered: next == .another)
        if next == .another { device.signIn("ben") } else { device.client.clearToken() }
        device.provider.forgetServerSets()
        try await pass.value
        #expect(device.sent(as: "anna") == 1, "a mark went out after its person left")

        device.signIn("anna")
        try await device.pass()
        #expect(device.sent(as: "anna") == (meanwhile == .nothing ? 2 : 3), "the mark that landed goes out again, or one that waits does not")
        #expect(device.queued.isEmpty)
    }
}
#endif
