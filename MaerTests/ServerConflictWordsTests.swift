// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import AVFoundation
import Foundation
import SwiftUI
import Testing
@testable import Maer

/// The question about a lower progress names both places and what each
/// choice does, belongs to its title, can be reached from the mini player,
/// and every write held back says so in the log. The suite runs in German.
@Suite(.serialized)
struct ServerConflictWordsTests {
    @Test("the words name both places in the player's clock form")
    func theWordsNameBothPlaces() {
        let words = ServerConflictWords.of(saved: 5025, current: 754, clock: { ClockText.position($0) })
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
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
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
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: first))
        model.pendingServerConflict = PlayerViewModel.ServerConflict(itemId: first, serverTime: 40, localTime: 10)
        await model.load(item: try await server.fetchItemDetail(itemId: second))
        #expect(model.pendingServerConflict == nil, "the conflict of the first title stood over the second")
        model.stop()
    }

    @Test("the dialog takes its words from the rule, only for its title; the old keys are gone", .needsTheSources)
    func theDialogTakesTheRule() throws {
        let player = try FetchAnswerTests.squeezedSource("Sources/Views/PlayerView.swift")
        #expect(player.contains("ServerConflictWords.of(saved: conflict.serverTime, current: conflict.localTime, clock: { ClockText.position($0) })"))
        #expect(player.contains("viewModel.pendingServerConflict?.itemId == viewModel.item?.id"),
                "the dialog shows a conflict of another title")
        #expect(!player.contains("\"Lower progress?\""))
        let catalog = try String(contentsOf: SourceTree.root.appendingPathComponent("Sources/Localizable.xcstrings"), encoding: .utf8)
        for gone in ["\"Lower progress?\" :", "\"Overwrite\" :", "Nothing is overwritten without confirmation", "\"Conflict detected\" :"] {
            #expect(!catalog.contains(gone), "\(gone) still stands in the catalog")
        }
    }

    @Test("the safe choice is the filled one, its text readable in both appearances, the tint ends before the sheets", .needsTheSources)
    func theSafeChoiceStandsApart() throws {
        let player = try FetchAnswerTests.squeezedSource("Sources/Views/PlayerView.swift")
        #expect(player.contains("Button(words.keep, role: .cancel) { viewModel.cancelAndRestoreServerPosition() } .keyboardShortcut(.defaultAction) Button(words.setBack, role: .destructive)"),
                "the saved place is not the default action")
        // The question sits between two tints: the inner one of the player
        // (white, `playerTint`), the outer one for the question. The sheets
        // follow outside.
        #expect(player.contains(".tint(playerTint) .alert( Text(conflictWords?.title ?? \"\")"))
        #expect(player.contains("Text(words.message) } .tint(Self.decisionText(dark: colorScheme == .dark)) .task(id: shownCoverURL)"),
                "the question takes the app's grey accent on its blue fill")
        // The fills as measured on iOS 27: (0, 112, 224) light, (39, 184, 255) dark.
        #expect(Self.contrast(PlayerView.decisionText(dark: false), on: (0, 112, 224)) >= 4.5)
        #expect(Self.contrast(PlayerView.decisionText(dark: true), on: (39, 184, 255)) >= 4.5)
    }

    /// The WCAG ratio of a text colour on a fill given in 8 bit sRGB.
    static func contrast(_ text: Color, on fill: (Double, Double, Double)) -> Double {
        func linear(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        func luminance(_ r: Double, _ g: Double, _ b: Double) -> Double {
            0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        }
        // A resolved colour carries linear components already.
        let t = text.resolve(in: EnvironmentValues())
        let a = 0.2126 * Double(t.linearRed) + 0.7152 * Double(t.linearGreen) + 0.0722 * Double(t.linearBlue)
        let b = luminance(fill.0 / 255, fill.1 / 255, fill.2 / 255)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    @Test("the conflict's pill speaks the dialog's title")
    func thePillSpeaksTheTitle() {
        #expect(PlaybackNotice.conflict.label == "Du warst schon weiter")
        #expect(PlaybackNotice.conflict.label == ServerConflictWords.of(saved: 1, current: 0, clock: { ClockText.position($0) }).title)
    }

    @Test("every write the plan holds back leaves a line without a value", .needsTheSources)
    func everyHeldWriteSaysSo() throws {
        let sync = try FetchAnswerTests.squeezedSource("Sources/ViewModels/PlayerViewModel+Sync.swift")
        for reason in ["no source answered the start", "lower than the last written stand", "this device owes no stand"] {
            #expect(sync.contains("noteHeld(origin, item.id, because: \"\(reason)\")"),
                    "a held write without its line: \(reason)")
        }
        #expect(sync.contains("Logger.player.notice(\"SYNC held origin=\\(origin.rawValue, privacy: .public) item=\\(itemId, privacy: .private(mask: .hash)): \\(reason, privacy: .public)\")"),
                "the line of a held write names occasion and reason, the title only as a hash")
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
        #expect(library.contains("ResumeMessageBanner(notices: playerCoordinator.notices, onDecision: openFullPlayer)"),
                "the library's pill does not open the player with the dialog")
    }
}
