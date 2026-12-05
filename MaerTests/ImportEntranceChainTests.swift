// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The foreign import has two entrances, the podcast settings and the
/// guide pages of Next Steps. A device found the second one failing; its
/// journey runs on request only, since the small suite holds ten ways. This
/// witness runs always: both entrances hang the one `ForeignImportEntries`
/// and read the file through the one `ForeignImportReading.read`, so the
/// preview and Apply are the same sheet with the same reader.
struct ImportEntranceChainTests {
    static let entrances = ["Sources/Views/PodcastSourceView.swift", "Sources/Views/NextStepsView.swift"]

    /// Whether a view's text hangs the one entry modifier once and reads
    /// through the one reader.
    static func usesTheOneChain(_ text: String) -> Bool {
        text.components(separatedBy: ".modifier(ForeignImportEntries(").count - 1 == 1
            && text.contains("await ForeignImportReading.read(result, source: source)")
            && !text.contains(".fileImporter(")
            && !text.contains("PodcastImport.readLibrary(")
    }

    @Test("the rule names an entrance that brings its own picker or reader")
    func theRuleSeesADifferentChain() {
        let same = ".modifier(ForeignImportEntries(\n onPick: { result, source in let read = await ForeignImportReading.read(result, source: source) }"
        let ownPicker = same + "\n.fileImporter(isPresented: $x, allowedContentTypes: [.data]) { _ in }"
        let ownReader = ".modifier(ForeignImportEntries(\n onPick: { result, source in PodcastImport.readLibrary(source: source, at: url) }"
        #expect(Self.usesTheOneChain(same))
        #expect(!Self.usesTheOneChain(ownPicker))
        #expect(!Self.usesTheOneChain(ownReader))
        #expect(!Self.usesTheOneChain(same + same), "the modifier hung twice")
    }

    @Test("both entrances of the foreign import use the one chain: one entry modifier, one reader, the one sheet", .needsTheSources)
    func bothEntrancesUseTheOneChain() throws {
        for path in Self.entrances {
            let text = try SourceTree.text(SourceTree.root.appendingPathComponent(path))
            #expect(Self.usesTheOneChain(text), "\(path)")
        }
        let sheet = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Views/Podcasts/ForeignImportSheet.swift"))
        #expect(sheet.contains("struct ForeignImportEntries: ViewModifier"))
        #expect(sheet.components(separatedBy: ".fileImporter(").count - 1 == 1, "the one picker of both entrances")
    }

    @Test("the journey through Next Steps stands on request, outside the small suite", .needsTheUITests)
    func theJourneyStandsOnRequest() throws {
        let journeys = try SourceTree.text(SourceTree.root.appendingPathComponent("MaerUITests/OnRequestJourneys.swift"))
        #expect(journeys.contains("func testForeignImportFromTheNextSteps()"))
        let small = try SourceTree.text(SourceTree.root.appendingPathComponent("MaerUITests/MaerUITests.swift"))
        #expect(!small.contains("func testForeignImportFromTheNextSteps()"), "the way went back into the small suite")
    }
}
#endif
