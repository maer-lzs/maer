// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension TextGate {
    /// The inventory `docs/components.md`: its tables render whole, it names
    /// every view, and the rows say what they must.
    @Suite struct InventoryFenceTests {
        static let inventory = "docs/components.md"

        /// The cells of a table line as the renderer splits it: at every pipe
        /// that is not escaped, inside backticks too. The closing pipe may be
        /// left out.
        static func cells(of line: String) -> [String] {
            var cells: [String] = [""]
            var previous: Character = " "
            for character in line.trimmingCharacters(in: .whitespaces) {
                if character == "|" && previous != "\\" { cells.append("") } else { cells[cells.count - 1].append(character) }
                previous = character
            }
            // In front of the first pipe and behind the closing one stands nothing.
            if cells.last == "" { cells.removeLast() }
            return Array(cells.dropFirst())
        }

        static func isSeparator(_ line: String) -> Bool {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.hasPrefix("|") && trimmed.hasSuffix("|") && trimmed.allSatisfy { "|-: ".contains($0) }
        }

        static func isRow(_ line: String) -> Bool { line.trimmingCharacters(in: .whitespaces).hasPrefix("|") }

        /// Rows with more cells than their header: the renderer drops the
        /// surplus without a word. A short row loses nothing and is none.
        static func overfullRows(in lines: [String]) -> [String] {
            var header: Int?
            var out: [String] = []
            for (index, line) in lines.enumerated() {
                if isSeparator(line), index > 0, isRow(lines[index - 1]) {
                    header = cells(of: lines[index - 1]).count
                } else if !isRow(line) {
                    header = nil
                } else if let header, cells(of: line).count > header {
                    out.append("line \(index + 1): \(cells(of: line).count) cells under a header of \(header)")
                }
            }
            return out
        }

        @Test("no table row of the inventory has more cells than its header")
        func noRowIsOverfull() throws {
            let table = TreeFile(path: Self.inventory, text: "| A | B |\n|---|---|\n| a | `x || y` |\n")
            Fence.eachFile([try Tree.shared.file(Self.inventory)], offenders: [table]) { Self.overfullRows(in: $0.lines) }
        }

        @Test("the reader counts cells as the renderer does", arguments: [
            ("| a | b |", 0), ("| a | b | c |", 1), ("| a | `x || y` |", 1), ("| a | `x \\|\\| y` |", 0),
            ("  | a | b | c |", 1), ("| a | b | c", 1), ("| a | b", 0), ("| a |", 0), ("\nprose | with | pipes", 0),
        ])
        func theCells(row: String, findings: Int) {
            let table = TreeFile(path: "x.md", text: "| A | B |\n|---|---|\n" + row + "\n")
            #expect(Self.overfullRows(in: table.lines).count == findings)
        }

        private static func words(of text: some StringProtocol) -> [String] {
            text.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "_") }).map { String($0) }
        }

        /// The identifiers in the first two cells of every row, where a
        /// reader looks for a component and its users.
        static func names(in lines: [String]) -> Set<String> {
            Set(lines.filter { isRow($0) && !isSeparator($0) }.flatMap { cells(of: $0).prefix(2).flatMap { words(of: $0) } })
        }

        /// The views a source declares that are not private.
        static func views(in source: TreeFile) -> [String] {
            let declaration = #/^\s*(?:@\w+\s+)*(?:(public|internal|private|fileprivate)\s+)?struct\s+(\w+)(?:<[^>]*>)?\s*:([^{]*)/#
            var out: [String] = []
            for line in source.lines where line.contains("struct ") {
                guard let match = line.firstMatch(of: declaration) else { continue }
                if let access = match.output.1, access == "private" || access == "fileprivate" { continue }
                let kinds: Set = ["View", "UIViewRepresentable", "UIViewControllerRepresentable"]
                if !kinds.isDisjoint(with: words(of: match.output.3)) { out.append(String(match.output.2)) }
            }
            return out
        }

        @Test("every view that is not private stands in the first two cells of a row")
        func everyViewIsNamed() throws {
            let files = try [Tree.shared.file(Self.inventory)] + Tree.shared.sources()
            let unnamed = TreeFile(path: "Sources/Views/X.swift", text: "struct NamedNowhereInAnyRow: View {")
            // Without its rows the inventory names nothing, so the views are seen.
            let empty = TreeFile(path: Self.inventory, text: "")
            try Fence.wholeSet(files, offenders: [unnamed, empty]) { files in
                let named = Self.names(in: try files.at(Self.inventory).lines)
                return files.filter { $0.path != Self.inventory }.flatMap { Self.views(in: $0) }
                    .filter { !named.contains($0) }.sorted().map { "no row names \($0)" }
            }
        }

        @Test("the readers of rows and views: two cells count, an escaped pipe splits nothing, private views are left out")
        func theReaders() {
            let table = "| A | B | C |\n|---|---|---|\n| `One` + `Two` | by `Three` | also `Four` |\n| `x \\| Five` | y | z |"
            #expect(Self.names(in: table.components(separatedBy: "\n")) == ["A", "B", "One", "Two", "by", "Three", "x", "Five", "y"])
            let source = TreeFile(path: "x.swift", text: """
            struct Shown: View {
            private struct Hidden: View {
            fileprivate struct AlsoHidden: View {
            struct Generic<Label: View>: View {
            @MainActor struct Marked: View, Equatable {
            struct NotAView: ViewModifier {
            struct Model: Equatable {
            """)
            #expect(Self.views(in: source) == ["Shown", "Generic", "Marked"])
        }
    }

    /// Lines of a document that must say certain things. One table holds
    /// them all; a new promise about a document is a new entry.
    @Suite struct DocumentLineFenceTests {
        struct Line: Sendable, CustomTestStringConvertible {
            let path: String
            /// What the line holds that finds it: the first such line counts.
            let marker: String
            var says: [String] = []
            var never: [String] = []
            var testDescription: String { "\(path): \(marker)" }

            /// What is wrong with the line in a text.
            func findings(in file: TreeFile) -> [String] {
                guard let line = file.lines.first(where: { $0.contains(marker) }) else { return ["no line holds \(marker)"] }
                return says.filter { !line.contains($0) }.map { "the line of \(marker) does not say \($0)" }
                    + never.filter { line.contains($0) }.map { "the line of \(marker) still says \($0)" }
            }

            /// The file without the line, without each thing it says, and
            /// with each thing it must not say.
            func offenders(of file: TreeFile) -> [TreeFile] {
                guard let line = file.lines.first(where: { $0.contains(marker) }) else { return [] }
                return [TreeFile(path: path, text: "")]
                    + says.map { TreeFile(path: path, text: line.replacingOccurrences(of: $0, with: "")) }
                    + never.map { TreeFile(path: path, text: line + $0) }
            }
        }

        private static let inventory = InventoryFenceTests.inventory

        static let lines: [Line] = [
            Line(path: inventory, marker: "| `CardDownloadBadge` · `CardMarks`", says: ["`CardMetrics.cornerInset`", "`CardMarks.edgePadding`"]),
            Line(path: inventory, marker: "| **`PerfSignpost`**", never: ["vor dem ersten Bild"]),
            Line(path: inventory, marker: "Die Frage nach dem niedrigeren Stand",
                 says: ["Android und Desktop: betroffen", "A-CONFLICT-TEXT", "D-CONFLICT-TEXT",
                        "im grossen Player, wo die Frage steht, oeffnet auch sie das Protokoll"]),
            Line(path: inventory, marker: "| `BookFeaturedCard` |", says: ["`FeaturedChapter.title`", "`BookChapterSource`", "`PlayingChapterLine`"]),
            Line(path: inventory, marker: "| `AdaptiveGlassBackground`", says: ["`GlassScrim`"]),
            Line(path: inventory, marker: "`PodcastServerExclusivity`", says: ["`PodcastServerExclusivity.afterSync`", "reist nach dem Ende der Uebernahme"]),
            Line(path: inventory, marker: "Die Bereitschaft einer Quelle: `SourceReadiness`", says: ["`.address`/`.unreadableAddress`/`.account`"]),
            Line(path: inventory, marker: "| `RadioMapping` · `ICYMetadata`",
                 says: ["Android und Desktop: Sammelpunkt, ohne Gegenstueck bisher"], never: ["collection point"]),
            Line(path: inventory, marker: "| **Ordner fuer Podcast-Abos**", says: ["`PodcastFolder.fileable`", "Kontextmenue eines Abos (`podcastShowMenu`"]),
            Line(path: inventory, marker: "**Subsonic-Anmeldung: Token oder Schluessel", says: ["`SubsonicKeyMove`", "Host, fremder Port und Pfad"]),
            Line(path: inventory, marker: "| **Typfarben", says: ["`SurfaceTint.pillWord`", "#A64AD8"]),
            Line(path: "docs/features.md", marker: "Glass pill for playback",
                 says: ["the pill of a lower position above the mini player, which opens the player with the question",
                        "in the full player, where the question stands, it opens the log too"]),
            Line(path: "docs/features.de.md", marker: "Glas-Pille für Wiedergabe",
                 says: ["„Du warst schon weiter“", "der Pille eines niedrigeren Stands über der Mini-Leiste, die öffnet den Player mit der Frage",
                        "im vollen Player, wo die Frage steht, öffnet auch sie das Protokoll"]),
            Line(path: "docs/maer-sync-contract.md", marker: "`beliebt_stufe`"),
            Line(path: "docs/maer-sync-contract.md", marker: "## Always backwards compatible"),
        ]

        @Test("the line says what it must", arguments: lines)
        func theLineSaysIt(line: Line) throws {
            let file = try Tree.shared.file(line.path)
            Fence.eachFile([file], offenders: line.offenders(of: file)) { line.findings(in: $0) }
        }

        @Test("the German feature page names the question, not the notice before it")
        func theOldNoticeIsGone() throws {
            let file = try Tree.shared.file("docs/features.de.md")
            Fence.eachFile([file], offenders: [file.appending("Konflikt erkannt")]) {
                $0.text.contains("Konflikt erkannt") ? ["names the notice before the question"] : []
            }
        }

        /// The one sentence about the cost of a signpost says what it holds
        /// for, and what it does not: the snapshot and the switch.
        @Test("the inventory says once, and exactly, what is nearly free about a signpost")
        func theCostOfASignpost() throws {
            let file = try Tree.shared.file(Self.inventory)
            Fence.eachFile([file], offenders: [file.appending(". Das ist nahezu kostenlos. "), file.replacing("nahezu kostenlos", with: "billig")]) { file in
                let claims = file.text.components(separatedBy: ". ").filter { $0.contains("nahezu kostenlos") }
                guard claims.count == 1 else { return ["the claim stands \(claims.count) times"] }
                return ["gewoehnlicher Signpost", "`mxSignpost`", "Schalter"].filter { !claims[0].contains($0) }.map { "the claim does not name \($0)" }
            }
        }
    }
}
