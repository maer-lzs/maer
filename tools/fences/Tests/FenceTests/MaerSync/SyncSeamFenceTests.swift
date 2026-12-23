// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What every place of the sources does the same way when an entry
    /// travels, a carrier writes or a run leaves its line.
    @Suite struct SyncSeamFenceTests {
        static func count(_ forms: [String], in code: String) -> Int {
            forms.reduce(0) { $0 + code.components(separatedBy: $1).count - 1 }
        }

        // MARK: The seam of a travelling entry

        /// A `LibraryItem(` whose initializer names `media: nil` on the same
        /// line or the next two.
        static func stubs(in file: TreeFile) -> [String] {
            let lines = file.code.components(separatedBy: "\n")
            return lines.indices.filter { lines[$0].contains("LibraryItem(") }
                .filter { lines[$0...min($0 + 2, lines.count - 1)].joined(separator: "\n").contains("media: nil") }
                .map { "a catalogue stub built past the seam: \(lines[$0].trimmingCharacters(in: .whitespaces))" }
        }

        @Test("a catalogue stub arises only in the seam of the travelling entries")
        func stubOnlyInTheSeam() throws {
            let files = try Tree.shared.shipped().filter { $0.name != "SyncCarried.swift" }
            let offender = TreeFile(path: "Sources/X.swift", text: "let x = LibraryItem(\n    id: id,\n    media: nil, addedAt: nil)")
            Fence.eachFile(files, offenders: [offender]) { Self.stubs(in: $0) }
            #expect(Self.stubs(in: TreeFile(path: "Sources/X.swift", text: "let x = LibraryItem(id: id, media: detail.media)")).isEmpty)
        }

        @Test("views and view models ask the resolver, never the list of prefixes")
        func viewsAskTheResolver() throws {
            let question = "FreeCatalog.allPrefixes"
            Fence.eachFile(try Tree.shared.files(in: ["Sources/Views", "Sources/ViewModels"]),
                           offenders: [TreeFile(path: "Sources/Views/X.swift", text: "if \(question).contains(where: id.hasPrefix) { }")]) { file in
                file.code.contains(question) ? ["spells the catalogue prefixes"] : []
            }
        }

        /// The calls that take a snapshot of a title, and whether each hands
        /// in the paid state of its feed.
        static func snapshots(in file: TreeFile) -> [Bool] {
            let text = file.squeezed
            return text.ranges(of: "SyncCarried.snapshot(").map { call in
                var depth = 1
                let arguments = text[call.upperBound...].prefix { character in
                    if character == "(" { depth += 1 }
                    if character == ")" { depth -= 1 }
                    return depth > 0
                }
                return arguments.contains("premium: ") && arguments.contains("feedPaidState(of: ")
            }
        }

        /// Left out, the paid state reads as unknown, and the picture of an
        /// open feed stays home.
        @Test("every snapshot of a travelling title hands in the paid state of its feed")
        func everySnapshotHandsInThePaidState() throws {
            let bare = TreeFile(path: "Sources/X.swift", text: "let a = SyncCarried.snapshot(forId: id, known: item(id), coverURL: cover)\nlet premium: Bool? = feedPaidState(of: id)")
            let files = try Tree.shared.shipped()
            Fence.eachFile(files, offenders: [bare]) { file in
                Self.snapshots(in: file).filter { !$0 }.map { _ in "a snapshot without the paid state" }
            }
            #expect(files.contains { !Self.snapshots(in: $0).isEmpty }, "the reader finds no snapshot")
        }

        // MARK: The room of the key-value store

        /// The writers that may go without a reckoning, with the reason.
        static let unreckoned: [String: (count: Int, reason: String)] = [
            "ClaimCarrier.swift": (1, "a claim of a few hundred bytes every ten seconds; reckoning the whole store each beat costs more than the claim, and the store's refusal reaches CloudQuotaWatch.note"),
        ]

        @Test("every writer to the key-value store reckons the room before it writes, the exception is counted")
        func everyKeyValueWriterReckonsFirst() throws {
            let writes = ["store.set(", "cloud.set("], reckonings = ["RoomLimit.reckon(", "RoomLimit.refusal("]
            let files = try Tree.shared.sources().filter { $0.code.contains("any UserChoiceCloudStore") }
            #expect(files.filter { Self.count(reckonings, in: $0.code) > 0 }.count >= 4, "the reader finds no carrier that reckons")
            let offender = TreeFile(path: "Sources/X.swift", text: "let store: any UserChoiceCloudStore\nfunc put() { store.set(1, forKey: \"k\") }")
            Fence.wholeSet(files, offenders: [offender]) { files in
                var counts: [String: Int] = [:]
                for file in files where Self.count(reckonings, in: file.code) == 0 {
                    let found = Self.count(writes, in: file.code)
                    if found > 0 { counts[file.name] = found }
                }
                return StockDrift.findings(counts: counts, stock: Self.unreckoned.mapValues(\.count))
            }
        }

        // MARK: The header of the sync history

        static let history = "Sources/Models/SyncHistory.swift"
        /// The services that write the history and have no place in its
        /// header, with the reason.
        static let unranked: [String: String] = [
            "statistics": "writes held writes only; its stamp says no clean run",
        ]

        /// The services named where the history is written: the service of an
        /// entry, a stamp, the history service of a carrier.
        static func stamped(in files: [TreeFile]) -> Set<String> {
            let forms = [#/SyncHistory\.entry\( ?service: \.(\w+)/#, #/noteChecked\(\.(\w+)/#,
                         #/historyService: SyncHistoryEntry\.Service \{ \.(\w+)/#]
            var found: Set<String> = []
            for file in files {
                for form in forms { found.formUnion(file.squeezed.matches(of: form).map { String($0.1) }) }
            }
            return found
        }

        /// The services with a place in the header, as their enum answers.
        static func ranked(in file: TreeFile) -> Set<String> {
            guard let start = file.squeezed.range(of: "var checkedRank: Int? {") else { return [] }
            let body = file.squeezed[start.upperBound...].prefix { $0 != "}" }
            return Set(body.matches(of: #/case \.(\w+): return \d/#).map { String($0.1) })
        }

        @Test("every service that writes the history has its place in the header, an exception its reason")
        func everyStampedServiceHasItsRank() throws {
            let forms = ["SyncHistory.entry(\n    service: .planted, x)", "store.noteChecked(.planted)",
                         "var historyService: SyncHistoryEntry.Service { .planted }"]
            Fence.wholeSet(try Tree.shared.sources(), offenders: forms.map { TreeFile(path: "Sources/X.swift", text: $0) }) { files in
                let written = Self.stamped(in: files)
                let ranked = files.first { $0.path == Self.history }.map { Self.ranked(in: $0) } ?? []
                let excepted = Set(Self.unranked.keys)
                var out = written.subtracting(ranked).subtracting(excepted).sorted().map { "\($0) writes the history and has no place in its header" }
                out += ranked.intersection(excepted).sorted().map { "\($0) stands as an exception and has a place" }
                out += excepted.subtracting(written).sorted().map { "\($0) is an exception nobody writes" }
                if !written.isSuperset(of: ["maerSync", "absProgress"]) { out.append("the reader does not see the writers") }
                return out
            }
        }
    }
}
