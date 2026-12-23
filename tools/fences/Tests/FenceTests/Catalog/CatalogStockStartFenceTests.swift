// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What the kept catalogue stocks need at the start of the app hangs on
    /// one call each: without it no run starts and an old stock stays, and
    /// nothing else would show it.
    @Suite struct CatalogStockStartFenceTests {
        static let calls = ["CatalogStockService.shared.startRuns()", "CatalogStockStore.shared.removeRetired()"]
        static let start = ["Sources/MaerApp.swift", "Sources/ViewModels/AppHousekeeping.swift"]

        @Test("the start of the app calls each step of the catalogue stocks exactly once, and the runs not in the test host")
        func theStartCallsEachStepOnce() throws {
            let files = try Tree.shared.files(Self.start)
            let app = try files.at(Self.start[0]), housekeeping = try files.at(Self.start[1])
            try Fence.wholeSet(files, offenders: [
                app.replacing(Self.calls[1], with: "()"),
                app.appending("\nfunc again() { CatalogStockStore.shared.removeRetired() }"),
                housekeeping.replacing(Self.calls[0], with: "()"),
                housekeeping.replacing("if !Self.catalogRunsMustStaySilent {", with: "if true {"),
            ]) { files in
                var found = Self.calls.compactMap { call -> String? in
                    let count = files.reduce(0) { $0 + $1.squeezed.components(separatedBy: call).count - 1 }
                    return count == 1 ? nil : "\(call): \(count) calls"
                }
                let guarded = "if !Self.catalogRunsMustStaySilent { Task { await \(Self.calls[0]) } }"
                if !(try files.at(Self.start[1]).squeezed.contains(guarded)) { found.append("the runs start in the test host too") }
                return found
            }
        }
    }
}
