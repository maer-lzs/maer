// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The union of the bars of the free catalogues is carried forward per
/// answer instead of built anew from every source's bars, and the bars are
/// written once per pass.
@MainActor
@Suite(.serialized)
struct BarUnionTests {
    private func home() throws -> (Ablage, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("bar-union-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (Ablage(directory: directory), directory)
    }

    @Test("the union after one change keeps every id some set still holds, and only those")
    func theUnionAfterAChange() {
        let union: Set<String> = ["x", "y", "n"]
        let none: Set<String> = ["n"]
        #expect(BarUnion.after(union: union, bySource: ["a": ["x", "y", "z"], "b": ["y"]], noSource: none,
                               added: ["z"], removed: []) == ["x", "y", "z", "n"], "a new bar did not come in")
        #expect(BarUnion.after(union: union, bySource: ["a": ["x", "y"], "b": ["y"]], noSource: none,
                               added: ["y"], removed: []) == union, "a bar another source holds changed the union")
        #expect(BarUnion.after(union: union, bySource: ["a": ["y"], "b": ["y"]], noSource: none,
                               added: [], removed: ["x"]) == ["y", "n"], "a bar only this source held did not fall")
        #expect(BarUnion.after(union: union, bySource: ["a": ["x"], "b": ["y"]], noSource: none,
                               added: [], removed: ["y"]) == union, "a bar another source holds too fell")
        #expect(BarUnion.after(union: ["x", "n"], bySource: ["a": ["x"]], noSource: ["n"],
                               added: [], removed: ["n"]) == ["x", "n"], "a bar of no known source fell while it stands there")
        #expect(BarUnion.after(union: ["x", "n"], bySource: ["a": ["x"]], noSource: [],
                               added: [], removed: ["n"]) == ["x"], "a lift that took the bar out of the bars of no source left it")
        #expect(BarUnion.after(union: union, bySource: ["a": ["x", "y"], "b": ["y"]], noSource: none,
                               added: [], removed: []) == union, "an empty change changed the union")
    }

    /// A small fixed generator, so the sequence is the same in every run.
    private struct Draws {
        var state: UInt64
        mutating func next(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(bound))
        }
    }

    @Test("after every one of 500 mixed answers the bars are the union a whole rebuild gives")
    func theCarriedUnionEqualsTheRebuild() async throws {
        let (ablage, directory) = try home()
        defer { try? FileManager.default.removeItem(at: directory) }
        // Bars of the old form, of no known source, so lifts can take them out.
        try await ablage.save(FreeCatalogProvider.BarsDocument(bars: ["p0", "p1", "p2", "p3"], sources: nil, bySource: nil),
                              name: FreeCatalogProvider.barsDocument)
        let sources = ["librivox", "archive-buch", "otr"]
        let provider = FreeCatalogProvider(ablage: ablage, enabledSources: { Set(sources) })
        var draws = Draws(state: 41)
        let pool = (0..<12).map { "p\($0)" }
        var differing: [Int] = []
        for step in 0..<500 {
            let source = sources[draws.next(sources.count)]
            let barred = Set((0..<draws.next(4)).map { _ in pool[draws.next(pool.count)] })
            let lifted = Set((0..<draws.next(3)).map { _ in pool[draws.next(pool.count)] }).subtracting(barred)
            provider.indexAnswered(source: source, barred: barred, lifted: lifted, whole: draws.next(2) == 0)
            if provider.barredNow != provider.barredRebuilt { differing.append(step) }
        }
        #expect(differing.isEmpty, "the carried bars differ from the rebuild after the answers \(differing.prefix(12))")
    }

    @Test("2000 rows answered one by one build no whole union, and an answer that changes nothing writes nothing")
    func rowsBuildNoWholeUnion() async throws {
        let (ablage, directory) = try home()
        defer { try? FileManager.default.removeItem(at: directory) }
        let provider = FreeCatalogProvider(ablage: ablage, enabledSources: { ["librivox"] })
        provider.indexAnswered(source: "librivox")
        await provider.awaitPendingSave()
        let rebuilds = provider.unionRebuilds
        for row in 0..<2000 {
            provider.indexAnswered(source: "librivox", barred: ["row-\(row)"], whole: false)
        }
        #expect(provider.unionRebuilds == rebuilds, "the rows built the whole union \(provider.unionRebuilds - rebuilds) times")
        await provider.awaitPendingSave()
        let saves = provider.barSaves
        provider.indexAnswered(source: "librivox", barred: ["row-7"], whole: false)
        await provider.awaitPendingSave()
        #expect(provider.barSaves == saves, "an answer that changed nothing wrote the bars")
        #expect(provider.barredNow.count == 2000)
    }

    @Test("many answers in one turn write the bars once, with the bars at the moment of the write")
    func manyAnswersWriteOnce() async throws {
        let (ablage, directory) = try home()
        defer { try? FileManager.default.removeItem(at: directory) }
        let provider = FreeCatalogProvider(ablage: ablage, enabledSources: { ["librivox"] })
        provider.indexAnswered(source: "librivox")
        await provider.awaitPendingSave()
        let saves = provider.barSaves
        for row in 0..<50 {
            provider.indexAnswered(source: "librivox", barred: ["turn-\(row)"], whole: false)
        }
        #expect(provider.barSaves == saves + 1, "one turn wrote the bars \(provider.barSaves - saves) times")
        await provider.awaitPendingSave()
        let written = try #require(ablage.loadNow(FreeCatalogProvider.BarsDocument.self, name: FreeCatalogProvider.barsDocument).value)
        #expect(Set(written.bars) == provider.barredNow, "the document holds the bars of an earlier moment")
        #expect(Set((0..<50).map { "turn-\($0)" }).isSubset(of: Set(written.bars)), "an answer after the enqueue is missing")
        provider.indexAnswered(source: "librivox", barred: ["after"], whole: false)
        await provider.awaitPendingSave()
        #expect(provider.barSaves == saves + 2, "an answer after the write was not written")
    }
}
#endif
