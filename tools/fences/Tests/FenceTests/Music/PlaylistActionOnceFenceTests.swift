// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// A menu offers "Add to Playlist" once. `CatalogQueueButtons` carries
    /// the playlist action already, so a menu that sets it beside an
    /// `AddToPlaylistButton` shows the entry twice.
    @Suite struct PlaylistActionOnceFenceTests {
        /// The playlist actions inside each menu block of a file, with the
        /// line the block starts on.
        static func actionsPerMenu(in text: String) -> [(line: Int, count: Int)] {
            text.matches(of: /(?:\.contextMenu|\bMenu)\s*\{/.wordBoundaryKind(.simple)).map { menu in
                var depth = 1
                var end = menu.range.upperBound
                while end < text.endIndex, depth > 0 {
                    if text[end] == "{" { depth += 1 } else if text[end] == "}" { depth -= 1 }
                    end = text.index(after: end)
                }
                let block = text[menu.range.upperBound..<end]
                let count = block.matches(of: /(?:AddToPlaylistButton|CatalogQueueButtons)\(/).count
                return (text[..<menu.range.lowerBound].count(where: { $0 == "\n" }) + 1, count)
            }
        }

        static func rule(_ file: TreeFile) -> [String] {
            actionsPerMenu(in: file.text).filter { $0.count > 1 }.map { "line \($0.line) carries \($0.count) playlist actions" }
        }

        @Test("a menu of the views offers Add to Playlist at most once")
        func onePlaylistActionPerMenu() throws {
            let double = """
            .contextMenu {
                CatalogQueueButtons(itemId: songId)
                AddToPlaylistButton(itemId: songId, knownTitles: [:])
            }
            """
            let nested = "Menu {\n    Menu { AddToPlaylistButton(itemId: a) }\n    AddToPlaylistButton(itemId: b)\n}"
            try Fence.eachFile(Tree.shared.files(in: ["Sources/Views"]),
                               offenders: [double, nested].map { TreeFile(path: "Sources/Views/X.swift", text: $0) },
                               rule: Self.rule)
        }

        @Test("the reader counts one action, none, and menus beside each other apart")
        func theReader() {
            #expect(Self.actionsPerMenu(in: ".contextMenu {\n    CatalogQueueButtons(itemId: a, knownTitles: [:])\n}\n").map(\.count) == [1])
            #expect(Self.actionsPerMenu(in: "Menu {\n    Button(\"Play\") {}\n}\n").map(\.count) == [0])
            let two = "Menu { AddToPlaylistButton(itemId: a) }\nMenu { AddToPlaylistButton(itemId: b) }"
            #expect(Self.actionsPerMenu(in: two).map(\.count) == [1, 1])
            #expect(Self.actionsPerMenu(in: two).map(\.line) == [1, 2])
        }
    }
}
