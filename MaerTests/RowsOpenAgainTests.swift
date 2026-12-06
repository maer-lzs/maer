// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The library opens its rows once and keeps the task. A task that gave
/// nil (the database could not be opened) stayed, and every later call got
/// nil without trying again for the rest of the process.
struct RowsOpenAgainTests {
    @Test("an opening that gave nothing is asked again", .needsTheSources)
    func aFailedOpeningIsAskedAgain() throws {
        let model = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/LibraryViewModel.swift"))
        let body = model.components(separatedBy: "private func openRows() async -> LibraryRowStore? {").dropFirst().first?
            .components(separatedBy: "\n    }\n").first ?? ""
        #expect(body.contains("if let rowsOpening, let rows = await rowsOpening.value { return rows }"))
        #expect(body.contains("if rows == nil { rowsOpening = nil }"))
    }
}
#endif
