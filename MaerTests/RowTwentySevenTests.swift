// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The foreign import locks its buttons only while it applies a library it
/// has: no way out of `apply()` leaves the lock set.
struct ForeignImportLockFenceTests {
    @Test("Fence: no return between setting the import's lock and releasing it", .needsTheSources)
    func theLockIsReleasedOnEveryExit() throws {
        let sheet = SyncContractFenceTests.stripped(try SourceTree.text(
            SourceTree.root.appendingPathComponent("Sources/Views/Podcasts/ForeignImportSheet.swift")))
        let apply = sheet.components(separatedBy: "private func apply()").dropFirst().first ?? ""
        let locked = apply.components(separatedBy: "isApplying = true").dropFirst().first?
            .components(separatedBy: "isApplying = false").first ?? ""
        #expect(!locked.isEmpty, "apply() no longer sets and releases its lock")
        #expect(!locked.contains("return"), "a way out of apply() leaves Cancel, Apply and the swipe locked")
    }
}

/// A row of radio stations with a core: the core takes at most its seats,
/// the fill keeps its minimum, and one weighted draw serves both pots.
struct RadioCoreSeatsTests {
    private static func rb(_ id: String, votes: Int) -> RadioStation {
        RadioStation(id: "radio:rb:\(id)", name: id, streamURL: "https://s/\(id)", countryCode: "DE", votes: votes)
    }
    private static let core = (1...6).map { rb("core\($0)", votes: 10) }
    private static let votes = (1...20).map { rb("vote\($0)", votes: 1000 - $0) }
    private static let seed = RadioRotation.seed(day: 20_261_214, countryCode: "DE")

    private static func coreCount(limit: Int) -> Int {
        RadioRotation.composeWithCore(core: core, votes: votes, clicktrend: [], seed: seed, limit: limit)
            .filter { $0.id.hasPrefix("radio:rb:core") }.count
    }

    @Test("a short row gives the core only its seats, the fill keeps its minimum")
    func theCoreTakesOnlyItsSeats() {
        #expect(Self.coreCount(limit: 5) == 1, "the core took the socket's three seats beside a fill of four")
        #expect(Self.coreCount(limit: 7) == 3)
    }

    /// The rows of today, taken from the code before the change: one draw
    /// for both pots must draw the same numbers in the same order.
    @Test("the rows of today stay as they are")
    func theRowsOfTodayStay() {
        let withCore = RadioRotation.composeWithCore(core: Self.core, votes: Self.votes, clicktrend: [],
                                                     seed: Self.seed, limit: 12).map(\.id)
        let coreless = RadioRotation.compose(votes: Self.votes, clicktrend: Array(Self.votes.reversed().prefix(8)),
                                             seed: Self.seed, limit: 10).map(\.id)
        #expect(withCore == Self.todayWithCore)
        #expect(coreless == Self.todayCoreless)
    }
    private static let todayWithCore = ["core1", "core2", "core3", "core5", "core6", "core4",
                                        "vote9", "vote2", "vote6", "vote10", "vote5", "vote4"].map { "radio:rb:\($0)" }
    private static let todayCoreless = ["vote20", "vote19", "vote18", "vote15", "vote14",
                                        "vote2", "vote8", "vote4", "vote1", "vote6"].map { "radio:rb:\($0)" }
}

#endif
