// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What a button with only a symbol does and the name VoiceOver reads for
    /// it. `ControlNameFenceTests` asks whether there is a name, this suite
    /// whether it is the right one.
    @Suite struct SymbolNameFenceTests {
        static let book = "Sources/Views/BookDetailScreen.swift"

        /// The code of a button up to its label, the name behind it, and how
        /// often the button stands in the file.
        struct Named: Sendable, CustomTestStringConvertible {
            let path: String
            let button: String
            let name: String
            let count: Int
            var says: String { ".accessibilityLabel(Text(\"\(name)\"))" }
            var testDescription: String { "\(name) in \(path)" }
        }

        static let buttons: [Named] = [
            Named(path: book, button: "Task { await start() } } label: { Image(systemName: \"arrow.clockwise\")", name: "Check Download", count: 1),
            Named(path: book, button: "downloadManager.deleteDownload(itemId: itemId) } label: {", name: "Delete Download", count: 1),
            Named(path: book, button: "downloadManager.pauseDownload(itemId: itemId) } label: {", name: "Pause Download", count: 1),
            Named(path: book, button: "downloadManager.cancelDownload(itemId: itemId) } label: {", name: "Cancel Download", count: 2),
            Named(path: "Sources/Views/PodcastSourceView.swift", button: "searchText = \"\"; searchAnswer = nil } label: {", name: "Clear search", count: 1),
            Named(path: "Sources/Views/Podcasts/PodcastShowView.swift", button: "downloadAvailable(ep, showId: show.id) } label: {", name: "Download to Server", count: 1),
        ]

        /// The name must stand before the next button begins.
        static func findings(_ named: Named, in file: TreeFile) -> [String] {
            let parts = file.squeezed.components(separatedBy: named.button).dropFirst()
            let gone = parts.count == named.count ? [] : ["\(named.name): the button stands \(parts.count) times, not \(named.count)"]
            return gone + parts.filter { part in
                !(part.components(separatedBy: "Button").first ?? "").contains(named.says)
            }.map { _ in "a button is not named \(named.name)" }
        }

        @Test("a button that shows only a symbol is named after what it does", arguments: buttons)
        func theNameSaysWhatItDoes(_ named: Named) throws {
            let file = try Tree.shared.file(named.path)
            Fence.eachFile([file], offenders: [
                file.replacing(named.says, with: ""),
                file.replacing(named.says, with: ".accessibilityLabel(Text(\"Other\"))"),
            ]) { Self.findings(named, in: $0) }
        }

        /// One name over the whole capsule would take the two buttons in it
        /// out of VoiceOver's reach.
        @Test("the name of a stored book covers its mark and size, and its two buttons stand beside it")
        func theStoredBookLeavesItsButtonsReachable() throws {
            let file = try Tree.shared.file(Self.book)
            let mark = ".accessibilityIdentifier(\"book-download-done\")"
            Fence.eachFile([file], offenders: [file.replacing(mark, with: ""), file.replacing(mark, with: "").appending("\n" + mark)]) { file in
                guard let named = file.squeezed.range(of: mark), let first = file.squeezed.range(of: Self.buttons[0].button) else {
                    return ["the capsule of a stored book is written another way"]
                }
                return named.upperBound < first.lowerBound ? [] : ["the name of the capsule covers its buttons"]
            }
        }
    }
}
