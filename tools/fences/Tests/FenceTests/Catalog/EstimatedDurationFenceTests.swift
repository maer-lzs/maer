// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// A title may start on estimated durations. A stand counted over them
    /// names another place in the book, and it travels to other devices.
    @Suite struct EstimatedDurationFenceTests {
        /// The files that write a stand they did not count from durations:
        /// they carry one that stands already, or mark a podcast episode,
        /// whose source estimates nothing.
        static let carriers: [String: String] = [
            "Sources/UITestSeed.swift": "seeds of a journey",
            "Sources/Models/StandPerson.swift": "a stand of a podcast episode as it stands, with its person's number",
            "Sources/Networking/PodcastCloudSync.swift": "a stand of another device",
            "Sources/Networking/PodcastServerSave.swift": "the player's stand of a podcast episode, carried to the same episode on its server",
            "Sources/Providers/PodcastSubscriptions.swift": "a stand under a new name, or from another app",
            "Sources/Providers/FreeCatalogProvider.swift": "a stand of an album carried to its song",
            "Sources/Views/Podcasts/PodcastPlayState.swift": "a mark on a podcast episode",
        ]

        static let questions = ["StandWrite.allowed(", "resolveDurations(", "case .estimatedDurations:"]

        /// Whether the first body in a text is still open at its end.
        static func isOpen(_ text: Substring) -> Bool {
            var depth = 0
            for sign in text {
                if sign == "{" { depth += 1 }
                if sign == "}" { depth -= 1; if depth == 0 { return false } }
            }
            return depth > 0
        }

        /// The writes of a stand whose function did not ask before.
        static func unasked(in code: String) -> [String] {
            code.matches(of: #/ListeningStore\.(?:record|store|storeMark)\(/#).compactMap { hit in
                let before = code[..<hit.range.lowerBound]
                // The function around the write: one inside it that ended
                // before the write has closed its braces again.
                var start = before.endIndex
                while let head = before[..<start].range(of: "func ", options: .backwards) {
                    start = head.lowerBound
                    if isOpen(before[start...]) { break }
                }
                let body = before[(start == before.endIndex ? before.startIndex : start)...]
                return questions.contains(where: { body.contains($0) }) ? nil
                    : "writes a stand unasked in \(body.prefix(60).split(separator: "\n").first ?? "")"
            }
        }

        @Test("whoever counts a stand asks first whether the durations are real")
        func everyWriterAsks() throws {
            let files = try Tree.shared.sources()
            let player = try files.at("Sources/ViewModels/PlayerViewModel.swift")
            try Fence.wholeSet(files, offenders: [
                player.appending("\nfunc note() { ListeningStore.record(id, position: 1, duration: 2, atMs: 3, epoch: nil) }"),
                TreeFile(path: "Sources/Views/X.swift", text: "func mark() { ListeningStore.store(id, entry: [1, 2], epoch: nil) }"),
                try files.at("Sources/Views/Podcasts/PodcastPlayState.swift").replacing("ListeningStore.storeMark(", with: "record("),
            ]) { files in
                var found: [String] = []
                for file in files where Self.carriers[file.path] == nil {
                    found += Self.unasked(in: file.code).map { "\(file.path): \($0)" }
                }
                // A carrier that writes no more goes from the list.
                for path in Self.carriers.keys.sorted() {
                    let writes = files.contains { $0.path == path && $0.code.contains(#/ListeningStore\.(?:record|store|storeMark)\(/#) }
                    if !writes { found.append("\(path) carries no stand any more") }
                }
                return found
            }
        }

        /// The line of the player and what VoiceOver hears of it.
        static let line = OneDecision(
            "RemainingLine.whole(",
            in: "Sources/Models/DurationText.swift",
            askedIn: ["Sources/Views/PlayerView.swift": ["RemainingLine.whole(estimated: viewModel.durationsEstimated, left: Text(verbatim: left), line: remainingLine(form, left: left, end: estimatedFinishTime(at: time)))"]])

        @Test("the player asks the one rule whether it names the end of the whole, with its own answer")
        func theLineAsksTheOneRule() throws {
            try Fence.decision(Self.line, in: Tree.shared.sources())
        }

        /// The plan of a sync round decides on what it is told.
        @Test("the plan of a sync round is told whether the durations are real")
        func thePlanIsToldTheTruth() throws {
            let sync = try Tree.shared.file("Sources/ViewModels/PlayerViewModel+Sync.swift")
            let told = "durationsEstimated: !StandWrite.allowed(itemId: item.id, provider: provider) || durationsEstimated,"
            Fence.eachFile([sync], offenders: [sync.replacing(told, with: "durationsEstimated: false,")]) { file in
                let parts = file.squeezed.components(separatedBy: "durationsEstimated:").count - 1
                return parts == 1 && file.squeezed.contains(told) ? [] : ["a plan told otherwise"]
            }
        }

        /// Declared only in the extension, the default would answer for every
        /// source the player holds as `any AudioProvider`.
        @Test("what an extension of a source answers by default, the protocol requires")
        func theQuestionsAreRequired() throws {
            let source = try Tree.shared.file("Sources/Providers/AudioProvider.swift")
            Fence.eachFile([source], offenders: [
                source.replacing("func estimatesDurations(itemId: String, beforeTrack index: Int) -> Bool\n", with: "\n"),
                source.replacing("func resolveDurations(itemId: String) async -> Bool\n", with: "\n"),
            ]) { file in
                let parts = file.squeezed.components(separatedBy: "extension AudioProvider {")
                guard parts.count >= 2, let required = parts.first?.components(separatedBy: "protocol AudioProvider:").last else {
                    return ["no protocol and extension by these names"]
                }
                return ["func estimatesDurations(itemId: String, beforeTrack index: Int) -> Bool", "func resolveDurations(itemId: String) async -> Bool"]
                    .filter { !required.contains($0) }.map { "only the extension answers \($0)" }
            }
        }
    }
}
