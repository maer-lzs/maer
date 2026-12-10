// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The four CloudKit carriers share one round: the loop over the pages of
/// a zone and the request for its silent push are written once, in
/// `CloudZoneRound`, and every carrier runs them through it. A carrier
/// that asks its zone for pages or for the push on its own has a loop of
/// its own again. Comment lines do not count.
struct CloudZoneRoundFenceTests {
    nonisolated static let home = "CloudZoneRound.swift"

    /// Per file, the non-comment lines that contain the token.
    nonisolated static func places(of token: String) throws -> [String: Int] {
        var out: [String: Int] = [:]
        for file in ProjectFileIntegrityTests.sourceFiles() {
            let count = MaerSyncDoorFenceTests.lines(naming: token, in: try SourceTree.text(file))
            if count > 0 { out[file.lastPathComponent, default: 0] += count }
        }
        return out
    }

    @Test("Fence: the zone is asked for pages and for its push in one place, the shared round", .needsTheSources)
    func oneRoundAsksTheZone() throws {
        let pages = try Self.places(of: "database.changes(since:")
        #expect(pages == [Self.home: 1], "the loop over the pages stands in: \(pages)")
        let push = try Self.places(of: "database.ensureSubscription()")
        #expect(push == [Self.home: 1], "the request for the push stands in: \(push)")
    }
}
#endif
