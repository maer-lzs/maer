// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A pause that comes while a finished mark holds the guard of the writes is
/// written once after the mark, unless the mark set the title finished.
struct MarkFollowUpTests {
    @Test("a pause during the mark runs once afterwards, unless the mark finished writing")
    func aPauseDuringAMarkRunsAfterIt() {
        #expect(MarkFollowUp.origin(asked: "pause", markedFinished: false) == "pause", "a pause is written after the mark")
        #expect(MarkFollowUp.origin(asked: "pause", markedFinished: true) == nil,
                "the finished mark is the newer stand, the paused position would undo it")
        #expect(MarkFollowUp.origin(asked: String?.none, markedFinished: false) == nil, "nothing asked, nothing runs")
    }

    @Test("a pause that comes while the mark is on its way is written after it, unless the mark finished the title",
          .needsAudio, .ownStores, .ownWidgetFiles, arguments: [true, false], [true, false]) @MainActor
    func bothMarksRunUnderTheOneGuard(finishes: Bool, byTheBookDoor: Bool) async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "mark-\(UUID().uuidString)"
        let server = CutOffServer(file: file.path, position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        let detail = try await server.fetchItemDetail(itemId: id)
        await model.load(item: detail)
        await model.reconcileWithServer()
        model.isFinished = !finishes
        model.isPlaying = true
        model.currentTime = 20
        let written = server.writes
        server.holdsNextWrite = true
        let coordinator = CoordinatorRig.make(provider: server)
        let mark = Task { @MainActor in
            if byTheBookDoor {
                _ = await model.markWithTheBookDoor(LibraryItem(id: id, media: detail.media, addedAt: nil),
                                                    coordinator: coordinator, libraryViewModel: nil)
            } else {
                await model.toggleFinished()
            }
        }
        await server.untilHolding()
        model.currentTime = 33
        await model.syncProgress(.pause)
        #expect(server.writes == written, "the pause overtook the mark on the network")
        server.release()
        await mark.value
        #expect(model.isFinished == finishes, "the precondition: the mark was set")
        if finishes {
            #expect(server.writes == written + 1 && server.position == 60, "the pause undid the finished mark: \(server.position)")
        } else {
            #expect(server.writes == written + 2 && server.position == 33, "the pause during the mark was never written: \(server.position)")
        }
    }
}
#endif
