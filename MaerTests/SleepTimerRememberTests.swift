// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The sleep timer remembers the minutes the person chose, to offer them
/// first next time. The rest carried to a new title and an extension went
/// through the same start and were remembered too: the offer became 7.4
/// minutes or 45 instead of the 30 the person sets every evening.
@MainActor
struct SleepTimerRememberTests {
    @Test("a start without remembering leaves the remembered minutes; a chosen start remembers", .heldTrack, .ownStores)
    func onlyAChoiceIsRemembered() async throws {
        let server = HaltStandTests.Server(file: try HeldTrack.address(), position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        AppStorageKeys.rememberSleepTimer(minutes: 30)
        model.startSleepTimer(minutes: 7.4, remember: false)
        #expect(AppStorageKeys.sleepTimerRemembered == 30, "a carried rest was remembered")
        model.startSleepTimer(minutes: 15)
        #expect(AppStorageKeys.sleepTimerRemembered == 15)
    }

    @Test("the rest carried to the next title and an extension keep the remembered minutes", .ownStores)
    func theCarriedRestAndTheExtension() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let coordinator = host.coordinator()
        defer { coordinator.viewModel?.stop() }
        await Reachability.$assumed.withValue(true) {
            await coordinator.open(item: TitleHost.item("sleep-a-\(UUID().uuidString)"), autoplay: false)
            coordinator.viewModel?.startSleepTimer(minutes: 30)
            coordinator.viewModel?.extendSleepTimer(byMinutes: 15)
            #expect(abs((coordinator.viewModel?.sleepTimerRemaining ?? 0) - 45 * 60) < 1)
            #expect(AppStorageKeys.sleepTimerRemembered == 30, "an extension was remembered")
            await coordinator.open(item: TitleHost.item("sleep-b-\(UUID().uuidString)"), autoplay: false)
        }
        #expect(abs((coordinator.viewModel?.sleepTimerRemaining ?? 0) - 45 * 60) < 1, "the next title lost the running timer")
        #expect(AppStorageKeys.sleepTimerRemembered == 30, "a carried rest was remembered")
    }
}
#endif
