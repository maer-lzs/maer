// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Two ways the widget showed something that was over: a stop wrote no
/// snapshot, so a snapshot with steps kept showing the title as playing;
/// and the cover of a title, loaded late, went into the shared file after
/// another title was already loaded.
@MainActor
@Suite(.serialized)
struct WidgetOnStopTests {
    @Test("a stop writes the snapshot of the widget", .heldTrack, .ownStores)
    func aStopWritesTheSnapshot() async throws {
        let id = "widget-stop-\(UUID().uuidString)"
        let server = HaltStandTests.Server(file: try HeldTrack.address(), position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        model.isPlaying = true
        let before = model.widgetWrites
        model.stop()
        #expect(model.widgetWrites > before, "the stop left the widget as it was")
    }

    /// The ways playback ends without a pause of the person.
    enum Halt: CaseIterable {
        case interruption, servicesReset, heldTrack
    }

    @Test("playback the system or a held track ends stands still in the widget too", .heldTrack, .ownStores, .ownWidgetFiles,
          arguments: Halt.allCases)
    func aHaltWritesTheSnapshot(_ halt: Halt) async throws {
        let id = "widget-halt-\(UUID().uuidString)"
        let server = HaltStandTests.Server(file: try HeldTrack.address(), position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        defer { model.stop() }
        model.isPlaying = true
        model.updateWidgetSnapshot()
        try #require(WidgetSnapshot.load()?.isPlaying == true, "the precondition: the widget shows it playing")
        switch halt {
        case .interruption: model.handleInterruption(began: true, shouldResume: false)
        case .servicesReset: model.handleMediaServicesReset()
        case .heldTrack:
            model._testHoldAhead(at: 0, then: .none)
            model._testStopAtHeld()
        }
        try #require(!model.isPlaying, "the precondition: playback ended")
        #expect(WidgetSnapshot.load()?.isPlaying == false, "the widget runs on after the \(halt)")
    }

    @Test("a late cover goes into the shared file only while its title is loaded")
    func aLateCoverOfAnotherTitleStaysOut() {
        #expect(PlayerViewModel.coverStillWanted(loaded: "a", requested: "a"))
        #expect(!PlayerViewModel.coverStillWanted(loaded: "b", requested: "a"))
        #expect(!PlayerViewModel.coverStillWanted(loaded: nil, requested: "a"))
    }
}
#endif
