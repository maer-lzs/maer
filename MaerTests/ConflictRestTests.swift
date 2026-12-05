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
    @Test("the German features page says the question, not the old notice", .needsTheSources)
    func theGermanFeaturesSayTheQuestion() throws {
        let page = try String(contentsOf: SourceTree.root.appendingPathComponent("docs/features.de.md"), encoding: .utf8)
        let pill = try #require(page.split(separator: "\n").first { $0.contains("Glas-Pille für Wiedergabe") },
                                "the row of the pill left the page")
        #expect(!page.contains("Konflikt erkannt"), "the page still names the old notice")
        #expect(pill.contains("„Du warst schon weiter“"))
        #expect(pill.contains("öffnet den Player mit der Frage"),
                "the page says every pill opens the log")
    }

    @Test("both features pages name where the pill of a lower position leads", .needsTheSources)
    func theFeaturesNameWhereThePillLeads() throws {
        func pillRow(_ page: String, _ marker: String) throws -> String {
            let text = try String(contentsOf: SourceTree.root.appendingPathComponent(page), encoding: .utf8)
            return try #require(text.split(separator: "\n").first { $0.contains(marker) }.map(String.init),
                                "the row of the pill left \(page)")
        }
        let english = try pillRow("docs/features.md", "Glass pill for playback")
        #expect(english.contains("the pill of a lower position above the mini player, which opens the player with the question"))
        #expect(english.contains("in the full player, where the question stands, it opens the log too"),
                "the English page says the pill opens the question in the full player too")
        let german = try pillRow("docs/features.de.md", "Glas-Pille für Wiedergabe")
        #expect(german.contains("der Pille eines niedrigeren Stands über der Mini-Leiste, die öffnet den Player mit der Frage"))
        #expect(german.contains("im vollen Player, wo die Frage steht, öffnet auch sie das Protokoll"),
                "the German page says the pill opens the question in the full player too")
    }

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

    @Test("the pill's hint says what its tap does, in German too", .needsTheSources)
    func thePillHintSaysWhatTheTapDoes() throws {
        #expect(ResumeMessageBanner.tapHint(leadsToDecision: true, canDecide: true) == "Opens the question")
        #expect(ResumeMessageBanner.tapHint(leadsToDecision: true, canDecide: false) == "Shows all notices",
                "where the question already stands, the tap opens the log")
        #expect(ResumeMessageBanner.tapHint(leadsToDecision: false, canDecide: true) == "Shows all notices")
        #expect(ResumeMessageBanner.tapHint(leadsToDecision: false, canDecide: false) == "Shows all notices")
        let banner = try FetchAnswerTests.squeezedSource("Sources/Views/ResumeMessageBanner.swift")
        #expect(banner.contains(".accessibilityHint(Text(LocalizedStringKey(Self.tapHint(leadsToDecision: hint.leadsToDecision, canDecide: onDecision != nil))))"),
                "the hint does not ask the rule")
        let data = try Data(contentsOf: SourceTree.root.appendingPathComponent("Sources/Localizable.xcstrings"))
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let strings = try #require(json?["strings"] as? [String: Any], "the catalog was not read")
        let entry = strings["Opens the question"] as? [String: Any]
        let unit = ((entry?["localizations"] as? [String: Any])?["de"] as? [String: Any])?["stringUnit"] as? [String: Any]
        #expect(unit?["value"] as? String == "Öffnet die Frage")
    }

    @Test("the inventory row of the question names its counterparts", .needsTheSources)
    func theInventoryRowNamesItsCounterparts() throws {
        let inventory = try String(contentsOf: SourceTree.root.appendingPathComponent("docs/components.md"), encoding: .utf8)
        let row = try #require(inventory.split(separator: "\n").first { $0.contains("Die Frage nach dem niedrigeren Stand") },
                               "the row left the inventory")
        #expect(row.contains("Android und Desktop: betroffen"))
        #expect(row.contains("A-CONFLICT-TEXT"))
        #expect(row.contains("D-CONFLICT-TEXT"))
        #expect(row.contains("im grossen Player, wo die Frage steht, oeffnet auch sie das Protokoll"),
                "the inventory says where the pill leads in the full player, as the features pages do")
    }

    @Test("an open question holds its writes with one line, and belongs to its title", .needsTheSources)
    func anOpenQuestionHoldsWithOneLine() throws {
        // The anchor: while the question stands, the plan holds without raising.
        #expect(SyncRules.plan(origin: .tick, state: SyncPlanTests.state(at: 0, last: 500, pending: true)).gate
                == .conflict(raise: false))
        let sync = try FetchAnswerTests.squeezedSource("Sources/ViewModels/PlayerViewModel+Sync.swift")
        #expect(sync.contains("case .conflict(let raise): if raise { noteHeld(origin, item.id, because: \"lower than the last written stand\")"),
                "the line of a held conflict is written on every tick")
        // The flag is not per title: a start of another title clears it.
        let player = try FetchAnswerTests.squeezedSource("Sources/ViewModels/PlayerViewModel.swift")
        #expect(player.contains("if pendingServerConflict?.itemId != item.id { pendingServerConflict = nil }"))
    }
}
#endif
