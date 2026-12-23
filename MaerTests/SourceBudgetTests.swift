// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// 🟡 A composing surface waits for its sources, but never without end
/// on ONE of them. The measurement the order asks for runs here: a source
/// that hangs must not decide how long the start page stays empty.
struct SourceBudgetTests {
    /// A short budget for the witnesses. What they tell apart is the value
    /// that arrives (the fallback or the source's), and that holds for any
    /// budget; the app's own four seconds would only make them wait.
    static let budget = 0.3
    /// The stubs stand at fixed multiples of the budget, so the distance
    /// that tells the cases apart grows and shrinks with it: a hanging
    /// source answers far beyond any case, a late one at three budgets.
    static let hanging = budget * 200
    static let late = budget * 3

    @Test("a hanging source costs the budget, not the page", .timeLimit(.minutes(1)))
    func hangingSourceIsBounded() async {
        // The stub of an unreachable server: it answers only after the page
        // went on, so a page that waited for it would never go on.
        let gate = AsyncStream.makeStream(of: Void.self)
        let value = await SourceBudget.value(default: "empty", budget: Self.budget) {
            for await _ in gate.stream { break }
            return "late"
        }
        #expect(value == "empty")
        gate.continuation.finish()
    }

    @Test("a LATE result does not lapse: it applies itself", .timeLimit(.minutes(1)))
    func lateResultAppliesItself() async {
        let gate = AsyncStream.makeStream(of: Void.self)
        let late = AsyncStream.makeStream(of: String.self)
        let immediate = await SourceBudget.value(default: "empty", budget: Self.budget,
                                                 onLate: { late.continuation.yield($0) }) {
            for await _ in gate.stream { break }
            return "late"
        }
        #expect(immediate == "empty", "the surface waited for the slow source")
        // Only now the source answers: no tab change, no nudge of a person.
        gate.continuation.finish()
        var arrivals = late.stream.makeAsyncIterator()
        #expect(await arrivals.next() == "late", "the late value lapsed")
    }

    @Test("an answering source is NOT cut off")
    func fastSourceIsUntouched() async {
        let value = await SourceBudget.value(default: "leer") { "da" }
        #expect(value == "da")
        // The form without a result also runs through normally.
        await SourceBudget.run { }
    }

    /// The forms of `budget:` the seam itself writes: its two declarations
    /// and the one hand-through.
    nonisolated static let seamForms = ["budget: Double = seconds,", "budget: Double = SourceBudget.seconds,",
                                        "budget: budget,"]

    /// Every `budget:` in a file that speaks to the surface budget, apart
    /// from the seam's own forms: a caller that sets its own budget.
    nonisolated static func ownBudgets(in text: String) -> Int {
        let code = SyncContractFenceTests.stripped(text)
        guard code.contains("SourceBudget") || code.contains("ListenAgainFetch") else { return 0 }
        return code.split(separator: "\n").reduce(0) { count, line in
            var rest = String(line)
            for form in seamForms { rest = rest.replacingOccurrences(of: form, with: "") }
            return count + rest.components(separatedBy: "budget:").count - 1
        }
    }

    @Test("the app waits the same budget everywhere, only the witnesses shorten it", .needsTheSources)
    func theAppKeepsOneBudget() {
        let files = ProjectFileIntegrityTests.sourceTexts()
        #expect(files.contains { $0.text.contains("SourceBudget.value(") }, "der Zaun hat keinen Rufer des Budgets gelesen")
        let found = files.filter { Self.ownBudgets(in: $0.text) > 0 }.map(\.name)
        // An open waits shorter for the detail of a title it keeps, as every
        // tap does.
        #expect(found == ["PlayerCoordinator.swift"], "eine eigene Frist in der App: \(found)")
        #expect(Self.ownBudgets(in: "func f() async { _ = await SourceBudget.value(default: 0,\n  budget: 1) { 2 } }") == 1,
                "der Zaehler sieht eine eigene Frist auch ueber einen Umbruch")
        #expect(Self.ownBudgets(in: "func f() async { await ListenAgainFetch.shared.fetch(ids, budget: 9, onLate: g) { _ in true } }") == 1)
        #expect(Self.ownBudgets(in: "static func value(budget: Double = seconds,\n x: Int) { SourceBudget.run { } }") == 0,
                "die Deklaration der Naht ist keine eigene Frist")
        #expect(Self.ownBudgets(in: "func lookup(uuids: [String], budget: Int) {}") == 0,
                "eine Datei ohne das Budget der Flaechen zaehlt nicht")
    }
}
#endif
