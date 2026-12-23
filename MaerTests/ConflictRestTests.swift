// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The rests of the question after a lower position: the German features
/// page says the question, the foreground comment stands at its function,
/// the pill's hint says what its tap does, the inventory row names its
/// counterparts, and an open question holds its writes with one line.
@MainActor
struct ConflictRestTests {
    @Test("the foreground comment stands at its function", .needsTheSources)
    func theForegroundCommentStandsAtItsFunction() throws {
        let sync = try String(contentsOf: SourceTree.root.appendingPathComponent("Sources/ViewModels/PlayerViewModel+Sync.swift"),
                              encoding: .utf8)
        let squeezed = sync.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        #expect(squeezed.contains("discard own progress. func reconcileWithServer() async {"),
                "the comment of the foreground reconcile is not right above its function")
        #expect(squeezed.contains("never a value. func noteHeld("))
        #expect(!squeezed.contains("discard own progress. /// The line of a write"),
                "the foreground comment still stands above the line of a held write")
    }

    @Test("the pill's hint says what its tap does")
    func thePillHintSaysWhatTheTapDoes() {
        #expect(ResumeMessageBanner.tapHint(leadsToDecision: true, canDecide: true) == "Opens the question")
        #expect(ResumeMessageBanner.tapHint(leadsToDecision: true, canDecide: false) == "Shows all notices",
                "where the question already stands, the tap opens the log")
        #expect(ResumeMessageBanner.tapHint(leadsToDecision: false, canDecide: true) == "Shows all notices")
        #expect(ResumeMessageBanner.tapHint(leadsToDecision: false, canDecide: false) == "Shows all notices")
    }

    @Test("a stand far below the last written one asks once and writes nothing while the question stands; the question belongs to its title",
          .needsAudio, .ownStores, .ownWidgetFiles)
    func anOpenQuestionHoldsWithOneLine() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let server = CutOffServer(file: file.path, position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        let id = "question-\(UUID().uuidString)"
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        await model.reconcileWithServer()
        let written = server.writes
        model.isPlaying = true
        model.suppressConflictForNextSync = false
        model.lastSyncedTime = 500
        model.sourceHint = nil
        var said: [String] = []
        model.saysHeld = { origin, item, reason in
            #expect(origin == .tick && item == id, "the line names \(origin) of \(item)")
            said.append(reason)
        }
        await model.syncProgress(.tick)
        #expect(model.pendingServerConflict?.itemId == id, "no question was raised")
        #expect(model.pendingServerConflict?.serverTime == 500)
        #expect(model.sourceHint?.kind == .conflict, "the question was raised without its notice")
        model.sourceHint = nil
        await model.syncProgress(.tick)
        #expect(model.sourceHint == nil, "the open question was said a second time")
        #expect(said == ["lower than the last written stand"], "the question is said \(said.count) times over two ticks")
        #expect(model.pendingServerConflict != nil)
        #expect(server.writes == written, "the lower stand was written although the question stands")

        await model.load(item: try await server.fetchItemDetail(itemId: "question-next-\(UUID().uuidString)"))
        #expect(model.pendingServerConflict == nil, "the question of one title stands over the next")
    }
}
#endif
