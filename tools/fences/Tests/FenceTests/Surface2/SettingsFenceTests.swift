// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The settings store has one door.
    @Suite struct SettingsDoorFenceTests {
        /// The homes of the store: the door itself, spread over several
        /// files, the listening stock, the stamps beside it, the storage layer.
        static func isAHome(_ path: String) -> Bool {
            path.hasPrefix("Sources/Storage/")
                || ["Ablage.swift", "ListeningStore.swift", "MusicServerStamps.swift"].contains { path.hasSuffix("/" + $0) }
                || (path.split(separator: "/").last ?? "").hasPrefix("AppStorageKeys")
        }

        @Test("outside the door, the stock and the storage layer nobody names the standard settings")
        func onlyTheDoorsTouchTheStore() throws {
            let files = try Tree.shared.sources().filter { !Self.isAHome($0.path) }
            Fence.eachFile(files, offenders: [
                TreeFile(path: "Sources/Views/X.swift", text: "let on = UserDefaults.standard.bool(forKey: key)"),
                TreeFile(path: "Sources/Views/X.swift", text: "let on = UserDefaults\n    .standard.bool(forKey: key)"),
            ]) { file in
                let count = file.squeezed.replacingOccurrences(of: " ", with: "").components(separatedBy: "UserDefaults.standard").count - 1
                return count > 0 ? ["\(count) times UserDefaults.standard"] : []
            }
        }

        /// The default value in a function head (`defaults: UserDefaults =
        /// .standard`) is the seam a witness hands its own store through; in
        /// the app it reaches the store past the door all the same.
        /// STOCK WITHOUT SINGLE REASONS: one reason covers every entry, the
        /// seam of a store that is not behind the door yet.
        static let seams: [String: Int] = [
            "Sources/Models/RadioGenreSources.swift": 2,
            "Sources/Networking/AccessFollowers.swift": 1,
            "Sources/Networking/BookmarkQueue.swift": 1,
            "Sources/Networking/FileDownloader.swift": 1,
            "Sources/Networking/PodcastCloudSync.swift": 1,
            "Sources/Networking/UserChoiceCloudSync.swift": 1,
            "Sources/Providers/LocalProvider.swift": 1,
            "Sources/Views/BookmarkMeasure.swift": 1,
        ]

        @Test("the seam of a store past the door is counted per file, and the stock only falls")
        func theSeamDefaults() throws {
            let files = try Tree.shared.sources().filter { !Self.isAHome($0.path) }
            Fence.wholeSet(files, offenders: [
                TreeFile(path: "Sources/Views/X.swift", text: "func f(defaults:UserDefaults=.standard) {}"),
                TreeFile(path: "Sources/Models/RadioGenreSources.swift", text: "// func f(defaults: UserDefaults = .standard)"),
            ]) { files in
                var counts: [String: Int] = [:]
                for file in files {
                    let count = file.squeezed.replacingOccurrences(of: " ", with: "").components(separatedBy: "UserDefaults=.standard").count - 1
                    if count > 0 { counts[file.path] = count }
                }
                return StockDrift.findings(counts: counts, stock: Self.seams)
            }
        }

        @Test("the homes: the door in every one of its files, no view")
        func theHomes() {
            #expect(Self.isAHome("Sources/Models/AppStorageKeys+Door.swift") && Self.isAHome("Sources/Storage/CarrierRows.swift"))
            #expect(!Self.isAHome("Sources/Views/SettingsView.swift"))
        }
    }

    /// Every row of the settings stands on one text edge.
    @Suite struct SettingsRowsFenceTests {
        private static let root = "Sources/Views/SettingsView.swift"
        private static let declaration = "(?:struct|class|enum)\\s+([A-Z][A-Za-z0-9_]*)[^{\\n]*:[^{\\n]*\\bView\\b"

        /// The views a file declares.
        static func views(of file: TreeFile) throws -> [String] {
            let pattern = try NSRegularExpression(pattern: declaration)
            let text = file.code
            return pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
                Range($0.range(at: 1), in: text).map { String(text[$0]) }
            }
        }

        /// The settings files: the file of the settings and every file whose
        /// view it builds, followed through all views they build in turn. A
        /// view that nobody builds there does not count, nor a member call.
        static func reached(from root: String, in files: [TreeFile]) throws -> Set<String> {
            var home: [String: Set<String>] = [:]
            for file in files { for name in try views(of: file) { home[name, default: []].insert(file.path) } }
            // Looks behind instead of taking the sign before, or `AnyView(Page(` hides the page.
            let build = try NSRegularExpression(pattern: "(?<![A-Za-z0-9_.])([A-Z][A-Za-z0-9_]*)\\s*\\(")
            let code = Dictionary(files.map { ($0.path, $0.code) }, uniquingKeysWith: { first, _ in first })
            var seen: Set<String> = [root]
            var todo = [root]
            while let path = todo.popLast() {
                let text = code[path] ?? ""
                for match in build.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    guard let range = Range(match.range(at: 1), in: text) else { continue }
                    for next in home[String(text[range])] ?? [] where seen.insert(next).inserted { todo.append(next) }
                }
            }
            return seen
        }

        /// A row's own indent: a leading or horizontal padding, with any
        /// value or none, alone or in a set, or an inset.
        static func ownIndent(_ line: String) -> Bool {
            line.range(of: #"\.padding\(\s*(\.(leading|horizontal)\s*[,)]|\[[^\]]*\.(leading|horizontal))|EdgeInsets\("#,
                       options: .regularExpression) != nil
        }

        /// Lines that move something off the text edge and are no row indent.
        static let notRowIndents: [String: String] = [
            "SettingsView.swift: .padding(.horizontal, 12)": "the inner padding of a tab choice capsule",
            "SettingsView.swift: .padding(.horizontal)": "the strip of tab choices above the list",
            "PremiumFeedsSection.swift: .padding(.horizontal, 6).padding(.vertical, 2)": "the capsule that names a feed's class",
            "SetupView.swift: .padding(.horizontal)": "the button pinned below the setup form",
            "RowsSettingsView.swift: .padding(.leading, row.group == nil ? 0 : groupIndent)": "the switches of a group under its title, by a scaled value",
            "CardPillControls.swift: .padding(.horizontal, 14)": "the glyph-and-word capsule",
            "CardPillControls.swift: .padding(.horizontal, 9)": "the card corner capsule",
            "MediaTabBar.swift: .padding(.horizontal, TabBarMetrics.Capsule.horizontalPadding)": "a cell of the upright section bar",
            "MediaTabBar.swift: .padding(.horizontal, Self.pillGap)": "the end padding of the section bar's capsule",
        ]

        static func indents(_ files: [TreeFile]) throws -> [String] {
            let settings = try reached(from: root, in: files)
            var found: [String] = []
            for page in ["RowsSettingsView.swift", "SourcesSettingsView.swift", "Podcasts/PremiumFeedsSection.swift"]
            where !settings.contains("Sources/Views/" + page) { found.append("the settings do not reach \(page)") }
            var used: Set<String> = []
            for file in files where settings.contains(file.path) {
                for line in file.codeLines.map(String.init) where ownIndent(line) {
                    let entry = "\(file.name): \(line.trimmingCharacters(in: .whitespaces))"
                    if notRowIndents[entry] != nil { used.insert(entry) } else { found.append(entry) }
                }
            }
            return found + Set(notRowIndents.keys).subtracting(used).map { "an exception whose line is gone: \($0)" }
        }

        @Test("no row of the settings indents itself by a number of its own")
        func everyRowStandsOnOneEdge() throws {
            let files = try Tree.shared.sources()
            let rows = try files.at("Sources/Views/RowsSettingsView.swift")
            let forms = [".padding(.leading, wide ? 0 : 16)", ".padding(.horizontal, inset)", ".padding([.leading, .top], 4)",
                         ".padding(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 0))"]
            try Fence.wholeSet(files, offenders: forms.map { rows.appending("\nText(title)\n    \($0)\n") }) { try Self.indents($0) }
            #expect(!Self.ownIndent(".padding(.vertical, 4)") && !Self.ownIndent(".padding([.top, .bottom], 4)"))
        }

        @Test("the reach follows what a view builds, not what it names")
        func theReach() throws {
            let files = [("A", "struct A: View { var body: some View { AnyView(B(x: 1)); c.D() } }"), ("B", "struct B: View { let x: Int }"),
                         ("C", "struct C: View {}"), ("D", "struct D: View {}")].map { TreeFile(path: "\($0.0).swift", text: $0.1) }
            #expect(try Self.reached(from: "A.swift", in: files) == ["A.swift", "B.swift"])
        }

        private static let style = ".labelStyle(RowLabelStyle())"

        /// Who sets the style of the rows, each stack that hosts a settings
        /// page and the two components whose label a style from outside does
        /// not reach.
        /// STOCK WITHOUT SINGLE REASONS: one reason covers every entry, the
        /// style does not travel from the settings to these places.
        static let styled: [String: Int] = [
            "Sources/Views/LibraryView.swift": 1, "Sources/Views/PodcastsView.swift": 2,
            "Sources/Views/Podcasts/PodcastShowView.swift": 1, "Sources/Views/SetupView.swift": 1,
            "Sources/Views/ResumeMessageBanner.swift": 1, "Sources/Views/AppSwitch.swift": 1, "Sources/Views/HintLine.swift": 1,
        ]

        /// The text after an opening brace up to its closing one, and what
        /// follows it.
        static func block(_ text: Substring) -> (body: Substring, after: Substring)? {
            guard let open = text.firstIndex(of: "{") else { return nil }
            var depth = 0
            var index = open
            while index < text.endIndex {
                if text[index] == "{" { depth += 1 }
                if text[index] == "}" { depth -= 1 }
                index = text.index(after: index)
                if depth == 0 { return (text[text.index(after: open)..<index], text[index...]) }
            }
            return nil
        }

        /// The stacks outside the settings that show a settings page, and
        /// the first screen's own, without the style behind them.
        static func bareStacks(_ files: [TreeFile]) throws -> [String] {
            let settings = try reached(from: root, in: files)
            var pages: Set<String> = []
            for file in files where settings.contains(file.path) { pages.formUnion(try views(of: file)) }
            let first = try NSRegularExpression(pattern: "([A-Z][A-Za-z0-9_]*)\\s*[({]")
            var found: [String] = []
            for file in files where file.path.hasPrefix("Sources/Views/") {
                let firstScreen = file.name == "SetupView.swift"
                guard firstScreen || !settings.contains(file.path) else { continue }
                let code = file.code
                for range in code.ranges(of: "NavigationStack") {
                    guard let (body, after) = block(code[range.lowerBound...]) else { continue }
                    let inside = String(body)
                    let root = first.firstMatch(in: inside, range: NSRange(inside.startIndex..., in: inside))
                        .flatMap { Range($0.range(at: 1), in: inside) }.map { String(inside[$0]) }
                    guard firstScreen || root.map(pages.contains) == true else { continue }
                    if !after.prefix(400).contains(style) { found.append("\(file.path): a stack of a settings page without the row style") }
                }
            }
            return found
        }

        @Test("every stack that hosts a settings page outside the settings sets the row style, the sheet itself too")
        func everyHostSetsTheStyle() throws {
            let files = try Tree.shared.sources()
            let library = try files.at("Sources/Views/LibraryView.swift")
            try Fence.wholeSet(files, offenders: [
                library.replacing(Self.style, with: ""),
                TreeFile(path: "Sources/Views/X.swift", text: "struct X: View { var body: some View { NavigationStack { PodcastSourceView() } } }"),
            ]) { try Self.bareStacks($0) }
        }

        @Test("the row style is set where a settings page is hosted and in the switch and the hint line, nowhere else")
        func theStyleStands() throws {
            let files = try Tree.shared.sources()
            Fence.wholeSet(files, offenders: [
                try files.at("Sources/Views/HintLine.swift").replacing(Self.style, with: ""),
                TreeFile(path: "Sources/Views/X.swift", text: "Label(title, systemImage: symbol)\n    .labelStyle(RowLabelStyle())"),
            ]) { StockDrift.findings(counts: passages(Self.style, in: $0), stock: Self.styled) }
        }
    }
}
