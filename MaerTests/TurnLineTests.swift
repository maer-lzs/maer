// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The line of the stream planner and of the sizing gate is one value
/// type, `TurnLine`: counted places, the waiting in the order they came,
/// a jump by key, a waiter that gives up, and the line let go at a stop.
struct TurnLineTests {
    @Test("neither the planner nor the gate keeps a line of its own", .needsTheSources)
    func oneLine() throws {
        let planner = SyncContractFenceTests.stripped(try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/StreamPlanner.swift")))
        let gate = SyncContractFenceTests.stripped(try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/SizingGate.swift")))
        #expect(!planner.contains("private var turns:"), "the planner keeps its own line")
        #expect(!gate.contains("private var waiting:"), "the gate keeps its own line")
    }
}
#endif
