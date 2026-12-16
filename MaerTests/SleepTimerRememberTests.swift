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
@Suite(.serialized)
struct SleepTimerRememberTests {
    @Test("a start without remembering leaves the remembered minutes; a chosen start remembers")
    func onlyAChoiceIsRemembered() async throws {
        let key = AppStorageKeys.sleepTimerLastMinutes
        let saved = UserDefaults.standard.object(forKey: key)
        defer { if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) } }
        let server = HaltStandTests.Server(file: "/dev/null", position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        AppStorageKeys.rememberSleepTimer(minutes: 30)
        model.startSleepTimer(minutes: 7.4, remember: false)
        #expect(AppStorageKeys.sleepTimerRemembered == 30, "a carried rest was remembered")
        model.startSleepTimer(minutes: 15)
        #expect(AppStorageKeys.sleepTimerRemembered == 15)
    }

    @Test("the carried rest and the extension start without remembering", .needsTheSources)
    func theCarriedRestAndTheExtension() throws {
        let coordinator = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/PlayerCoordinator.swift"))
        #expect(coordinator.contains("newViewModel.startSleepTimer(minutes: carriedSleep / 60, remember: false)"))
        let timer = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/PlayerViewModel+SleepTimer.swift"))
        #expect(timer.contains("startSleepTimer(minutes: (remaining + minutes * 60) / 60, remember: false)"))
    }
}
#endif
