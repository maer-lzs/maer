// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The cadence of the ten-second loop and of the widget, counted per hour
/// from the rules the loop asks (place 4).
@MainActor
@Suite(.ownStores, .ownWidgetFiles)
struct CadenceTests {

    /// What the loop asks for in one hour, by path: its wake-ups, the
    /// server round, the poll of a foreign claim, the pot's pull at a
    /// carrier's cadence. The claim's heartbeat rides on the server round
    /// while playing.
    struct Hour: Equatable {
        var wakeUps = 0, serverRounds = 0, polls = 0, pulls = 0, heartbeats = 0
    }

    static func hour(playing: Bool, pullSeconds: Double, heartbeatSeconds: Double = 10) -> Hour {
        var hour = Hour()
        let ticks = Int(3600 / PlaybackClaimRules.tickSeconds)
        for tick in 1...ticks {
            hour.wakeUps += 1
            if PlaybackClaimRules.syncDue(tick: tick) { hour.serverRounds += 1 }
            if PlaybackClaimRules.pollDue(tick: tick, playing: playing) { hour.polls += 1 }
            if playing, PlaybackClaimRules.due(tick: tick, everySeconds: pullSeconds) { hour.pulls += 1 }
        }
        // The heartbeat is asked by the per-second tick while playing, at
        // the carrier's length.
        if playing {
            var last = 0.0
            for second in 1...3600 where PlaybackClaimRules.shouldRefreshClaim(
                lastClaimAtMs: last, nowMs: Double(second) * 1000, forced: false, heartbeatSeconds: heartbeatSeconds) {
                last = Double(second) * 1000
                hour.heartbeats += 1
            }
        }
        return hour
    }

    /// The numbers of the measuring table, held: a change of the cadence
    /// shows here first, and the takeover between devices depends on them.
    @Test("the cadence per hour and route, by the rules of the loop: pause and playing, per carrier")
    func theCadencePerHour() {
        #expect(Self.hour(playing: false, pullSeconds: 10) == Hour(wakeUps: 360, serverRounds: 120, polls: 120, pulls: 0, heartbeats: 0))
        #expect(Self.hour(playing: true, pullSeconds: 10) == Hour(wakeUps: 360, serverRounds: 120, polls: 360, pulls: 360, heartbeats: 360))
        #expect(Self.hour(playing: true, pullSeconds: 30) == Hour(wakeUps: 360, serverRounds: 120, polls: 360, pulls: 120, heartbeats: 360))
    }

    /// While playing, the widget runs on by itself: a step per minute for
    /// the next hour, from position, duration and rate.
    @Test("the widget keeps running by itself while playing: one step per minute from position, duration and rate")
    func theWidgetRunsOnByItself() {
        let steps = WidgetSnapshot.steps(position: 600, duration: 3600, rate: 1.5, minutes: 60) { "\(Int($0))" }
        #expect(steps.count == 61)
        #expect(steps[0] == .init(fraction: 600.0 / 3600, remainingText: "3000"))
        #expect(steps[10] == .init(fraction: 1500.0 / 3600, remainingText: "2100"), "ten minutes at 1.5: 900 s further")
        #expect(steps[60] == .init(fraction: 1, remainingText: "0"), "never past the end")

        let saved = Date(timeIntervalSince1970: 1_000_000)
        let playing = WidgetSnapshot(itemId: "x", title: "t", author: nil, fraction: 600.0 / 3600, remainingText: "3000",
                                     isPlaying: true, steps: steps, savedAt: saved.timeIntervalSince1970)
        #expect(playing.shown(at: saved.addingTimeInterval(10 * 60 + 30)) == steps[10], "the step of the minute")
        #expect(playing.shown(at: saved.addingTimeInterval(5 * 3600)) == steps[60], "after the hour the last step holds")
        var paused = playing
        paused.isPlaying = false
        #expect(paused.shown(at: saved.addingTimeInterval(600)) == .init(fraction: 600.0 / 3600, remainingText: "3000"),
                "paused, the saved values")
    }

    /// An hour and a half of playback without a change of state: the tick
    /// asks the rule each second, renews the snapshot before its steps run
    /// out, and the widget shows the true position at every minute. Without
    /// the renewal it stood on the last step after the hour.
    @Test("an hour and a half without a state change: the tick renews the snapshot, the widget shows the true position every minute")
    func aLongPlaybackKeepsTheWidgetRunning() {
        let duration = 3.0 * 3600, start = 1_000_000.0
        func snapshot(at second: Double) -> WidgetSnapshot {
            let steps = WidgetSnapshot.steps(position: second, duration: duration, rate: 1,
                                             minutes: PlayerViewModel.widgetMinutesAhead) { _ in nil }
            return WidgetSnapshot(itemId: "x", title: "t", author: nil, fraction: second / duration, remainingText: nil,
                                  isPlaying: true, steps: steps, savedAt: start + second)
        }
        var current = snapshot(at: 0)
        var renewals = 0
        for second in stride(from: 0.0, through: 90 * 60, by: 1) {
            if WidgetSnapshot.needsRenewal(savedAt: current.savedAt, now: start + second,
                                           minutesAhead: PlayerViewModel.widgetMinutesAhead) {
                current = snapshot(at: second)
                renewals += 1
            }
            if second.truncatingRemainder(dividingBy: 60) == 0 {
                let shown = current.shown(at: Date(timeIntervalSince1970: start + second)).fraction
                #expect(abs(shown - second / duration) < 0.0001, "minute \(Int(second / 60)): shown \(shown)")
            }
        }
        #expect(renewals == 1, "an hour and a half needs one renewal, not one a minute: \(renewals)")
        #expect(!WidgetSnapshot.needsRenewal(savedAt: nil, now: start, minutesAhead: 60), "a paused snapshot is renewed")
        #expect(!WidgetSnapshot.needsRenewal(savedAt: start, now: start + 54 * 60, minutesAhead: 60))
        #expect(WidgetSnapshot.needsRenewal(savedAt: start, now: start + 55 * 60, minutesAhead: 60))
    }

    /// A snapshot written before the steps existed still reads and shows
    /// its saved values.
    @Test("a snapshot from before stays readable and shows its values")
    func anOldSnapshotReads() throws {
        let old = #"{"itemId":"x","title":"t","fraction":0.25,"remainingText":"1 h","isPlaying":true}"#
        let snapshot = try JSONDecoder().decode(WidgetSnapshot.self, from: Data(old.utf8))
        #expect(snapshot.steps == nil && snapshot.savedAt == nil)
        #expect(snapshot.shown(at: Date()) == .init(fraction: 0.25, remainingText: "1 h"))
    }

    /// The tick keeps the place on the device again and again, and does not
    /// reload the widget; a jump and a change of rate, which move what the
    /// widget runs on from, do.
    @Test("the tick keeps the place every five seconds and does not reload the widget; a jump and a new rate write the snapshot", .needsAudio)
    func onlyStateChangesWriteTheWidget() async throws {
        let file = try TickWorkTests().tone(seconds: 30)
        defer { try? FileManager.default.removeItem(at: file) }
        let model = PlayerViewModel(provider: TrackFileSizeTests.SizedProvider(original: false),
                                    localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        #expect(model.localSaveSeconds == 5, "a crash loses more than five seconds of the place")
        model.localSaveSeconds = 1
        model.answerInOwnSettings()
        let id = "cadence-\(UUID().uuidString)"
        func kept() -> Double { ListeningStore.backup(id)?.first ?? 0 }
        await model.load(item: TrackFileSizeTests.book(id, path: file.path, size: 1, seconds: 30))
        model.play()
        await eventually("the tick kept the place") { kept() > 0 }
        let afterPlay = model.widgetWrites
        // Three saves, so more than the first one is seen.
        for _ in 0..<2 {
            let before = kept()
            await eventually("the tick kept the place again") { kept() > before }
        }
        #expect(abs(kept() - model.currentTime) < 3, "the place kept is \(kept()), the player is at \(model.currentTime)")
        #expect(model.widgetWrites == afterPlay, "the tick wrote the widget")
        await model.seek(to: 5)
        #expect(model.widgetWrites == afterPlay + 1, "a jump writes the widget")
        model.setPlaybackRate(1.5)
        #expect(model.widgetWrites == afterPlay + 2, "a new rate writes the widget")
    }
}
#endif
