// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// One person with a phone, this device and the web page of Audiobookshelf,
/// which sends no claim. A claim of the phone older than the last word of the
/// server this device knows gives no place; every other one does as before.
/// A word of the server that only repeats the place of the claim takes back
/// nothing heard since.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles)
struct ClaimBesideTheServersWordTests {
    private nonisolated static let kinds = ["li_word_", "abspod:show:"]
    private nonisolated static func ago(seconds: Double) -> Double { RestoreAsksFirstTests.ago(seconds / 60) }

    /// A title of ten minutes the server holds at `place`, and its player.
    private func with(_ kind: String, at place: Double, seconds: Double,
                      _ body: (RestoreAsksFirstTests.Server, PlayerViewModel) async throws -> Void) async throws {
        let anna = "8a1f4a0e-6f0c-4b7e-9a55-0c2d3e4f5a6b", id = kind + UUID().uuidString
        AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)
        AppStorageKeys.set("https://abs.example.test", for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set(anna, for: AppStorageKeys.absSignedInUser)
        let folder = try OwnFolder()
        defer { folder.remove() }
        let file = try folder.write(SilentAudio.wav(seconds: 600), to: "word.wav")
        let server = RestoreAsksFirstTests.Server(file: file.path, id: id, position: place, minutesAgo: seconds / 60)
        server.duration = 600
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        model.syncQueue = SyncQueue(storage: RewindStartTests.Waiting(), defaults: AppStorageKeys.store)
        defer {
            model.stop()
            ListeningStore.clearBackup(id)
            ListeningStore.forgetUserDeleted(id)
        }
        try await body(server, model)
    }

    /// The phone says where it stood `seconds` ago by its clock; then play.
    private func plays(_ model: PlayerViewModel, besideThePhoneAt place: Double, seconds: Double, released: Bool = true) async throws {
        let id = try #require(model.item?.id), saidMs = Self.ago(seconds: seconds)
        let claim = PlaybackClaim(deviceId: "phone", itemId: id, t: saidMs, released: released, position: place, person: model.claimant)
        try #require(claim.person != nil, "the precondition: the claim names the person")
        model.foreignClaim = { (claim, saidMs) }
        await model.playWithServerCheck(caller: "witness")
        #expect(model.isPlaying)
    }

    /// Hears a second and pauses: what the server got then.
    private func hearsASecond(_ model: PlayerViewModel) async {
        let began = model.currentTime
        await eventually("a second is heard") { model.currentTime > began + 1.2 }
        model.pause()
        await model.pauseRound?.value // may be nil: with nothing to send the pause has no round
    }

    // MARK: The web page

    /// What this device knows of the place when play is pressed.
    nonisolated enum Known: CaseIterable, Sendable {
        /// The title was opened after it.
        case opened
        /// The title stood here, and the server has named the place since.
        case stood
        /// The title stands at the older place: the start itself asks.
        case notYet
    }

    private nonisolated static let rows: [(known: Known, page: Double)] = [
        (.opened, 50), (.stood, 50), (.notYet, 50), (.opened, 400), (.stood, 400), (.notYet, 400),
    ]

    /// Paused at the phone at 30, heard on at the page, then played here. Up
    /// to two minutes behind a place goes out without a question.
    @Test("a place heard on at the server's own page stays, and the server gets no older one", .needsAudio,
          arguments: kinds, rows)
    func thePlaceOfThePageStays(kind: String, row: (known: Known, page: Double)) async throws {
        try await with(kind, at: 10, seconds: 1_800) { server, model in
            @MainActor func heardOnThePage() {
                server.position = row.page
                server.lastUpdate = Self.ago(seconds: 60)
            }
            if row.known == .opened { heardOnThePage() }
            await model.load(item: try await server.fetchItemDetail(itemId: server.id))
            if row.known != .opened { heardOnThePage() }
            if row.known == .stood { await model.reconcileWithServer() }
            try #require(abs(model.currentTime - (row.known == .notYet ? 10 : row.page)) < 1, "the precondition: it stands at \(model.currentTime)")
            try await plays(model, besideThePhoneAt: 30, seconds: 240)
            await eventually("the title plays at the place of the page") { model.currentTime >= row.page - 1 }
            #expect(model.currentTime >= row.page - 1, "it plays at \(model.currentTime)")
            await hearsASecond(model)
            #expect(server.writes.allSatisfy { $0 >= row.page - 1 }, "the server got an older place: \(server.writes)")
            #expect(model.pendingServerConflict == nil, "the person is asked about a place nobody chose")
        }
    }

    // MARK: A late word of the server

    /// How the title came to the place of the phone.
    nonisolated enum Led: CaseIterable, Sendable {
        /// The claim led it there.
        case byTheClaim
        /// The pot had it there already; the claim names the same place.
        case byThePot
    }

    /// The server is asked at the play and answers only once some seconds
    /// were heard, before the first stand waits in the queue: the phone's own
    /// write, half a second after its claim, or another place since.
    private func hearsBeforeTheAnswer(_ kind: String, _ led: Led = .byTheClaim, seconds: Double = 7, serverSays place: Double,
                                      _ body: (RestoreAsksFirstTests.Server, PlayerViewModel, _ heard: Double) async throws -> Void) async throws {
        try await with(kind, at: 10, seconds: 1_800) { server, model in
            await model.load(item: try await server.fetchItemDetail(itemId: server.id))
            if led == .byThePot { ListeningStore.record(server.id, position: 100, duration: 600, atMs: Self.ago(seconds: 61)) }
            let gate = BulkImportTests.Gate()
            defer { gate.open() }
            (server.gate, server.position, server.lastUpdate) = (gate, place, Self.ago(seconds: 59.5))
            model.playbackRate = 2
            try await plays(model, besideThePhoneAt: 100, seconds: 60)
            try #require(model.currentTime >= 99 && !model.startSourceResolved, "the precondition: it plays at \(model.currentTime), nobody answered")
            try #require(await eventually("\(seconds) seconds are heard") { model.currentTime > 100 + seconds })
            let heard = model.currentTime
            gate.open()
            await eventually("the server's word is in") { model.startSourceResolved }
            try await body(server, model, heard)
        }
    }

    /// Nothing here depends on a stand that was saved: the first seconds
    /// count like the later ones.
    @Test("a late word of the server that names the place of the claim takes back nothing heard since, and the server gets what was heard", .needsAudio,
          arguments: [("li_word_", Led.byTheClaim, 3.0), ("li_word_", .byTheClaim, 6), ("li_word_", .byTheClaim, 9),
                      ("abspod:show:", .byTheClaim, 7), ("abspod:show:", .byThePot, 7)] as [(String, Led, Double)])
    func theSamePlaceTakesNothingBack(kind: String, led: Led, seconds: Double) async throws {
        try await hearsBeforeTheAnswer(kind, led, seconds: seconds, serverSays: 100) { server, model, heard in
            #expect(model.currentTime >= heard, "it went back from \(heard) to \(model.currentTime)")
            await hearsASecond(model)
            #expect(server.position >= heard && server.writes.allSatisfy { $0 >= heard }, "the server got \(server.writes)")
            #expect(model.pendingServerConflict == nil, "the person is asked about a place nobody chose")
        }
    }

    @Test("a late word of the server that names another place counts, ahead of the claim and behind it", .needsAudio, arguments: kinds, [400.0, 50])
    func anotherPlaceCounts(kind: String, place: Double) async throws {
        try await hearsBeforeTheAnswer(kind, serverSays: place) { _, model, _ in
            #expect(model.currentTime >= place - 1 && model.currentTime < place + 30, "it plays at \(model.currentTime)")
        }
    }

    /// Paused for long, then a key back: the skip counts from the claim.
    @Test("a skip after a long pause counts from the claim, and a late word that names that place does not undo it", .needsAudio, arguments: kinds)
    func aSkipFromTheClaimStays(kind: String) async throws {
        try await with(kind, at: 10, seconds: 1_800) { server, model in
            await model.load(item: try await server.fetchItemDetail(itemId: server.id))
            let gate = BulkImportTests.Gate(), saidMs = Self.ago(seconds: 60)
            defer { gate.open() }
            (server.gate, server.position, server.lastUpdate) = (gate, 100, saidMs + 500)
            let claim = PlaybackClaim(deviceId: "phone", itemId: server.id, t: saidMs, released: true, position: 100, person: model.claimant)
            model.foreignClaim = { (claim, saidMs) }
            model._testPaused(minutesAgo: 90)
            model.skip(by: -30)
            try #require(await eventually("the skip lands") { abs(model.currentTime - 70) < 1 && !model._testJumps })
            try #require(!model.startSourceResolved, "the precondition: nobody answered")
            gate.open()
            await eventually("the server's word is in") { model.startSourceResolved }
            #expect(abs(model.currentTime - 70) < 1, "the skip was undone, it stands at \(model.currentTime)")
            model.play(caller: "witness")
            await hearsASecond(model)
            #expect(server.position > 70 && server.position < 90, "the server got \(server.writes)")
        }
    }

    // MARK: What still moves the title

    @Test("the phone heard on without a way to the server: its later claim counts, and the server gets its place", .needsAudio, arguments: kinds)
    func aLaterClaimCounts(kind: String) async throws {
        try await with(kind, at: 50, seconds: 300) { server, model in
            await model.load(item: try await server.fetchItemDetail(itemId: server.id))
            try await plays(model, besideThePhoneAt: 80, seconds: 60)
            #expect(model.currentTime >= 79, "it plays at \(model.currentTime)")
            await hearsASecond(model)
            #expect(model.currentTime >= 79 && server.position >= 79, "the server holds \(server.position)")
        }
    }

    /// The phone stands at 66. It writes every half minute and sends its
    /// claim every ten seconds, so either of them can be the later one.
    @Test("the phone still plays and writes: the title goes on at most one write away from it", .needsAudio, arguments: kinds,
          [(server: 40.0, wrote: 28.0, claim: 62.0, said: 3.0), (server: 65, wrote: 1, claim: 58, said: 8)])
    func aPhoneThatPlaysIsFollowed(kind: String, row: (server: Double, wrote: Double, claim: Double, said: Double)) async throws {
        try await with(kind, at: row.server, seconds: row.wrote) { server, model in
            await model.load(item: try await server.fetchItemDetail(itemId: server.id))
            try await plays(model, besideThePhoneAt: row.claim, seconds: row.said, released: false)
            #expect(model.currentTime >= 57 && model.currentTime < 70, "it plays at \(model.currentTime)")
        }
    }

    // MARK: A title at its end

    /// Finished at the page; the phone had left it at 30 before.
    @Test("a finished title starts over: neither the old claim nor the old word of the server moves it", .needsAudio, arguments: kinds, [true, false])
    func aStartOverStays(kind: String, asked: Bool) async throws {
        try await with(kind, at: 600, seconds: 60) { server, model in
            server.finished = true
            // Asked for by the open, or concluded by the play of a title that
            // lies open at its end.
            await model.load(item: try await server.fetchItemDetail(itemId: server.id), restart: asked)
            try #require(asked ? model.currentTime < 1 : model.currentTime >= 599, "the precondition: it stands at \(model.currentTime)")
            try await plays(model, besideThePhoneAt: 30, seconds: 240)
            #expect(model.currentTime < 20, "it plays at \(model.currentTime)")
            await hearsASecond(model)
            #expect(model.currentTime < 20 && server.writes.allSatisfy { $0 < 20 }, "it stands at \(model.currentTime), the server got \(server.writes)")
        }
    }

    // MARK: Two clocks

    /// The clock of the server is a minute off. The phone stopped at 30, the
    /// server says 50; `later` is how much later the phone really was. Within
    /// that minute the earlier one can win, beyond it never.
    @Test("a minute between the clocks of the phone and the server mistakes only what lies within that minute", .needsAudio,
          arguments: [(ahead: 60.0, later: 90.0, follows: true), (60, 30, false), (-60, -90, false), (-60, -30, true)])
    func aMinuteBetweenTheClocks(ahead: Double, later: Double, follows: Bool) async throws {
        try await with("li_word_", at: 50, seconds: 200 - ahead) { server, model in
            await model.load(item: try await server.fetchItemDetail(itemId: server.id))
            try await plays(model, besideThePhoneAt: 30, seconds: 200 - later)
            #expect((model.currentTime < 40) == follows, "it plays at \(model.currentTime)")
        }
    }
}
#endif
