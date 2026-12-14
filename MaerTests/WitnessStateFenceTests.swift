// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A witness reads only state it set itself. The app's store outlives a
/// run, so a witness that reads it without setting it measures what an
/// earlier run left on the simulator.
@MainActor
struct WitnessStateFenceTests {
    /// Every test file with its lines, comment lines blanked so a site keeps
    /// its line number; this file and the rig file are left out, their
    /// strings name what the fences count.
    private static func testTexts() throws -> [(name: String, lines: [String])] {
        try SourceTree.files(under: SourceTree.root.appendingPathComponent("MaerTests"))
            .filter { $0.pathExtension == "swift" && !["WitnessStateFenceTests.swift", "WitnessState.swift"].contains($0.lastPathComponent) }
            .map { file in
                (file.lastPathComponent, try SourceTree.text(file).components(separatedBy: "\n").map {
                    $0.trimmingCharacters(in: .whitespaces).hasPrefix("//") ? "" : $0
                })
            }
    }

    @Test("the app's coordinator keeps the app's Up Next and context")
    func theAppKeepsItsQueue() {
        let coordinator = CoordinatorRig.theApps(provider: MockProvider())
        #expect(coordinator.orders === PlayQueue.shared && coordinator.context === PlaybackContext.shared)
    }

    @Test("the coordinator of a witness holds an Up Next and a context of its own")
    func theRigHoldsItsOwn() {
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        #expect(coordinator.orders !== PlayQueue.shared && coordinator.context !== PlaybackContext.shared)
    }

    /// Counts the occurrences of `PlayerCoordinator(` in the tests, not its
    /// declaration: a witness builds a coordinator only through the rig.
    @Test("Fence: a witness builds a coordinator only through the rig", .needsTheSources)
    func coordinatorsComeFromTheRig() throws {
        var sites: [String] = []
        for (name, lines) in try Self.testTexts() {
            for (index, line) in lines.enumerated() where line.contains("PlayerCoordinator(") {
                sites.append("\(name):\(index + 1)")
            }
        }
        #expect(sites.isEmpty, "\(sites.count) coordinators built past the rig: \(sites.prefix(12))")
    }

    /// Counts occurrences, not declarations: a line of a test that requires
    /// stored state to be absent (`#require(` with `== nil`), where stored
    /// state is `UserDefaults.standard`, `MaerSyncAccess.stored()` or a read
    /// of the keychain (`KeychainStore.`). A witness clears what it needs
    /// absent and puts it back; it never asks an earlier run to have left
    /// nothing.
    @Test("Fence: no witness requires stored state to be absent", .needsTheSources)
    func noRequirementOnAbsentState() throws {
        let stored = ["UserDefaults.standard", "MaerSyncAccess.stored()", "KeychainStore."]
        var sites: [String] = []
        for (name, lines) in try Self.testTexts() {
            for (index, line) in lines.enumerated()
            where line.contains("#require(") && line.contains("== nil") && stored.contains(where: line.contains) {
                sites.append("\(name):\(index + 1)")
            }
        }
        #expect(sites.isEmpty, "\(sites)")
    }

    @Test("Fence: the conflict witness resolves on a rest of its own, never the app's shelf", .needsTheSources)
    func theConflictWitnessHasItsOwnRest() throws {
        let text = SyncContractFenceTests.stripped(try SourceTree.text(
            SourceTree.root.appendingPathComponent("MaerTests/GPodderConflictResolutionTests.swift")))
        let calls = text.components(separatedBy: "applyConflictResolution(").dropFirst()
        #expect(!calls.isEmpty && calls.allSatisfy { $0.prefix(200).contains("rest:") },
                "a resolution in the witness reads the app's resting shelf")
    }
}
#endif
