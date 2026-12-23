// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The system's index of the search has one door in the app
    /// (`SpotlightIndex`), which gives the host of the unit tests an index
    /// that answers at once.
    @Suite struct SearchIndexFenceTests {
        /// What a test needs to reach the system's index past the door.
        static func reaches(in file: TreeFile) -> [String] {
            file.lines.filter { line in
                let words = line.split(whereSeparator: \.isWhitespace)
                return !line.trimmingCharacters(in: .whitespaces).hasPrefix("//")
                    && words.contains("import") && words.contains { $0 == "CoreSpotlight" || $0.hasPrefix("CoreSpotlight.") }
            }
        }

        @Test("no test reaches the system's index of the search")
        func noTestReachesTheSystemsIndex() throws {
            try Fence.eachFile(Tree.shared.files(in: ["MaerTests"]), offenders: [
                TreeFile(path: "MaerTests/X.swift", text: "import Testing\nimport CoreSpotlight\n"),
                TreeFile(path: "MaerTests/X.swift", text: "@preconcurrency import CoreSpotlight"),
                TreeFile(path: "MaerTests/X.swift", text: "import class CoreSpotlight.CSSearchableIndex"),
            ], rule: Self.reaches)
        }

        /// An index of the system that does not say so would pass the case
        /// that asks the host of the tests (`SearchIndexHostTests`).
        static func unmarked(in file: TreeFile) -> [String] {
            let made = file.squeezed.components(separatedBy: "asksTheSystem: true").count - 1
            let removals = file.squeezed.components(separatedBy: "deleteAppEntities(").count - 1
            return made == removals && made > 0 ? [] : ["\(removals) system indexes, \(made) say that they are"]
        }

        @Test("every index of the system says that it is one")
        func everySystemIndexSaysSo() throws {
            let door = try Tree.shared.file("Sources/AppShortcuts.swift")
            Fence.eachFile([door], offenders: [
                door.replacing("asksTheSystem: true", with: "asksTheSystem: false"),
                door.appending("\nlet other = { try await CSSearchableIndex.default().deleteAppEntities(ofType: Other.self) }"),
            ], rule: Self.unmarked)
        }

        /// The start of the app asks for the removal the last process did
        /// not see through; no other place does, and nothing else in the app
        /// would without a server and without a show.
        @Test("the start of the app removes the books still owed, and only the start does")
        func theStartRemovesWhatIsOwed() throws {
            let ask = "if #available(iOS 27, *) { SpotlightIndex.removeOwedAtStart() } return true }"
            let app = try Tree.shared.file("Sources/MaerApp.swift")
            Fence.wholeSet(try Tree.shared.sources(), offenders: [
                app.replacing("SpotlightIndex.removeOwedAtStart()", with: "SpotlightIndex.showsChanged()"),
                TreeFile(path: "Sources/X.swift", text: "func f() { SpotlightIndex.removeOwedAtStart() }"),
            ]) { files in
                let asking = files.filter { $0.squeezed.contains("SpotlightIndex.removeOwedAtStart()") }.map(\.path)
                let starts = files.contains { $0.path == app.path && $0.squeezed.contains(ask) }
                return (asking == [app.path] ? [] : ["asked in \(asking)"]) + (starts ? [] : ["the launch does not ask"])
            }
        }
    }
}
