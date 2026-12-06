// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A stock run keeps what it reached after every slice. The service is on
/// the main actor, and it read and wrote the whole stock (tens of thousands
/// of entries) there for each slice: a hang per slice while a page scrolled.
/// The partial keep runs off the main actor, one slice after the other.
struct PartialStockOffMainTests {
    @Test("the partial keep of a stock run reads and writes off the main actor and is awaited", .needsTheSources)
    func thePartialKeepIsOffMain() throws {
        let service = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/CatalogStockService.swift"))
        let body = service.components(separatedBy: "private func keepPartial(surface: String, entries: [CatalogStockEntry], cursor: String?) async {")
            .dropFirst().first?.components(separatedBy: "\n    }\n").first ?? ""
        #expect(body.contains("await Self.partialWrittenOffMain("), "the partial keep runs on the main actor")
        #expect(service.contains("@concurrent nonisolated private static func partialWrittenOffMain("))
        #expect(service.contains("await keepPartial(surface: surface, entries: entries, cursor: cursor)"))
    }
}
#endif
