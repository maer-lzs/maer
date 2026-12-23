// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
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
}
#endif
