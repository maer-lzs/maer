// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import AVFoundation
import Foundation
import Testing
@testable import Maer

/// The question about a lower progress names both places and what each
/// choice does, belongs to its title, can be reached from the mini player,
/// and every write held back says so in the log. The suite runs in German.
@Suite(.serialized)
struct ServerConflictWordsTests {
    @Test("the words name both places in the player's clock form")
    func theWordsNameBothPlaces() {
        let words = ServerConflictWords.of(saved: 5025, current: 754, clock: PlayerView.clock)
        #expect(words.title == "Du warst schon weiter")
        #expect(words.message == "Gespeichert ist 1:23:45, das Gerät steht bei 12:34.")
        #expect(words.keep == "Bei 1:23:45 weiterhören")
        #expect(words.setBack == "Auf 12:34 zurücksetzen")
        #expect(!words.message.contains("bestätigt"), "the old sentence about confirming is gone")
    }

    @Test("continue keeps the saved place and writes nothing; set back writes the lower place", .needsAudio)
    func theButtonsDoWhatTheySay() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "conflict-\(UUID().uuidString)"
        let server = DeviceSwitchTests.Server(file: file.path, duration: 60, position: 40)
        server.itemId = id
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true })
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        await model.reconcileWithServer()
        await model.seek(to: 10, userInitiated: false)
        model.pendingServerConflict = PlayerViewModel.ServerConflict(itemId: id, serverTime: model.lastSyncedTime, localTime: 10)
        let before = server.writes.count
        model.cancelAndRestoreServerPosition()
        for _ in 0..<40 where abs(model.currentTime - 40) > 1 { try await Task.sleep(nanoseconds: 50_000_000) }
        #expect(abs(model.currentTime - 40) <= 1, "continue did not go back to the saved place: \(model.currentTime)")
        #expect(server.writes.count == before, "continue wrote: \(server.writes)")

        await model.seek(to: 10, userInitiated: false)
        model.pendingServerConflict = PlayerViewModel.ServerConflict(itemId: id, serverTime: 40, localTime: 10)
        await model.confirmLowerProgress()
        #expect(server.writes.last.map { abs($0 - 10) <= 1 } == true, "set back did not write the lower place: \(server.writes)")
        model.stop()
    }

    @Test("a conflict belongs to its title: another title clears it, and the dialog asks the title", .needsAudio)
    func aConflictBelongsToItsTitle() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let first = "conflict-a-\(UUID().uuidString)", second = "conflict-b-\(UUID().uuidString)"
        let server = DeviceSwitchTests.Server(file: file.path, duration: 60, position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true })
        await model.load(item: try await server.fetchItemDetail(itemId: first))
        model.pendingServerConflict = PlayerViewModel.ServerConflict(itemId: first, serverTime: 40, localTime: 10)
        await model.load(item: try await server.fetchItemDetail(itemId: second))
        #expect(model.pendingServerConflict == nil, "the conflict of the first title stood over the second")
        model.stop()
    }

    @Test("the dialog takes its words from the rule, only for its title; the old keys are gone", .needsTheSources)
    func theDialogTakesTheRule() throws {
        let player = try FetchAnswerTests.squeezedSource("Sources/Views/PlayerView.swift")
        #expect(player.contains("ServerConflictWords.of(saved: conflict.serverTime, current: conflict.localTime, clock: Self.clock)"))
        #expect(player.contains("viewModel.pendingServerConflict?.itemId == viewModel.item?.id"),
                "the dialog shows a conflict of another title")
        #expect(!player.contains("\"Lower progress?\""))
        let catalog = try String(contentsOf: SourceTree.root.appendingPathComponent("Sources/Localizable.xcstrings"), encoding: .utf8)
        for gone in ["\"Lower progress?\" :", "\"Overwrite\" :", "Nothing is overwritten without confirmation"] {
            #expect(!catalog.contains(gone), "\(gone) still stands in the catalog")
        }
    }

    @Test("every write the plan holds back leaves a line without a value", .needsTheSources)
    func everyHeldWriteSaysSo() throws {
        let sync = try FetchAnswerTests.squeezedSource("Sources/ViewModels/PlayerViewModel+Sync.swift")
        for reason in ["no source answered the start", "lower than the last written stand"] {
            #expect(sync.contains("Logger.player.notice(\"SYNC held origin=\\(origin.rawValue, privacy: .public) item=\\(item.id, privacy: .private(mask: .hash)): \(reason)"),
                    "a held write without its line: \(reason)")
        }
    }

    @Test("the pill of a conflict leads to the dialog, every other pill to the log", .needsTheSources)
    func theConflictPillLeadsToTheDialog() throws {
        #expect(PlaybackNotice.conflict.leadsToDecision)
        for other in [PlaybackNotice.saved, .serverAdopted, .queued, .offline, .syncFailed, .trackFailed] {
            #expect(!other.leadsToDecision, "\(other)")
        }
        let banner = try FetchAnswerTests.squeezedSource("Sources/Views/ResumeMessageBanner.swift")
        #expect(banner.contains("if hint.leadsToDecision, let onDecision { onDecision() } else { showsLog = true }"))
        let library = try FetchAnswerTests.squeezedSource("Sources/Views/LibraryView.swift")
        #expect(library.contains("ResumeMessageBanner(notices: playerCoordinator.notices, onDecision: { isShowingFullPlayer = true })"),
                "the library's pill does not open the player with the dialog")
    }
}
