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

    @Test("Fence: the weighted draw stands once", .needsTheSources)
    func oneDraw() throws {
        let models = SyncContractFenceTests.stripped(try SourceTree.text(
            SourceTree.root.appendingPathComponent("Sources/Models/RadioModels.swift")))
        #expect(models.components(separatedBy: "pick -= weight").count - 1 == 1, "the weighted draw is written twice")
    }
}

/// A task of a view writes only its own answer: SwiftUI cancels the task of
/// an old `id`, but a call that does not check the cancel returns and
/// writes, and an old answer can land after the new one.
struct StandingTaskFenceTests {
    /// The lines of `text` where a `.task(id:)` writes state after an
    /// `await` without `Task.isCancelled` or `checkCancellation` before it
    /// in the same task. The form it knows: `name = await …` or
    /// `name = try await …` inside the braces of `.task(id:)`.
    static func staleWrites(in text: String) -> [Int] {
        let lines = text.components(separatedBy: "\n")
        var found: [Int] = []
        for (start, line) in lines.enumerated() where line.contains(".task(id:") {
            var depth = 0
            var checked = false
            for index in start..<min(start + 60, lines.count) {
                let current = lines[index]
                depth += current.filter { $0 == "{" }.count - current.filter { $0 == "}" }.count
                if current.contains("isCancelled") || current.contains("checkCancellation") { checked = true }
                let trimmed = current.trimmingCharacters(in: .whitespaces)
                if !checked, trimmed.range(of: #"^[A-Za-z_][\w.]* = (try )?await "#, options: .regularExpression) != nil {
                    found.append(index + 1)
                }
                if index > start, depth <= 0 { break }
            }
        }
        return found
    }

    @Test("the fence finds a write after await without the check, and passes one with it")
    func theFenceKnowsItsForm() {
        let wrong = """
            .task(id: token) {
                groups = await Model.groupsOffMain(entries)
            }
            """
        let right = """
            .task(id: token) {
                let fresh = await Model.groupsOffMain(entries)
                guard !Task.isCancelled else { return }
                groups = fresh
            }
            """
        #expect(Self.staleWrites(in: wrong) == [2], "the deliberately wrong probe passes the fence")
        #expect(Self.staleWrites(in: right).isEmpty)
    }

    @Test("Fence: no task of a view writes its answer after await without asking whether it was cancelled", .needsTheSources)
    func everyTaskWritesOnlyItsOwnAnswer() throws {
        var offenders: [String] = []
        for file in SourceTree.files(under: SourceTree.root.appendingPathComponent("Sources"))
        where file.pathExtension == "swift" {
            let lines = Self.staleWrites(in: SyncContractFenceTests.stripped(try SourceTree.text(file)))
            offenders += lines.map { "\(SourceTree.relativePath(of: file)):\($0)" }
        }
        #expect(offenders.isEmpty, "a task writes an answer that may be older than the one on screen: \(offenders)")
    }
}
#endif
