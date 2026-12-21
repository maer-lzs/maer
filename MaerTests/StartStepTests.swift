// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The steps of a cold start that measured long on the main thread: their
/// names, their log line and their counter.
@MainActor
@Suite(.serialized)
struct StartStepTests {
    @Test("the steps of a start carry fixed names of letters only, each once")
    func theStepsHaveFixedNames() {
        let names = PerfSignpost.StartStep.allCases.map(\.rawValue)
        #expect(names.count == 4, "\(names)")
        #expect(Set(names).count == names.count, "a name stands twice: \(names)")
        #expect(names.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isLetter) }, "\(names)")
    }

    @Test("the line of a step names the step, its milliseconds, its call and the size it built")
    func theLineOfAStep() {
        #expect(StartLine.text(step: "settleBars", ms: 12, call: 3, size: 4500)
                == "STARTUP step=settleBars ms=12 call=3 size=4500")
        #expect(StartLine.text(step: "artworkSweep", ms: 5, call: 1, size: nil)
                == "STARTUP step=artworkSweep ms=5 call=1")
    }

    @Test("every union of the bars counts as a step of the start")
    func everyUnionOfTheBarsCounts() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("start-step-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let provider = FreeCatalogProvider(ablage: Ablage(directory: directory), enabledSources: { ["librivox"] })
        let before = PerfSignpost.startCalls(.settleBars)
        provider.indexAnswered(source: "librivox", barred: ["start-step-a", "start-step-b"])
        #expect(PerfSignpost.startCalls(.settleBars) >= before + 1, "the union was built without being counted")
    }
}
#endif
