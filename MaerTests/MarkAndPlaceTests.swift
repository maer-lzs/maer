// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A mark "heard" and a place of an episode of Audiobookshelf reach the same
/// address of the server: what the person did last stands there in the end,
/// and neither is lost behind the other.
@MainActor
@Suite(.serialized, .ownStores)
struct MarkAndPlaceTests {
    private struct Write: Equatable { let place: Double?; let finished: Bool? }

    /// One episode of 600 seconds, its provider and the queue of the places.
    @MainActor
    private struct Device {
        let server: PodcastServerStandIn
        let provider: ABSPodcastProvider
        let queue: SyncQueue
        let item: LibraryItem
        static let episode = PodcastServerStandIn.episode(1, of: "one")

        init(_ server: PodcastServerStandIn) async throws {
            self.server = server
            let queue = SyncQueue(storage: RewindStartTests.Waiting(), defaults: AppStorageKeys.store)
            self.queue = queue
            provider = Self.provider(server, queue)
            await provider.refresh()
            item = try #require(provider.libraryItem(forEpisodeId: Self.episode), "the precondition: the episode was read")
        }

        static func provider(_ server: PodcastServerStandIn, _ queue: SyncQueue) -> ABSPodcastProvider {
            let provider = server.provider()
            provider.standQueue = { queue }
            return provider
        }

        var writes: [Write] {
            server.bodies("PATCH", "/api/me/progress/one/ep1").map {
                Write(place: $0["currentTime"] as? Double, finished: $0["isFinished"] as? Bool)
            }
        }
        var marks: [String: Bool] { AppStorageKeys.dictionary(AppStorageKeys.absPendingPlayedWrites) as? [String: Bool] ?? [:] }

        func offline(_ isOffline: Bool) {
            server.change { $0.failing = isOffline ? [.write] : []; $0.refusal = 500 }
        }
        func sendPlaces(through provider: ABSPodcastProvider) async {
            await queue.flush(targetFor: { _ in ProgressTarget(key: "abs", client: provider) })
        }
    }

    /// What goes first once the network is back: the queue of the places, or
    /// the read of the shows with the marks behind it.
    nonisolated enum First: CaseIterable, Sendable { case place, mark }

    @Test("marked heard without a network and heard anew: the new place reaches the server and the mark does not go over it, whichever goes first",
          .timeLimit(.minutes(1)), arguments: First.allCases, [true, false])
    func heardAnewAfterAMark(first: First, startsOver: Bool) async throws {
        let server = try await PodcastServerStandIn.start(shows: ["one"])
        defer { server.stop() }
        let device = try await Device(server)
        device.offline(true)
        ListeningStore.record(Device.episode, position: 600, duration: 600, atMs: Date().timeIntervalSince1970 * 1000)
        await device.provider.setPlayed(device.item, true)
        try #require(device.marks == [Device.episode: true], "the precondition: the mark waits")

        // A finished episode begins anew with its mark taken back; from its
        // page it can also go on at a place chosen there.
        if startsOver {
            ListeningStore.record(Device.episode, position: 0, duration: 600, atMs: Date().timeIntervalSince1970 * 1000)
            await device.provider.setPlayed(device.item, false)
        }
        let heardAt = Date().timeIntervalSince1970 * 1000 + 1_000
        ListeningStore.record(Device.episode, position: 300, duration: 600, atMs: heardAt)
        await device.queue.enqueue(itemId: Device.episode, currentTime: 300, duration: 600, isFinished: false, atMs: heardAt)

        // The app is started again, and the network is back.
        device.offline(false)
        let before = device.writes.count
        let provider = Device.provider(server, device.queue)
        if first == .place { await device.sendPlaces(through: provider) }
        await provider.refresh()
        if first == .mark { await device.sendPlaces(through: provider) }
        #expect(Array(device.writes.dropFirst(before)) == [Write(place: 300, finished: nil)], "\(device.writes)")
        #expect(device.marks.isEmpty && !device.queue.hasPendingUpdate(itemId: Device.episode), "something waits to go over it later")
    }

    @Test("a mark that landed without its answer, and the episode heard anew without a network: the new place reaches the server, whichever goes first",
          .timeLimit(.minutes(1)), arguments: First.allCases, [true, false])
    func heardAnewAfterALostAnswer(first: First, startsOver: Bool) async throws {
        let server = try await PodcastServerStandIn.start(shows: ["one"])
        defer { server.stop() }
        let device = try await Device(server)
        device.offline(true)
        ListeningStore.record(Device.episode, position: 600, duration: 600, atMs: Date().timeIntervalSince1970 * 1000)
        await device.provider.setPlayed(device.item, true)
        try #require(device.marks == [Device.episode: true], "the precondition: the mark waits")
        let landedAt = Date().timeIntervalSince1970 * 1000
        server.change {
            $0.progress = #"{"libraryItemId":"one","episodeId":"ep1","currentTime":600,"duration":600,"progress":1,"isFinished":true,"lastUpdate":\#(Int(landedAt))}"#
        }

        if startsOver {
            ListeningStore.record(Device.episode, position: 0, duration: 600, atMs: landedAt + 500)
            await device.provider.setPlayed(device.item, false)
        }
        let heardAt = Date().timeIntervalSince1970 * 1000 + 1_000
        ListeningStore.record(Device.episode, position: 300, duration: 600, atMs: heardAt)
        await device.queue.enqueue(itemId: Device.episode, currentTime: 300, duration: 600, isFinished: false, atMs: heardAt)

        // The app is started again, and the network is back.
        device.offline(false)
        let before = device.writes.count
        let provider = Device.provider(server, device.queue)
        if first == .place { await device.sendPlaces(through: provider) }
        await provider.refresh()
        if first == .mark { await device.sendPlaces(through: provider) }
        #expect(Array(device.writes.dropFirst(before)) == [Write(place: 300, finished: nil)], "\(device.writes)")
        #expect(device.marks.isEmpty && !device.queue.hasPendingUpdate(itemId: Device.episode), "something waits to go over it later")
    }

    /// When the server refuses the mark for good.
    nonisolated enum Refused: CaseIterable, Sendable { case atOnce, afterItWaited }

    @Test("a mark the server refuses for good gives the place back that waited before it, and that place goes out",
          .timeLimit(.minutes(1)), arguments: Refused.allCases)
    func aRefusedMarkGivesThePlaceBack(_ refused: Refused) async throws {
        let server = try await PodcastServerStandIn.start(shows: ["one"])
        defer { server.stop() }
        let device = try await Device(server)
        await device.queue.enqueue(itemId: Device.episode, currentTime: 300, duration: 600, isFinished: false,
                                   atMs: RestoreAsksFirstTests.ago(5))
        func refuse() { server.change { $0.failing = [.write]; $0.refusal = 400 } }
        if refused == .atOnce { refuse() } else { device.offline(true) }
        await device.provider.setPlayed(device.item, true)
        if refused == .afterItWaited {
            try #require(device.marks == [Device.episode: true], "the precondition: the mark waits")
            #expect(!device.queue.hasPendingUpdate(itemId: Device.episode), "the place would reach the server before the mark and look later")
            refuse()
            await device.provider.refresh()
        }
        #expect(device.marks.isEmpty, "a refusal for good leaves the mark waiting")

        device.offline(false)
        await device.sendPlaces(through: device.provider)
        #expect(device.writes.last == Write(place: 300, finished: nil), "the place is lost with the refused mark: \(device.writes)")
        #expect(!device.queue.hasPendingUpdate(itemId: Device.episode))
    }

    @Test("a mark whose answer never comes is kept from the tap on: the app that starts again sends it, and the place from before it goes out no more",
          .timeLimit(.minutes(1)))
    func aMarkOutlivesTheAppWithoutItsAnswer() async throws {
        let server = try await PodcastServerStandIn.start(shows: ["one"])
        defer { server.stop() }
        let device = try await Device(server)
        await device.queue.enqueue(itemId: Device.episode, currentTime: 300, duration: 600, isFinished: false,
                                   atMs: RestoreAsksFirstTests.ago(5))
        server.change { $0.silent = [.write] }
        let mark = Task { await device.provider.setPlayed(device.item, true) }
        try #require(await eventually("the mark is on its way") { device.writes.count == 1 })
        #expect(device.marks == [Device.episode: true], "an end of the app now loses the mark")
        #expect(!device.queue.hasPendingUpdate(itemId: Device.episode), "the older place waits to go over the mark")

        // The app starts again, and nothing of the first request is known.
        server.change { $0.silent = [] }
        let provider = Device.provider(server, device.queue)
        await provider.refresh()
        await device.sendPlaces(through: provider)
        #expect(Array(device.writes.dropFirst()) == [Write(place: 600, finished: true)], "\(device.writes)")
        #expect(device.marks.isEmpty)
        server.server.dropConnections()
        await mark.value
    }

    @Test("a place that reached the server while the mark waited is the later word: a mark refused after it brings no older place back",
          .timeLimit(.minutes(1)))
    func aLandedPlaceIsTheLaterWord() async throws {
        let server = try await PodcastServerStandIn.start(shows: ["one"])
        defer { server.stop() }
        let device = try await Device(server)
        await device.queue.enqueue(itemId: Device.episode, currentTime: 300, duration: 600, isFinished: false,
                                   atMs: RestoreAsksFirstTests.ago(5))
        device.offline(true)
        await device.provider.setPlayed(device.item, true)
        try #require(!device.queue.hasPendingUpdate(itemId: Device.episode), "the precondition: the mark took the place out")
        // Played again with the network back: the player writes at once.
        device.offline(false)
        try await device.provider.updateProgress(itemId: Device.episode, currentTime: 40, duration: 600, isFinished: false)
        try #require(device.marks == [Device.episode: true], "the precondition: the mark still waits")
        server.change { $0.failing = [.write]; $0.refusal = 400 }
        await device.provider.refresh()
        #expect(!device.queue.hasPendingUpdate(itemId: Device.episode), "the older place waits to go over the newer one")
        device.offline(false)
        let before = device.writes.count
        await device.sendPlaces(through: device.provider)
        #expect(device.writes.count == before && device.marks.isEmpty, "\(device.writes)")
    }

    @Test("the place a mark took out does not come back over one heard later, nor once the mark landed",
          .timeLimit(.minutes(1)), arguments: [true, false])
    func nothingOldComesBack(lands: Bool) async throws {
        let server = try await PodcastServerStandIn.start(shows: ["one"])
        defer { server.stop() }
        let device = try await Device(server)
        await device.queue.enqueue(itemId: Device.episode, currentTime: 300, duration: 600, isFinished: false,
                                   atMs: RestoreAsksFirstTests.ago(5))
        device.offline(true)
        await device.provider.setPlayed(device.item, true)
        if lands {
            device.offline(false)
            await device.provider.refresh()
        } else {
            await device.queue.enqueue(itemId: Device.episode, currentTime: 420, duration: 600, isFinished: false)
        }
        server.change { $0.failing = [.write]; $0.refusal = 400 }
        // Landed, the next mark is refused; else the one that waits is.
        if lands { await device.provider.setPlayed(device.item, false) } else { await device.provider.refresh() }
        #expect(device.queue.pendingUpdate(itemId: Device.episode)?.currentTime == (lands ? nil : 420))
        #expect(device.marks.isEmpty)
    }
}
#endif
