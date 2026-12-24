// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What is queued for a server, and what a page says about it.
    @Suite struct QueueFenceTests {
        /// The text of every block that begins after `opening`, up to the
        /// bracket that closes it.
        static func blocks(after opening: Regex<Substring>, in code: String, _ open: Character, _ close: Character) -> [Substring] {
            code.matches(of: opening).map { match in
                var depth = 1
                var end = match.range.upperBound
                while end < code.endIndex, depth > 0 {
                    if code[end] == open { depth += 1 }
                    if code[end] == close { depth -= 1 }
                    end = code.index(after: end)
                }
                return code[match.range.upperBound..<end]
            }
        }

        static func queuedWithoutTheFailure(in file: TreeFile) -> [String] {
            blocks(after: #/\bcatch(?: [^{]*)?\{/#, in: file.squeezed, "{", "}").flatMap { handler in
                // Whatever the queue is called: a page takes it as a property, a mark as an argument.
                blocks(after: #/\.enqueue\(/#, in: String(handler), "(", ")")
                    .filter { !$0.contains("after: error") }
                    .map { "queued without its failure: \($0.prefix(60))" }
            }
        }

        /// The queue decides by the failure whether a stand belongs to an
        /// account that left; a failure not handed on goes to the next one.
        @Test("what is queued after a failed request carries the failure")
        func theFailureIsHandedOn() throws {
            let files = try Tree.shared.sources()
            let handlers = files.flatMap { Self.blocks(after: #/\.enqueue\(/#, in: $0.squeezed, "(", ")") }.filter { $0.contains("after: error") }
            #expect(handlers.count >= 5, "the fence read too few places: \(handlers.count)")
            Fence.eachFile(files, offenders: [
                try files.at("Sources/Views/BookmarksSheet.swift").replacing(".enqueue(made, after: error)", with: ".enqueue(made)"),
                try files.at("Sources/ViewModels/BookFinishMark.swift").replacing(", after: error,", with: ","),
            ], rule: Self.queuedWithoutTheFailure)
        }

        @Test("only a sign-in says that it replaces an account")
        func onlyASignInReplaces() throws {
            let model = "Sources/ViewModels/AuthViewModel.swift"
            Fence.wholeSet(try Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/X.swift", text: "await forgetFormerServer(replaced: true)"),
            ]) { files in
                let places = files.flatMap { file in
                    Array(repeating: file.path, count: file.squeezed.components(separatedBy: "replaced: true)").count - 1)
                }
                return places == [model] ? [] : ["said in \(places)"]
            }
        }

        /// The queue holds stands of other servers too, which a page of one
        /// server cannot send.
        @Test("a page counts the stands its server can take, never the whole queue")
        func aPageCountsWhatItCanSend() throws {
            Fence.eachFile(try Tree.shared.files(in: ["Sources/Views"]), offenders: [
                TreeFile(path: "Sources/Views/X.swift", text: "pendingSyncCount = SyncQueue.shared.allPending().count"),
                TreeFile(path: "Sources/Views/X.swift", text: "self.pendingSyncCount = SyncQueue.shared.count"),
            ]) { file in
                let counts = file.squeezed.matches(of: #/\bpendingSyncCount = (.{0,60})/#.wordBoundaryKind(.simple)).map { String($0.output.1) }
                return (file.code.contains("allPending()") ? ["reads the whole queue"] : [])
                    + counts.filter { !$0.hasPrefix("SyncQueue.shared.sendableCount(where:") && !$0.hasPrefix("0") }
                        .map { "counts something else: \($0.prefix(50))" }
            }
        }

        /// The page of the Audiobookshelf server counts its own family, when
        /// it opens and after a sync.
        @Test("the page of the Audiobookshelf server counts the stands of its own titles, at both places")
        func theAudiobookshelfPageCountsItsOwn() throws {
            let page = try Tree.shared.file("Sources/Views/ABSSourceView.swift")
            let own = "pendingSyncCount = SyncQueue.shared.sendableCount(where: ItemNamespace.isAudiobookshelf)"
            let other = own.replacingOccurrences(of: "isAudiobookshelf", with: "isSubsonic")
            Fence.eachFile([page], offenders: [page.replacing(own, with: other), page.replacing(own, with: "pendingSyncCount = 0"),
                                               page.appending("\n\(own)")]) { file in
                let places = file.squeezed.components(separatedBy: own).count - 1
                return places == 2 ? [] : ["counts its own at \(places) places"]
            }
        }

        /// The load asks nobody when the directory is off or the feed is
        /// private; a button without the same question answers "no
        /// additional episodes" without having asked.
        @Test("a page that loads the older episodes of a feed asks whether the directory may be asked")
        func theHistoryButtonAsksFirst() throws {
            let files = try Tree.shared.files(in: ["Sources/Views"])
            let pages = files.filter { $0.code.contains("loadFullHistory(") }
            #expect(!pages.isEmpty, "the fence found no page")
            Fence.eachFile(files, offenders: [
                try files.at("Sources/Views/Podcasts/PodcastShowView.swift").replacing("PodcastSubscriptions.mayAskDirectory(for: show.feedURL)", with: "true"),
            ]) { file in
                let loads = file.code.contains("loadFullHistory(") || file.code.contains("browsedHistory(")
                return loads && !file.code.contains("PodcastSubscriptions.mayAskDirectory(for:") ? ["offers the history without the question"] : []
            }
        }
    }
}
