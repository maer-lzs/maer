// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// After a move into the rows the old keys leave the defaults: the app's
/// standard defaults off the main thread, in a function that takes them
/// itself (no box of the defaults crosses), a witness's own at once.
@MainActor
struct CarrierMoveClearingTests {
    @Test("the app's standard defaults are cleared off the main thread, a witness's own at once")
    func theRuleChoosesThePlace() {
        #expect(CarrierMoveClearing.place(isStandard: true) == .offMain, "the app walks its whole defaults on the main thread")
        #expect(CarrierMoveClearing.place(isStandard: false) == .here)
    }

    /// The app's way, through the standard defaults with keys of its own:
    /// set before, gone after the move, cleaned up whatever happens.
    @Test("a move through the standard defaults clears its old keys and sets its mark")
    func aMoveThroughTheStandardDefaults() async throws {
        let tag = UUID().uuidString
        let owner = "zzMoveOwner.\(tag)", marker = "zzMoveMarker.\(tag)", moved = "zzMoveMoved.\(tag)"
        let defaults = UserDefaults.standard
        defer { for key in [owner, marker, moved] { defaults.removeObject(forKey: key) } }
        let spec = CarrierRowsSpec(table: "carrier_stand", label: "ZZMOVE", legacyOwners: [owner], legacyScopedOwners: [],
                                   legacyTokens: [marker], legacyScopedVersions: [], movedKey: moved)
        defaults.set(try JSONEncoder().encode(["rss:a": [10.0, 1_000]]), forKey: owner)
        defaults.set("m", forKey: marker)
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("move-\(tag).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let rows = CarrierRows<[Double]>(spec: spec, database: MaerDatabase(path: path), defaults: defaults)
        // The first access starts the move.
        #expect(rows.rows(owner) == ["rss:a": [10.0, 1_000]], "the blob did not move into the rows")
        await rows.awaitPendingWrites()
        #expect(defaults.object(forKey: owner) == nil && defaults.object(forKey: marker) == nil, "the old keys stayed")
        #expect(defaults.bool(forKey: moved), "the move set no mark")
    }
}

struct CarrierMoveClearingFenceTests {
    @Test("Fence: no box of the defaults crosses to the clearing; it takes the standard defaults itself", .needsTheSources)
    func noBoxCrosses() throws {
        let rows = SyncContractFenceTests.stripped(try SourceTree.text(
            SourceTree.root.appendingPathComponent("Sources/Storage/CarrierRows.swift")))
        let clearing = rows.components(separatedBy: "func clearOffMain(").dropFirst().first?
            .components(separatedBy: "\n    }").first ?? ""
        #expect(!rows.contains("DefaultsHandoff") && !clearing.contains("UserDefaults") && clearing.contains(".standard")
                && rows.contains("CarrierMoveClearing.place(isStandard:"),
                "the defaults cross to another thread in a box")
    }
}
#endif
