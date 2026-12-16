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
    @Test("a stop writes the snapshot of the widget")
    func aStopWritesTheSnapshot() async throws {
        let id = "widget-stop-\(UUID().uuidString)"
        let server = HaltStandTests.Server(file: "/dev/null", position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        defer { ListeningStore.clearBackup(id) }
        model.isPlaying = true
        let before = model.widgetWrites
        model.stop()
        #expect(model.widgetWrites > before, "the stop left the widget as it was")
    }

    @Test("a late cover goes into the shared file only while its title is loaded")
    func aLateCoverOfAnotherTitleStaysOut() {
        #expect(PlayerViewModel.coverStillWanted(loaded: "a", requested: "a"))
        #expect(!PlayerViewModel.coverStillWanted(loaded: "b", requested: "a"))
        #expect(!PlayerViewModel.coverStillWanted(loaded: nil, requested: "a"))
    }

    @Test("the cover task asks the rule after its wait", .needsTheSources)
    func theTaskAsksTheRule() throws {
        let widget = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/PlayerViewModel+Widget.swift"))
        #expect(widget.contains("guard let self, Self.coverStillWanted(loaded: self.item?.id, requested: itemId) else { return }"))
    }
}
#endif
