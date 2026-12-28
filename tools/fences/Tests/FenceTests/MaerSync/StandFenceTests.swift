// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The stands of the person: who may remove one, who writes with which
    /// account, and who knows the store they travel through.
    @Suite struct StandFenceTests {
        static let store = "Sources/Models/ListeningStore.swift"
        static let runner = "Sources/Networking/PodcastCloudSync.swift"

        // MARK: Removals

        /// The invariant names two removals: the user's deletion, and the
        /// change of account. Another way to remove a stand needs its reason
        /// here first.
        static let removalStock: [String: String] = [
            "clearBackup": "the server took the stand over, its witness stays",
            "move": "an id moved, the stand goes with it",
            "forgetUserDeleted": "the user deleted the item",
            "replaceForNewOwner": "another account owns the device; the travelling part rests on the shelf, read back",
            "takeAway": "another user signed in at the server; the books of the one before are held for them",
        ]

        /// The functions of the stock whose bodies set an entry to nil.
        static func removingFunctions(in file: TreeFile) -> Set<String> {
            var found: Set<String> = []
            var current: String?
            for line in file.codeLines {
                if let name = line.firstMatch(of: #/static func (\w+)/#)?.1 { current = String(name) }
                if line.contains(#/stock\.(backups|flushed)\[[^\]]+\] = nil/#), let current { found.insert(current) }
            }
            return found
        }

        @Test("the stock knows exactly the named ways to remove a stand")
        func theStockHasItsNamedRemovals() throws {
            let file = try Tree.shared.file(Self.store)
            let offenders = [file.appending("\nstatic func sweep() {\n    stock.backups[id] = nil\n}"),
                             file.replacing("static func forgetUserDeleted(", with: "static func dropDeleted(")]
            Fence.eachFile([file], offenders: offenders) { file in
                Self.removingFunctions(in: file).symmetricDifference(Self.removalStock.keys).sorted().map { "\($0): not a named removal, or a name without one" }
            }
        }

        @Test("the removal of a change of account is called by the runner of the stands alone")
        func theChangeOfAccountRemovesInOnePlace() throws {
            let call = "ListeningStore.replaceForNewOwner("
            Fence.eachFile(try Tree.shared.shipped(), offenders: [TreeFile(path: "Sources/X.swift", text: "\(call)with: nil)")]) { file in
                file.code.contains(call) && file.path != Self.runner ? ["removes the stands of an account"] : []
            }
            #expect(try Tree.shared.file(Self.runner).code.contains(call), "the runner no longer hands the stands over")
        }

        // MARK: The epoch

        /// The writes and claims of the player that may go without the epoch.
        static let epochExceptions: [String: String] = [:]
        static let calls = ["ListeningStore.record(", "PlaybackClaimSync.shared.claimIfDue(",
                            "PlaybackClaimSync.shared.release(", "PlaybackClaimSync.shared.claim("]

        /// Every write and claim: the function it stands in, and whether the
        /// call carries the epoch.
        static func sites(in file: TreeFile) -> [(function: String, carriesEpoch: Bool)] {
            let code = file.code + "\n"
            var sites: [(function: String, carriesEpoch: Bool)] = []
            for token in calls {
                var from = code.startIndex
                while let hit = code.range(of: token, range: from..<code.endIndex) {
                    // The call ends where its line closes with the parenthesis.
                    let call = code[hit.lowerBound...]
                    let end = call.range(of: ")\n")?.upperBound ?? call.endIndex
                    let function = code[..<hit.lowerBound].matches(of: #/func (\w+)/#).last.map { String($0.1) } ?? "?"
                    sites.append((function, code[hit.lowerBound..<end].contains("epoch:")))
                    from = hit.upperBound
                }
            }
            return sites
        }

        @Test("every stand and every claim of the player carries the epoch, a mark by hand the one of its tap")
        func everyPlayerWriteCarriesTheEpoch() throws {
            let files = try Tree.shared.files(in: ["Sources/ViewModels"]).filter { $0.name.hasPrefix("PlayerViewModel") }
            let bare = TreeFile(path: "Sources/ViewModels/PlayerViewModel+X.swift",
                                text: "func tick() {\n    ListeningStore.record(id, position: 1,\n        atMs: 2)\n}")
            let withEpoch = TreeFile(path: bare.path, text: bare.text.replacingOccurrences(of: "atMs: 2", with: "atMs: 2, epoch: e"))
            Fence.eachFile(files, offenders: [bare]) { file in
                Self.sites(in: file).filter { !$0.carriesEpoch && Self.epochExceptions[$0.function] == nil }
                    .map { "\($0.function) writes or claims without the epoch" }
            }
            #expect(Self.sites(in: withEpoch).map(\.carriesEpoch) == [true])
            let all = files.flatMap(Self.sites)
            #expect(Set(all.filter { !$0.carriesEpoch }.map(\.function)) == Set(Self.epochExceptions.keys), "an exception without its site")
            #expect(all.contains { $0.carriesEpoch }, "the reader finds no write of the player")
        }

        /// `listenerNumber` is nil for a book, whose entries name nobody: a
        /// claim that asked it would hand a book to another person.
        @Test("every claim and every release of the player names who hears the title, a book too")
        func everyClaimOfThePlayerNamesItsPerson() throws {
            let calls = #/PlaybackClaimSync\.shared\.(?:claim|claimIfDue|release)\([\s\S]*?\)\n/#
            let files = try Tree.shared.files(in: ["Sources/ViewModels"]).filter { $0.name.hasPrefix("PlayerViewModel") }
            let path = "Sources/ViewModels/PlayerViewModel+X.swift"
            let offenders = ["person: listenerNumber, epoch: e", "epoch: e"].map {
                TreeFile(path: path, text: "func halts() {\n    PlaybackClaimSync.shared.release(itemId: id,\n        \($0))\n}")
            }
            Fence.eachFile(files, offenders: offenders) { file in
                (file.code + "\n").matches(of: calls).filter { !$0.output.contains("person: claimant,") }.map { "a claim that does not name who hears: \($0.output)" }
            }
            #expect(files.contains { ($0.code + "\n").contains(calls) }, "the reader finds no claim of the player")
        }

        /// A sender that forgets the epoch must not turn its check off in
        /// silence, and a default would let it.
        static let epochTakers: [(file: String, head: String)] = [
            (runner, "func sendState("),
            (store, "static func store("), (store, "static func noteFlushed("), (store, "static func clearBackup("),
            ("Sources/Networking/PlaybackClaimSync.swift", "func claimIfDue("),
            ("Sources/Networking/PlaybackClaimSync.swift", "func release("),
        ]

        @Test("the signatures that take the owner's epoch carry no default for it", arguments: epochTakers.indices)
        func noEpochHasADefault(_ index: Int) throws {
            let (path, head) = Self.epochTakers[index]
            let file = try Tree.shared.file(path)
            let offenders = [TreeFile(path: path, text: "\(head)_ id: String, epoch: Int? = nil) {"), TreeFile(path: path, text: "\(head)_ id: String) {")]
            Fence.eachFile([file], offenders: offenders) { file in
                guard let start = file.code.range(of: head) else { return ["\(head) is gone"] }
                let signature = file.code[start.lowerBound...].prefix { $0 != "{" }
                return signature.contains("epoch: Int?") && !signature.contains("epoch: Int? =") ? [] : ["\(head) takes no epoch, or defaults it"]
            }
        }

        // MARK: The store

        @Test("the runner of the stands names no store and no blob, its carrier does")
        func theRunnerNamesNoStore() throws {
            let words = ["NSUbiquitousKeyValueStore", "UserChoiceCloudStore", "CloudKeyValue", "store.set(", "store.dictionary(",
                         "store.synchronize(", "podcastProgress", "blobKey"]
            let file = try Tree.shared.file(Self.runner)
            Fence.eachFile([file], offenders: words.map { file.appending("\nlet a = \($0)") }) { file in
                words.filter { file.code.contains($0) }.map { "names the store: \($0)" }
            }
        }
    }
}
