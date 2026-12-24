// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Which colour a surface carries is one rule.
    @Suite struct TypeColourFenceTests {
        private static let home = "Sources/Views/MediaType+Tint.swift"

        /// A type's colour read past the rule: `type.tint`, `tab.tint`,
        /// `kind.tint` or an optional `)?.tint`, on a line that does not
        /// name `SurfaceTint`.
        static func unasked(in file: TreeFile) -> [String] {
            file.lines.enumerated().compactMap { number, line in
                guard line.contains("tint"), !line.contains("SurfaceTint"),
                      !line.trimmingCharacters(in: .whitespaces).hasPrefix("//"),
                      line.range(of: #"\b(type|tab|kind)\??\.tint\b|\)\?\.tint\b"#, options: .regularExpression) != nil else { return nil }
                return "line \(number + 1) reads a type colour without SurfaceTint"
            }
        }

        @Test("a type colour on a surface asks SurfaceTint")
        func noTypeColourWithoutSurfaceTint() throws {
            let files = try Tree.shared.shipped().filter { $0.path != Self.home }
            Fence.eachFile(files, offenders: ["type.tint", "tab?.tint", "kind.tint", "MediaType(id)?.tint"].map {
                TreeFile(path: "Sources/Views/X.swift", text: "Text(name)\n    .foregroundStyle(\($0))")
            }) { Self.unasked(in: $0) }
        }

        /// The bar sets its tint once; a fixed accent in it would stay orange
        /// beside a coloured bar.
        @Test("the mini player and the tab bar take the tint handed to them")
        func noFixedAccent() throws {
            let bars = try Tree.shared.files(["Sources/Views/MiniPlayerBar.swift", "Sources/Views/MediaTabBar.swift"])
            Fence.eachFile(bars, offenders: [bars[0].appending("\n.foregroundStyle(AppTheme.accent)")]) { file in
                file.code.contains("AppTheme.accent") ? ["a fixed accent"] : []
            }
        }
    }

    /// The root of every tab is one container that places all its sections.
    /// A lazy root on iOS 18 can place its rows over and over once a row
    /// arises above the visible part, and the app takes no touch any more.
    @Suite struct TabRootFenceTests {
        private static let home = "Sources/Views/TabContentLayout.swift"
        private static let tabs = ["Sources/Views/HomeView.swift", "Sources/Views/LibraryView.swift", "Sources/Views/PodcastsView.swift",
                                   "Sources/Views/Music/MusicView.swift", "Sources/Views/Radio/RadioView.swift"]

        @Test("every tab stands in the one container of its sections, and that one is not lazy")
        func everyTabNamesTheSharedRoot() throws {
            let files = try Tree.shared.files([Self.home] + Self.tabs)
            let name = "TabSectionStack {", container = "        VStack(alignment: .leading, spacing: TabContentLayout.sectionSpacing, content: content)"
            let root = try #require(files.first { $0.path == Self.home })
            Fence.wholeSet(files, offenders: Self.tabs.map { path in
                TreeFile(path: path, text: "ScrollView { LazyVStack(alignment: .leading, spacing: TabContentLayout.sectionSpacing) { a } }")
            } + [root.replacing(container, with: container.replacingOccurrences(of: "VStack", with: "LazyVStack"))]) { files in
                files.flatMap { file -> [String] in
                    if file.path == Self.home { return file.lines.contains(container) ? [] : ["\(file.path): the shared root places its sections another way"] }
                    return file.code.contains(name) ? [] : ["\(file.path): the tab does not stand in TabSectionStack"]
                }
            }
        }
    }

    /// The tab bar, the side column and the edges they share.
    @Suite struct TabBarFenceTests {
        /// The sizing engine of SwiftUI calls its candidates off the main
        /// actor in ways that cannot be listed; `MeasuredFits` and
        /// `MeasuredLadder` decide on the main render path instead.
        @Test("ViewThatFits stands nowhere")
        func viewThatFitsIsBanned() throws {
            Fence.eachFile(try Tree.shared.shipped(), offenders: [
                TreeFile(path: "Sources/Views/X.swift", text: "ViewThatFits(in: .horizontal) { a }"),
                TreeFile(path: "Sources/Views/X.swift", text: "ViewThatFits { a }"),
            ]) { file in
                file.code.range(of: #"\bViewThatFits\s*[({]"#, options: .regularExpression) == nil ? [] : ["ViewThatFits, take MeasuredFits or MeasuredLadder"]
            }
        }

        private static let column = "Sources/Views/VerticalBarSideReader.swift"

        @Test("a row that draws beyond its frame runs under the side column and ends before it")
        func everyRowReachesUnderTheSideColumn() throws {
            let files = try Tree.shared.sources()
            Fence.wholeSet(files, offenders: [
                TreeFile(path: "Sources/Views/X.swift", text: "ScrollView(.horizontal) { row }\n    .scrollClipDisabled()"),
                try files.at(Self.column).replacing(".scrollClipDisabled()", with: ""),
            ]) { StockDrift.findings(counts: passages(".scrollClipDisabled()", in: $0), stock: [Self.column: 1]) }
            let rows = passages(".rowReachesUnderSideColumn()", in: files).values.reduce(0, +)
            #expect(rows >= 20, "the fence read the rows: \(rows)")
        }

        /// The library's bar at the bottom and beside the column, the scopes
        /// of the search, and the sections of the settings.
        @Test("one tab bar: the library and the settings build the same one")
        func oneTabBar() throws {
            Fence.wholeSet(try Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/Views/X.swift", text: "MediaTabBar(cells: cells)"),
                TreeFile(path: "Sources/Views/SettingsView.swift", text: "HStack { cells }"),
            ]) {
                StockDrift.findings(counts: passages("MediaTabBar(", in: $0),
                                    stock: ["Sources/Views/LibraryView.swift": 2, "Sources/Views/SettingsView.swift": 1])
            }
        }

        /// A `UIView` takes touches: one that only measures, laid over the
        /// window, left nothing under it to tap.
        @Test("a UIKit view that only measures takes no touch")
        func measuringViewsTakeNoTouch() throws {
            let control = "Sources/Views/AirPlayButton.swift"
            let readers = try Tree.shared.sources().filter { $0.path != control && $0.code.contains(": UIViewRepresentable") }
            #expect(readers.count >= 2, "the fence read the readers: \(readers.map(\.path))")
            Fence.eachFile(readers, offenders: [
                TreeFile(path: "Sources/Views/X.swift", text: "struct Probe: UIViewRepresentable { func makeUIView() -> UIView { UIView() } }"),
            ]) { file in
                let views = file.code.components(separatedBy: ": UIViewRepresentable").count - 1
                let refused = file.code.components(separatedBy: "isUserInteractionEnabled = false").count - 1
                return refused < views ? ["\(views) measuring views, \(refused) refuse the touch"] : []
            }
        }

        /// The measure of the column has one name; whoever stands in or
        /// beside it reads that name.
        @Test("one measure for the side column: tabs, magnifier, cog and the playback bar beside it")
        func oneMeasureForTheSideColumn() throws {
            let stock = ["Sources/Views/SettingsView.swift": 2, "Sources/Views/SideColumnParts.swift": 1,
                         "Sources/Views/LibraryView.swift": 1, "Sources/Views/MiniPlayerBar.swift": 1]
            let files = try Tree.shared.sources()
            Fence.wholeSet(files, offenders: [
                try files.at("Sources/Views/SettingsView.swift").replacing(".frame(width: TabBarPlacement.sideMeasure)", with: ".frame(width: 46)"),
                try files.at("Sources/Views/MiniPlayerBar.swift").replacing("TabBarPlacement.sideMeasure - 2", with: "44"),
            ]) { StockDrift.findings(counts: passages("TabBarPlacement.sideMeasure", in: $0), stock: stock) }
        }

        private static func count(_ passage: String, in file: TreeFile) -> Int { file.code.components(separatedBy: passage).count - 1 }

        /// A presented stack does not inherit the edge from the one below, so
        /// every stack names it. The settings are the one page without an
        /// edge, once for each of its two forms.
        @Test("the top edge is soft in every stack, and only the settings carry none")
        func theTopEdgeIsSoft() throws {
            let edge = "Sources/Views/TopScrollEdge.swift"
            let files = try Tree.shared.sources()
            Fence.wholeSet(files, offenders: [
                TreeFile(path: "Sources/Views/X.swift", text: "NavigationStack { page }"),
                TreeFile(path: "Sources/Views/X.swift", text: "NavigationStack(path: $path) { page }"),
                TreeFile(path: "Sources/Views/X.swift", text: "page.scrollEdgeEffectStyle(.hard, for: .top)"),
                TreeFile(path: "Sources/Views/X.swift", text: "page.withoutTopScrollEdge()"),
                try files.at(edge).replacing(".soft, for: .top", with: ".hard, for: .top"),
            ]) { files in
                var found: [String] = []
                for file in files {
                    let stacks = file.code.ranges(of: #/NavigationStack\s*[({]/#).count
                    let edges = Self.count(".softTopScrollEdge()", in: file)
                    if stacks != edges { found.append("\(file.path): \(stacks) stacks, \(edges) edges") }
                }
                found += StockDrift.findings(counts: passages("scrollEdgeEffectStyle(", in: files), stock: [edge: 1])
                found += StockDrift.findings(counts: passages("scrollEdgeEffectStyle(.soft, for: .top)", in: files), stock: [edge: 1])
                found += StockDrift.findings(counts: passages("scrollEdgeEffectHidden(", in: files), stock: [edge: 1])
                found += StockDrift.findings(counts: passages(".withoutTopScrollEdge()", in: files), stock: ["Sources/Views/SettingsView.swift": 2])
                return found
            }
        }
    }

    /// A tab switch draws only the tabs it changes.
    @Suite struct TabSwitchFenceTests {
        /// Whether a text declares or sets an action of the environment as a
        /// closure: a closure as default value, a closure `@Entry`, or a
        /// closure handed to `.environment`. A closure is new at every draw
        /// of its writer, so every reader draws again.
        static func setsAClosure(_ text: String) -> Bool {
            text.contains(#/defaultValue: (@MainActor )?\([^)]*\) (async )?-> |@Entry var \w+: (@MainActor )?\([^)]*\) -> /#)
                || text.contains(#/\.environment\(\\\.\w+\) \{/#)
        }

        @Test("no action comes down the environment as a closure")
        func noClosureInTheEnvironment() throws {
            Fence.eachFile(try Tree.shared.sources(), offenders: [
                "    static var defaultValue: @MainActor (PodcastRoute) -> Void = { _ in }",
                "    @Entry var closePlayer: @MainActor () -> Void = {}",
                "            .environment(\\.closePlayer) { slideOutAndDismiss() }",
            ].map { TreeFile(path: "Sources/Views/X.swift", text: $0) }) { file in
                Self.setsAClosure(file.code) ? ["a closure in the environment"] : []
            }
            for clean in ["    static var defaultValue: KeyedAction<PodcastRoute> { .none }",
                          "    @Entry var closePlayer: KeyedAction<Void> = .none",
                          "            .environment(\\.closePlayer, KeyedAction(key: \"player.overlay\") { _ in slideOutAndDismiss() })"] {
                #expect(!Self.setsAClosure(clean), "\(clean)")
            }
        }

        private static let library = "Sources/Views/LibraryView.swift"
        private static let ways = [("pushPodcastRoute", "podcast"), ("pushBookDetail", "book"), ("pushFreeAudiobooksRoute", "freeAudiobooks"),
                                   ("pushLibraryListRoute", "libraryList"), ("pushMusicRoute", "music"), ("pushRadioRoute", "radio")]

        /// The code from `start` to the end of its declaration at four
        /// spaces, empty when it is gone.
        static func slice(_ text: String, from start: String) -> String {
            guard let begin = text.range(of: start) else { return "" }
            let rest = text[begin.lowerBound...]
            return rest.range(of: "\n    }\n").map { String(rest[..<$0.upperBound]) } ?? String(rest)
        }

        /// Only the stack of the tabs sets a push, each from the one set made
        /// for its tab, and the push reads the tab's path when it runs.
        @Test("each tab takes its six push actions from one set made for it")
        func theTabStackSetsItsPushes() throws {
            let files = try Tree.shared.sources()
            let library = try files.at(Self.library)
            let path = "var next = navigationPaths[type] ?? NavigationPath()"
            Fence.wholeSet(files, offenders: Self.ways.map { library.replacing(".environment(\\.\($0.0), pushes.\($0.1))", with: "") } + [
                library.replacing("pushes.music)", with: "TabPushSet(tab: .music, pusher: self).music)"),
                library.replacing(path, with: "var next = path"),
                TreeFile(path: "Sources/Views/X.swift", text: "page.environment(\\.pushMusicRoute, KeyedAction(key: \"x\") { _ in })"),
            ]) { files in
                var found: [String] = []
                for (key, way) in Self.ways {
                    found += StockDrift.findings(counts: passages(".environment(\\.\(key),", in: files), stock: [Self.library: 1])
                    found += StockDrift.findings(counts: passages(".environment(\\.\(key), pushes.\(way))", in: files), stock: [Self.library: 1])
                }
                found += StockDrift.findings(counts: passages("TabPushSet(tab: type, pusher: self)", in: files), stock: [Self.library: 1])
                let push = files.filter { $0.path == Self.library }.map { Self.slice($0.code, from: "func push<Value: Hashable>(_ value: Value, to type: MediaType)") }
                if push.contains(where: { !$0.contains(path) }) { found.append("the push does not read the tab's path when it runs") }
                return found
            }
        }

        /// The rows of what was heard ask the stores; read in drawing, they
        /// ask at every tab switch.
        @Test("Start and the music tab read their rows of what was heard in a task, not in drawing")
        func theHeardRowsAreNotReadInDrawing() throws {
            let home = try Tree.shared.file("Sources/Views/HomeView.swift")
            let music = try Tree.shared.file("Sources/Views/Music/MusicView.swift")
            Fence.wholeSet([home, music], offenders: [
                home.replacing("private var recentlyPlayedSection: some View {",
                               with: "private var recentlyPlayedSection: some View {\n        let entries = listenAgain(limit: 3)"),
                home.replacing(".task(id: ListenAgainKey.home(", with: ".task(id: Key("),
                music.replacing(".task(id: ListenAgainKey.music(", with: ".task(id: Key("),
                music.appending("\n    private var recentlyPlayedEntries: [RecentlyPlayedRow.Entry] {\n"),
            ]) { files in
                var found: [String] = []
                for file in files {
                    let isHome = file.path == home.path
                    if !file.code.contains(isHome ? ".task(id: ListenAgainKey.home(" : ".task(id: ListenAgainKey.music(") {
                        found.append("\(file.path): no task")
                    }
                    if file.code.contains("private var recentlyPlayedEntries: [RecentlyPlayedRow.Entry] {") { found.append("\(file.path): reads in drawing") }
                    if isHome {
                        let section = Self.slice(file.code, from: "private var recentlyPlayedSection: some View")
                        if section.isEmpty || section.contains("listenAgain(") { found.append("\(file.path): the section reads the stores") }
                    }
                }
                return found
            }
        }
    }
}

extension TextGate {
    @Suite struct TypeColourRowFenceTests {
        @Test("the inventory row of the type colours names the word on the pill and the violet the rule gives")
        func theInventoryNamesTheChoice() throws {
            let rows = try Tree.shared.file("docs/components.md")
            let violet = "#A64AD8"
            Fence.eachFile([rows], offenders: [rows.replacing(violet, with: "#A64AD9"), rows.replacing("`SurfaceTint.pillWord`", with: "")]) { file in
                guard let row = file.lines.first(where: { $0.hasPrefix("| **Typfarben") }) else { return ["the row is gone"] }
                return [violet, "`SurfaceTint.pillWord`"].filter { !row.contains($0) }.map { "the row does not name \($0)" }
            }
        }
    }
}
