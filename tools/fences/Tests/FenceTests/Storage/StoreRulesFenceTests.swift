// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What the row stores have in common: one chain, one registration, one
    /// place for each rule of what is known and what may be removed.
    @Suite struct StoreRulesFenceTests {
        private static let chain = "Sources/Storage/RowChain.swift"
        private static let keeper = "Sources/Storage/RowKeeper.swift"
        private static let stats = "Sources/Models/ListeningStats.swift"

        private static func planted(_ text: String) -> TreeFile { TreeFile(path: "Sources/Planted.swift", text: text) }

        private static func count(_ wording: String, in text: String) -> Int { text.components(separatedBy: wording).count - 1 }

        /// The files that open the connection of the database, with who
        /// waits for their writes before the checkpoint of the app's end.
        private static let openers = [
            keeper: "the keepers write through `RowChain`, which registers itself",
            "Sources/ViewModels/LibraryViewModel.swift": "the library rows write through `RowChain`",
            "Sources/Providers/PodcastSubscriptions.swift": "the podcast rows write through `RowChain`",
            stats: "the totals write on a `RowChain` of their own",
            "Sources/Storage/StandMirror.swift": "the stand rows, waited on by name in `awaitAll`",
            "Sources/Storage/MaerDatabase.swift": "the book query of Siri reads and writes nothing",
        ]

        @Test("every writer to the database is waited for before the checkpoint of the app's end")
        func everyWriterIsWaitedForBeforeTheCheckpoint() throws {
            let app = "Sources/MaerApp.swift"
            let files = try Tree.shared.sources()
            try Fence.wholeSet(files, offenders: [
                Self.planted("let c = try database.connection()"),
                try files.at(Self.chain).replacing("RowKeepers.register(owner: self)", with: "_ = (self)"),
                try files.at(Self.keeper).replacing("StandMirror.shared.awaitPendingWrites()", with: "nothing()"),
                try files.at(app).replacing("await RowKeepers.awaitAll()", with: "nothing()"),
            ]) { files in
                var found: [String] = []
                let holders = Set(files.filter { $0.code.contains(".connection()") }.map(\.path))
                found += holders.symmetricDifference(Self.openers.keys).sorted().map { "\($0) opens the connection unnamed, or no longer" }
                if !(try files.at(Self.chain).code.contains("RowKeepers.register(owner: self)")) { found.append("a chain does not register") }
                let all = try files.at(Self.keeper).code.components(separatedBy: "static func awaitAll()").dropFirst().first ?? ""
                if !all.prefix(500).contains("StandMirror.shared.awaitPendingWrites()") { found.append("the stand rows are not waited on") }
                let end = try files.at(app).code
                if let wait = end.range(of: "await RowKeepers.awaitAll()"),
                   let checkpoint = end.range(of: "await MaerDatabase.shared.checkpoint()"),
                   wait.upperBound <= checkpoint.lowerBound {} else { found.append("the checkpoint does not follow the wait") }
                return found
            }
        }

        @Test("an empty difference is said as unchanged by both stores that reckon one, and skipped only stands for rows that are not open")
        func theStoresSayUnchangedForAnEmptyDiff() throws {
            let files = try Tree.shared.files(["Sources/Providers/PodcastSubscriptions.swift", "Sources/ViewModels/LibraryViewModel.swift"])
            Fence.eachFile(files, offenders: files.map { $0.replacing("return .unchanged", with: "return .skipped") }) { file in
                [("return .unchanged", 1), ("return .skipped", 1)].compactMap { wording, wanted in
                    let found = Self.count(wording, in: file.code)
                    return found == wanted ? nil : "\(wording) \(found) times"
                }
            }
        }

        /// The labels of the keepers and chains built in a file.
        private static func labels(in file: TreeFile) -> [String] {
            file.code.matches(of: #/(?:RowKeeper\(|RowChain<[^>\n]*>\()[^\n]*?label: "([^"]+)"/#).map { String($0.output.1) }
        }

        @Test("each chain writes to the log under a name of its own")
        func everyChainHasItsOwnLabel() throws {
            Fence.wholeSet(try Tree.shared.sources(), offenders: [
                Self.planted("let k = RowKeeper(database: d, table: .playQueue, label: \"HISTORY\")"),
            ]) { files in
                let all = files.flatMap { Self.labels(in: $0) }
                let shared = Dictionary(grouping: all) { $0 }.filter { $0.value.count > 1 }.keys.sorted()
                return shared.map { "two chains log as \($0)" } + (all.count < 12 ? ["only \(all.count) chains were read"] : [])
            }
        }

        private static let narrowing = Pattern(#"\bvar\s+narrowed\w*\s*(?:=|:\s*(?:Bool|Int)\b)"#)

        @Test("a narrowed permission is kept by the chain alone")
        func noStoreKeepsANarrowingOfItsOwn() throws {
            let others = try Tree.shared.sources().filter { $0.path != Self.chain }
            Fence.eachFile(others, offenders: [Self.planted("    private var narrowedPermission = false"),
                                               Self.planted("var narrowed: Bool { true }")]) { file in
                Self.narrowing.matches(in: file.code).map { $0[0] }
            }
            #expect(!Self.narrowing.isFound(in: "private var narrowedServer: MusicSourceRule.Server? {"), "a value of another kind is torn")
        }

        /// Keepers and chains built in the app; a new store joins the number
        /// together with its adoption.
        private static let keepersAndChains = 17

        @Test("each keeper and each chain has an adoption for rows read late, in the file that builds it")
        func everyKeeperHasItsAdoption() throws {
            func built(_ file: TreeFile) -> Int {
                file.lines.filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") && $0.contains("RowKeeper(database:") }.count
                    + file.code.matches(of: #/RowChain(<[^\n(]*>)?\(label:/#).count
            }
            let files = try Tree.shared.sources().filter { ![Self.keeper, Self.chain].contains($0.path) }
            Fence.wholeSet(files, offenders: [
                Self.planted("let k = RowKeeper(database: d, table: .playQueue, label: \"X\")"),
                Self.planted("let k = RowKeeper(database: d, table: .playQueue, label: \"X\")\nk.adopt = { _ in }"),
            ]) { files in
                var found = files.compactMap { file -> String? in
                    let here = built(file), adopted = file.lines
                        .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") && $0.contains(".adopt = {") }.count
                    return here == adopted ? nil : "\(file.path): \(here) keepers and chains, \(adopted) adoptions"
                }
                let all = files.map(built).reduce(0, +)
                if all != Self.keepersAndChains { found.append("\(all) keepers and chains, \(Self.keepersAndChains) in the stock") }
                return found
            }
        }

        @Test("no store outside the storage layer keeps a chain of writes of its own; the totals write on the one chain")
        func theMechanismStandsInOnePlace() throws {
            let files = try Tree.shared.sources()
            try Fence.wholeSet(files, offenders: [
                Self.planted("pendingRowWrite = Task { }"),
                try files.at(Self.stats).replacing("RowChain<ListeningStatsData>(label:", with: "OwnChain(label:"),
                try files.at(Self.chain).replacing("logSkippedStart(skipped", with: "nothing(skipped"),
            ]) { files in
                // The stand carrier writes to a carrier, not to rows.
                let own = Set(files.filter { !$0.path.hasPrefix("Sources/Storage/") && $0.code.contains(#/pending\w*Write = Task/#) }.map(\.name))
                var found = own.symmetricDifference(["StandCarrier.swift"]).sorted().map { "a chain of its own, or gone: \($0)" }
                if !(try files.at(Self.stats).code.contains("RowChain<ListeningStatsData>(label:")) { found.append("the totals left the one chain") }
                let chain = try files.at(Self.chain).code
                for head in ["func started(rows: Snapshot?, skipped: Int)", "func started(base: RowBase<Snapshot>, skipped: Int)"] {
                    let body = chain.components(separatedBy: head).dropFirst().first?.components(separatedBy: "\n    }\n").first ?? ""
                    if !body.contains("logSkippedStart(") { found.append("a start says nothing of rows that did not decode: \(head)") }
                }
                return found
            }
        }

        // MARK: Values that do not read

        @Test("only CorruptStore names the key a value that does not read is kept under")
        func onlyTheStoreNamesAsideKeys() throws {
            let others = try Tree.shared.sources().filter { $0.name != "CorruptStore.swift" }
            let offenders = [#"let k = key + ".corrupt""#, #"let k = "\(key).corrupt""#,
                             #"let k = "corrupt.\(key)""#, #"let k = "\(prefix)corrupt.\(key)""#]
            Fence.eachFile(others, offenders: offenders.map(Self.planted)) { file in
                [".corrupt\"", "\"corrupt.", ")corrupt."].filter { file.code.contains($0) }
            }
            #expect(!#"url.appendingPathExtension("corrupt")"#.contains(".corrupt\""), "a file set aside is no key")
        }

        /// The reads that take a value that does not decode for an empty one,
        /// per file.
        // STOCK WITHOUT SINGLE REASONS: each is a cache, or asks before its next write.
        private static let decodeToEmpty: [String: Int] = [
            "Artwork+Memo.swift": 1, "KnownServers.swift": 1, "PodcastTranscript.swift": 1,
            "RadioModels.swift": 2, "ResolutionCacheStore.swift": 1, "StandCarrier.swift": 1,
        ]
        /// The writes over a person's value that set an unreadable one aside.
        // STOCK WITHOUT SINGLE REASONS: each entry has the one reason of the line above.
        private static let guardedWriters: [String: Int] = [
            "BookmarkQueue.swift": 1, "BrowsedEpisodes.swift": 1, "GPodderParking.swift": 1, "GPodderUnsubscribe.swift": 1,
            "HeldStands.swift": 1, "KnownServers.swift": 1,
            "RadioModels.swift": 2,
        ]

        private static func decodesToEmpty(_ line: String) -> Bool {
            let tight = line.filter { !$0.isWhitespace }
            return tight.contains("try?JSONDecoder().decode(") && ["return[]", "return[:]", "??[]", "??[:]"].contains { tight.contains($0) }
        }

        @Test("a value that does not decode is read as empty only where the stock says so, and a person's value is set aside before it is written over")
        func everyEmptyReadIsCounted() throws {
            Fence.wholeSet(try Tree.shared.sources(), offenders: [
                Self.planted("let x = (try? JSONDecoder().decode([A].self, from: d)) ?? []"),
                Self.planted("let x = try?  JSONDecoder().decode([A].self, from: d) else { return [:] }"),
                Self.planted("CorruptStore.setAsideUnreadable(A.self, defaultsKey: k)"),
            ]) { files in
                var reads: [String: Int] = [:], guards: [String: Int] = [:]
                for file in files {
                    let empty = file.codeLines.filter { Self.decodesToEmpty(String($0)) }.count
                    if empty > 0 { reads[file.name, default: 0] += empty }
                    let asks = Self.count("CorruptStore.setAsideUnreadable(", in: file.code)
                    if asks > 0 { guards[file.name, default: 0] += asks }
                }
                return StockDrift.findings(counts: reads, stock: Self.decodeToEmpty)
                    + StockDrift.findings(counts: guards, stock: Self.guardedWriters)
            }
        }

        // MARK: Sums, totals and local files

        /// Seconds of other devices are summed by the rule that cannot run
        /// over; a plain sum by merging adds numbers of this device alone.
        // STOCK WITHOUT SINGLE REASONS: each adds numbers this device counted itself.
        private static let plainSums: [String: Int] = [
            "ListeningStats.swift": 2,
            "ListeningStatsSync.swift": 2,
            "MetricGate.swift": 1,
        ]

        @Test("a plain sum by merging stands only where the device adds its own numbers")
        func everySumByMergingIsOwn() throws {
            Fence.wholeSet(try Tree.shared.sources(), offenders: [
                Self.planted("x.merging(y, uniquingKeysWith: +)"), Self.planted("x.merge(y,\n    uniquingKeysWith:+)"),
            ]) { files in
                var counts: [String: Int] = [:]
                for file in files {
                    let sums = file.code.matches(of: #/uniquingKeysWith:\s*\+/#).count
                    if sums > 0 { counts[file.name, default: 0] += sums }
                }
                return StockDrift.findings(counts: counts, stock: Self.plainSums)
            }
        }

        /// The tests that build the totals over the app's own rows: none.
        private static let sharedTotals: [String: Int] = [:]

        @Test("a test builds the totals over rows of its own; nobody reads the app's")
        func testStatsReadRowsOfTheirOwn() throws {
            func shared(_ file: TreeFile) -> Int {
                file.code.components(separatedBy: "ListeningStatsStore(").dropFirst().filter { call in
                    let arguments = call[..<(call.range(of: ")\n")?.lowerBound ?? call.endIndex)]
                    return !arguments.contains("database:") || arguments.contains("database: .shared")
                }.count
            }
            Fence.wholeSet(try Tree.shared.files(in: ["MaerTests"]), offenders: [
                TreeFile(path: "MaerTests/Planted.swift", text: "let s = ListeningStatsStore(carrier: c)\n"),
                TreeFile(path: "MaerTests/Planted.swift", text: "let s = ListeningStatsStore(carrier: c, database: .shared)\n"),
            ]) { files in
                var counts: [String: Int] = [:]
                for file in files where shared(file) > 0 { counts[file.name, default: 0] += shared(file) }
                return StockDrift.findings(counts: counts, stock: Self.sharedTotals)
            }
        }

        @Test("the local library asks its root for every read and removal of a file")
        func nobodyReachesPastTheRoot() throws {
            let library = try Tree.shared.file("Sources/Providers/LocalLibrary.swift")
            let past = ["audioDir.appendingPathComponent", "container.folder(forEntry:", "container.removeFiles("]
            Fence.eachFile([library], offenders: past.map { library.appending("\nlet x = \($0)y)\n") }
                + [library.replacing("root.removeFiles(ofEntry:", with: "drop("),
                   library.appending("\ntry FileManager.default.removeItem(at: folder)\n")]) { file in
                var found = past.filter { file.code.contains($0) }
                // The import cleans up the folder it is still making: a
                // failed copy, and a folder nothing arrived in.
                let removals = Self.count("FileManager.default.removeItem(", in: file.code)
                if removals != 2 { found.append("\(removals) removals beside the root, two by the import") }
                if !file.code.contains("root.removeFiles(ofEntry:") { found.append("a removed entry does not ask the root") }
                return found
            }
        }
    }
}
