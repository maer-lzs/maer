// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Combine
import CoreMedia
import Foundation
import Testing
@testable import Maer

/// The listening time says what was heard: the player's clock also calls
/// when playback starts and at every jump, and each of those calls counted
/// a second of its own.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles, .timeLimit(.minutes(1)))
struct ListeningTimeCountTests {
    /// A title that plays at 25 on an engine whose clock the case calls.
    private static func playing(_ file: OpenEndedItem, stats: ListeningStatsStore) async throws -> PlayerViewModel {
        let server = CutOffServer(file: try HeldTrack.address(), position: 25)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: stats)
        model.syncQueue = SyncQueue(storage: RewindStartTests.Waiting(), defaults: AppStorageKeys.store)
        model.takesTheSession = {}
        await model.load(item: try await server.fetchItemDetail(itemId: "li_heard-\(UUID().uuidString)"))
        await model.reconcileWithServer()
        model.player = OpenEndedPlayer(file)
        model.play()
        try #require(model.isPlaying && model.currentTime == 25, "the precondition: it plays from 25")
        return model
    }

    @Test("a start and three jumps count nothing, the second heard after them counts one", .heldTrack)
    func aJumpIsNotHeard() async throws {
        let stats = OwnStats.make()
        let file = OpenEndedItem(at: 25, length: 60)
        let model = try await Self.playing(file, stats: stats)
        defer { model.stop() }
        await model.clockCalled(at: .zero).value
        for place in [40.0, 50, 30] {
            await model.seek(to: place)
            try #require(model.currentTime == place, "the precondition: the jump landed")
            await model.clockCalled(at: .zero).value
        }
        #expect(stats.totalSeconds() == 0, "nobody heard \(stats.totalSeconds()) seconds")
        file.stands(at: 31)
        await model.clockCalled(at: .zero).value
        #expect(stats.totalSeconds() == 1, "counted \(stats.totalSeconds())")
    }

    @Test("a call that comes late counts all that was heard since the one before", .heldTrack)
    func aLateCallCountsWhatWasHeard() async throws {
        let stats = OwnStats.make()
        let file = OpenEndedItem(at: 25, length: 60)
        let model = try await Self.playing(file, stats: stats)
        defer { model.stop() }
        file.stands(at: 28)
        await model.clockCalled(at: .zero).value
        #expect(stats.totalSeconds() == 3, "counted \(stats.totalSeconds())")
    }

    @Test("a time that leaps by itself, as a station's can, counts one second and never the leap", .heldTrack)
    func aLeapCountsOne() async throws {
        let stats = OwnStats.make()
        let file = OpenEndedItem(at: 25, length: 60)
        let model = try await Self.playing(file, stats: stats)
        defer { model.stop() }
        file.stands(at: 55)
        await model.clockCalled(at: .zero).value
        #expect(stats.totalSeconds() == 1, "counted \(stats.totalSeconds())")
    }

    /// The far side with one other device.
    private final class OtherDevice: StatsCarrier {
        let name = "other-device"
        let hasRoomLimit = false
        let hasDeliveredFirst = true
        func publish(_ pot: ListeningStatsData, deviceId: String, by caller: String) {}
        func pots() -> [String: ListeningStatsData] {
            ["other": ListeningStatsData(secondsPerDay: ["2026-01-02": 600], secondsPerItem: ["radio:rb:other": 600])]
        }
        func start(onChange: @escaping @MainActor () -> Void) {}
        func stop() {}
        func refresh(by caller: String) async {}
    }

    @Test("with the devices' switch off only this device's time counts, at once and not only after the next start")
    func theSwitchOffLeavesTheOthersOut() {
        let stats = ListeningStatsStore(carrier: OtherDevice(), database: OwnDatabase.make())
        AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)
        stats.start()
        #expect(stats.totalSeconds() == 600, "the precondition: the other device counts")
        AppStorageKeys.set(false, for: AppStorageKeys.podcastICloudSync)
        stats.start()
        #expect(stats.totalSeconds() == 0, "the other device still counts \(stats.totalSeconds()) seconds")
        stats.cloudChanged()
        #expect(stats.totalSeconds() == 0, "a change at the carrier brings it back: \(stats.totalSeconds())")
        AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)
        stats.start()
        #expect(stats.totalSeconds() == 600, "switched on again it counts")
    }

    @Test("a new day and another time zone ask the page to read Today again",
          arguments: [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange])
    func aNewDayIsRead(_ change: Notification.Name) {
        let stats = OwnStats.make()
        var asked = 0
        let watch = stats.objectWillChange.sink { asked += 1 }
        defer { watch.cancel() }
        NotificationCenter.default.post(name: change, object: nil)
        #expect(asked > 0, "the page keeps the day it was drawn on")
    }
}
#endif
