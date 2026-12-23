// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import TreeReader

extension SourceFences {
    /// What happens when a source does not answer.
    @Suite struct SourceOutageFenceTests {
        /// What is kept carries the address of www; the mirror is taken at
        /// the moment of the question.
        @Test("the mirror of Gutenberg is named only by its rule")
        func theMirrorHasOnePlace() throws {
            let own: Set<String> = ["Sources/Models/GutenbergRoute.swift", "Sources/Networking/GutenbergMirror.swift"]
            let offenders = ["let host = \"gutenberg.pglaf.org\"", "part.url = GutenbergRoute.mirror(of: url)"]
                .map { TreeFile(path: "Sources/Networking/X.swift", text: $0) }
            Fence.eachFile(try Tree.shared.sources(), offenders: offenders) { file in
                let named = file.path != "Sources/Models/GutenbergRoute.swift" && file.code.contains("pglaf")
                let asked = !own.contains(file.path) && file.code.contains("GutenbergRoute.mirror(")
                return (named ? ["names the mirror"] : []) + (asked ? ["takes the mirror past the rule"] : [])
            }
        }

        /// The forms of `budget:` the seam itself writes.
        static let seamForms = ["budget: Double = seconds,", "budget: Double = SourceBudget.seconds,", "budget: budget,"]
        /// An open waits 1.5 s for the detail of a title it keeps, as
        /// `playWithServerCheck` does: a tap waits shorter than a page.
        static let ownBudgets = ["Sources/ViewModels/PlayerCoordinator.swift": ["label: \"the detail of a downloaded title\", budget: limit)"]]

        @Test("the app waits the same budget for every source, only a witness shortens it")
        func theAppKeepsOneBudget() throws {
            let files = try Tree.shared.sources()
            #expect(files.contains { $0.code.contains("SourceBudget.value(") }, "no caller of the budget was read")
            let offenders = ["_ = await SourceBudget.value(default: 0,\n  budget: 1) { 2 }",
                             "await ListenAgainFetch.shared.fetch(ids, budget: 9, onLate: g) { _ in true }"]
                .map { TreeFile(path: "Sources/Views/X.swift", text: $0) }
            Fence.eachFile(files, offenders: offenders) { file in
                guard file.code.contains("SourceBudget") || file.code.contains("ListenAgainFetch") else { return [] }
                let rest = (Self.seamForms + Self.ownBudgets[file.path, default: []]).reduce(file.code) { $0.replacing($1, with: "") }
                return rest.contains("budget:") ? ["sets a budget of its own"] : []
            }
        }

        @Test("a page that collects shelf failures shows them through the one line, and the sentence lives only there")
        func everyPageThatCollectsFailuresShowsThem() throws {
            let views = try Tree.shared.files(in: ["Sources/Views"])
            #expect(views.contains { $0.code.contains("shelfFailures") }, "no page that collects failures was read")
            let offenders = ["@State private var shelfFailures: Set<String> = []", "Text(\"Genres could not be loaded.\")"]
                .map { TreeFile(path: "Sources/Views/X.swift", text: $0) }
            Fence.eachFile(views, offenders: offenders) { file in
                let silent = file.code.contains("shelfFailures") && !file.code.contains("ShelvesFailedLine.isShown(")
                let sentence = file.name != "ShelvesFailedLine.swift" && file.code.contains("Genres could not be loaded.")
                return (silent ? ["collects shelf failures and says nothing"] : []) + (sentence ? ["says the sentence itself"] : [])
            }
        }

        /// A removal names no moment, so it may leave only through the
        /// cleanup of a carrier with a room limit, which no carrier of Mär
        /// Sync has.
        @Test("a removal of a stand leaves only through the cleanup")
        func removalsOnlyFromTheCleanup() throws {
            let own: Set<String> = ["Sources/Networking/PodcastCloudSync.swift", "Sources/Networking/CloudKitStandCarrier.swift"]
            func removing(_ file: TreeFile) -> [String] {
                file.codeLines.filter { $0.contains(".write(upserts:") && !$0.contains("removing: [],") }.map(String.init)
            }
            let files = try Tree.shared.sources()
            Fence.eachFile(files.filter { !own.contains($0.path) },
                           offenders: [TreeFile(path: "Sources/Networking/X.swift", text: "carrier.write(upserts: a, removing: gone, by: c)")]) {
                removing($0).map { "queues a removal without its moment: \($0)" }
            }
            for file in files where own.contains(file.path) {
                #expect(removing(file).count == 1, "\(file.path) queues a second removal")
            }
            let carriers = try Tree.shared.file("Sources/Networking/MaerSyncCarriers.swift").code
            #expect(carriers.ranges(of: "var hasRoomLimit: Bool { false }").count == 2 && carriers.ranges(of: "var hasRoomLimit").count == 2,
                    "a carrier of Mär Sync with a room limit queues removals without a moment")
        }
    }
}
