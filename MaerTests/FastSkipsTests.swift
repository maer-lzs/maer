// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
import Testing
import Foundation
@testable import Maer

/// Every skip read the time in its own task, and the time is set only after
/// the player's seek: two fast taps on +30 both counted from the same place
/// and moved 30 seconds, not 60.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles)
struct FastSkipsTests {
    @Test("two fast skips of 20 seconds aim 40 seconds ahead, within the title of 60", .heldTrack)
    func twoFastSkipsAdd() async throws {
        let id = "fast-skips-\(UUID().uuidString)"
        let server = HaltStandTests.Server(file: try HeldTrack.address(), position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        defer { model.stop() }
        model.currentTime = 10
        model.skip(by: 20)
        model.skip(by: 20)
        #expect(model.pendingSkipTarget == 50, "the second skip counted from the old place: \(String(describing: model.pendingSkipTarget))")
    }

    /// A player at ten seconds of a title of sixty.
    private static func atTen() async throws -> PlayerViewModel {
        let server = HaltStandTests.Server(file: try HeldTrack.address(), position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: "fast-skips-\(UUID().uuidString)"))
        model.currentTime = 10
        return model
    }

    nonisolated enum Remote: CaseIterable { case lockScreen, titleKey }

    @Test("two fast skips from the lock screen or by the title key of the headphones add up, also after a skip in the app",
          .heldTrack, arguments: Remote.allCases)
    func twoFastRemoteSkipsAdd(_ remote: Remote) async throws {
        let model = try await Self.atTen()
        defer { model.stop() }
        model.skipInterval = 15
        func press(forward: Bool) {
            switch remote {
            case .lockScreen: model.skipFromLockscreen(by: forward ? 15 : -15)
            case .titleKey: #expect(model.handleTitleButton(forward: forward), "the key does nothing for a book")
            }
        }
        press(forward: true)
        press(forward: true)
        #expect(model.pendingSkipTarget == 40, "the second skip counted from the old place: \(String(describing: model.pendingSkipTarget))")
        press(forward: false)
        #expect(model.pendingSkipTarget == 25, "a skip back counted from the old place: \(String(describing: model.pendingSkipTarget))")
        model.skip(by: 20)
        press(forward: true)
        #expect(model.pendingSkipTarget == 60, "a remote skip did not count from the app's: \(String(describing: model.pendingSkipTarget))")
    }

    nonisolated enum Press: CaseIterable { case button, lockScreen, titleKey }

    /// A skip has landed once the time stands there; the write to the server
    /// after it can take long, and playback goes on meanwhile.
    @Test("a skip after one that has landed counts from the time now, also while the write of the first is on its way",
          .heldTrack, arguments: Press.allCases)
    func aSkipDuringTheWriteCountsFromNow(_ press: Press) async throws {
        let server = HaltStandTests.Server(file: try HeldTrack.address(), position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: "skip-write-\(UUID().uuidString)"))
        await model.reconcileWithServer()
        defer { model.stop() }
        // Without its engine: the first skip builds a queue and waits for no item.
        model.player = nil
        model.skipInterval = 15
        model.currentTime = 10
        func skip() {
            switch press {
            case .button: model.skip(by: 15)
            case .lockScreen: model.skipFromLockscreen(by: 15)
            case .titleKey: #expect(model.handleTitleButton(forward: true), "the key does nothing for a book")
            }
        }
        server.holdsNextWrite = true
        defer { server.release() }
        skip()
        await eventually("the write of the first skip is on its way") { server.isHolding }
        try #require(model.currentTime == 25, "the precondition: the first skip has landed")
        model.currentTime = 30
        skip()
        #expect(model.pendingSkipTarget == 45, "the second skip counted from the place of the first: \(String(describing: model.pendingSkipTarget))")
    }

    @Test("the sixth fast skip from the lock screen does not run and asks, naming where the series began and where it leads", .heldTrack)
    func aSeriesAsksWithItsRealRange() async throws {
        let model = try await Self.atTen()
        defer { model.stop() }
        for _ in 0..<5 { model.skipFromLockscreen(by: 5) }
        #expect(model.suspiciousLockscreenJump == nil, "five skips ask already")
        model.skipFromLockscreen(by: 5)
        let asked = try #require(model.suspiciousLockscreenJump, "the sixth skip does not ask")
        #expect(asked.beforeTime == 10, "the way back leads elsewhere")
        #expect(asked.afterTime == 35, "the question names \(asked.afterTime) while the skips lead to 35")
        #expect(model.pendingSkipTarget == 35, "the sixth skip ran without an answer: \(String(describing: model.pendingSkipTarget))")
    }

    // MARK: After a long pause

    /// Where the other device left its later place.
    nonisolated enum Elsewhere: CaseIterable, Sendable { case claim, storedStand, server }

    /// A title of sixty seconds that stands at ten.
    @MainActor
    private final class Still {
        let id = "rss:skip-pause-\(UUID().uuidString):ep"
        let host: TitleHost
        let model: PlayerViewModel
        init() async throws {
            host = try TitleHost()
            model = try await host.player(id)
            try #require(model.player?.currentItem != nil, "the precondition: the title is loaded")
            Self.stands(model)
        }
        static func stands(_ model: PlayerViewModel) {
            model.answerInOwnSettings()
            model.takesTheSession = {}
            model.foreignClaim = { (nil, nil) }
            model.player = HeldJumpPlayer()
            model.skipInterval = 15
            model.currentTime = 10
        }
        func playsElsewhere(at place: Double) {
            let claim = PlaybackClaim(deviceId: "another-device", itemId: id, t: Date().timeIntervalSince1970 * 1000, position: place)
            model.foreignClaim = { (claim, Date().timeIntervalSince1970 * 1000) }
        }
        func end() {
            model.stop()
            host.release(id)
            host.remove()
        }
    }

    private static func press(_ press: Press, _ model: PlayerViewModel, forward: Bool = true) {
        switch press {
        case .button: model.skip(by: forward ? 15 : -15)
        case .lockScreen: model.skipFromLockscreen(by: forward ? 15 : -15)
        case .titleKey: #expect(model.handleTitleButton(forward: forward), "the key does nothing for this title")
        }
    }

    @Test("a skip after a long pause counts from the later place of another device", arguments: Press.allCases, [Elsewhere.claim, .storedStand])
    func aSkipAfterALongPauseAsksFirst(_ press: Press, _ elsewhere: Elsewhere) async throws {
        let still = try await Still()
        defer { still.end() }
        if elsewhere == .claim {
            still.playsElsewhere(at: 40)
        } else {
            ListeningStore.record(still.id, position: 40, duration: 60, atMs: Date().timeIntervalSince1970 * 1000)
        }
        still.model._testPaused(minutesAgo: 90)
        Self.press(press, still.model)
        await eventually("the skip lands behind the other device's place") { still.model.currentTime == 55 }
        #expect(still.model.currentTime == 55, "it counted from the place left here, the title stands at \(still.model.currentTime)")
        #expect(!still.model.isPlaying, "a skip starts the title")
    }

    @Test("a skip after a long pause counts from the later place on the server", .heldTrack, arguments: Press.allCases)
    func aSkipAfterALongPauseAsksTheServer(_ press: Press) async throws {
        let server = HaltStandTests.Server(file: try HeldTrack.address(), position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: "skip-server-\(UUID().uuidString)"))
        await model.reconcileWithServer()
        defer { model.stop() }
        Still.stands(model)
        server.position = 40
        server.lastUpdate = Date().timeIntervalSince1970 * 1000
        model._testPaused(minutesAgo: 90)
        Self.press(press, model, forward: false)
        await eventually("the skip lands before the server's place") { model.currentTime == 25 }
        #expect(model.currentTime == 25, "it counted from the place left here, the title stands at \(model.currentTime)")
        await eventually("the skip is written") { server.position == 25 }
    }

    @Test("skips made while the other device is asked add up, and neither they nor the next one ask again", arguments: Press.allCases)
    func skipsAfterALongPauseAskOnce(_ press: Press) async throws {
        let still = try await Still()
        defer { still.end() }
        still.playsElsewhere(at: 20)
        still.model._testPaused(minutesAgo: 90)
        let asked = still.host.asked.count
        Self.press(press, still.model)
        Self.press(press, still.model)
        await eventually("both skips land behind the other device's place") { still.model.currentTime == 50 }
        #expect(still.model.currentTime == 50, "the title stands at \(still.model.currentTime)")
        #expect(still.host.asked.count == asked + 1, "the source was asked \(still.host.asked.count - asked) times")
        Self.press(press, still.model, forward: false)
        await eventually("the next skip lands") { still.model.currentTime == 35 }
        #expect(still.host.asked.count == asked + 1, "the next skip asked again")
    }

    @Test("a series from the lock screen after a long pause names its range from the other device's place")
    func aSeriesAfterALongPauseNamesItsRange() async throws {
        let still = try await Still()
        defer { still.end() }
        still.playsElsewhere(at: 20)
        still.model._testPaused(minutesAgo: 90)
        for _ in 0..<6 { still.model.skipFromLockscreen(by: 5) }
        await eventually("the five skips land") { still.model.currentTime == 45 }
        let asked = try #require(still.model.suspiciousLockscreenJump, "the sixth skip does not ask")
        #expect(asked.beforeTime == 20 && asked.afterTime == 45, "the question names \(asked.beforeTime) to \(asked.afterTime)")
    }

    @Test("a place chosen while a skip waits for the other device ends that skip: the next one counts from the chosen place alone")
    func aChosenPlaceEndsTheSkipsThatWait() async throws {
        let still = try await Still()
        defer { still.end() }
        still.host.holds.insert(still.id)
        still.model._testPaused(minutesAgo: 90)
        still.model.skip(by: 15)
        try #require(still.model.pendingSkipTarget == nil && still.model.currentTime == 10, "the precondition: the skip waits")
        let chosen = Task { await still.model.seek(to: 30) }
        await eventually("the chosen place stands") { still.model.currentTime == 30 }
        still.model.skip(by: 5)
        #expect(still.model.pendingSkipTarget == 35, "the skip from before still waits: \(String(describing: still.model.pendingSkipTarget))")
        still.host.release(still.id)
        await chosen.value
        await eventually("the next skip lands") { still.model.currentTime == 35 }
        #expect(still.model.currentTime == 35, "the title stands at \(still.model.currentTime)")
    }

    @Test("a source that never answers holds the skip no longer than a start", arguments: Press.allCases)
    func aDeafSourceDoesNotHoldTheSkip(_ press: Press) async throws {
        let still = try await Still()
        defer { still.end() }
        still.host.holds.insert(still.id)
        still.model._testPaused(minutesAgo: 90)
        Self.press(press, still.model)
        await eventually("the skip lands", within: .seconds(5)) { still.model.currentTime == 25 }
    }

    nonisolated enum Certain: CaseIterable, Sendable { case shortPause, itPlays }

    @Test("a skip after a short pause or while the title plays goes at once", arguments: Certain.allCases)
    func aCertainPlaceIsNotAskedFor(_ certain: Certain) async throws {
        let still = try await Still()
        defer { still.end() }
        if certain == .itPlays {
            still.model.play(caller: "witness")
            try #require(still.model.isPlaying, "the precondition: the title plays")
        }
        still.model._testPaused(minutesAgo: certain == .itPlays ? 90 : 1)
        still.model.currentTime = 10
        let asked = still.host.asked.count
        still.model.skip(by: 15)
        #expect(still.model.pendingSkipTarget == 25, "the skip waits: \(String(describing: still.model.pendingSkipTarget))")
        await eventually("the skip lands") { still.model.currentTime == 25 }
        #expect(still.host.asked.count == asked, "the source was asked")
    }
}
#endif
