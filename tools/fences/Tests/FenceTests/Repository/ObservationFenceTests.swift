// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

/// The views a file declares, each with its extent.
enum ViewReader {
    struct Declaration: Sendable {
        let name: String
        let firstLine: Int
        let lastLine: Int
        let text: String
    }

    static let observationMarkers = ["@ObservedObject", "@StateObject", "@EnvironmentObject", "@Bindable"]

    private static let read = FileMemo<[Declaration]> { file in
        let lines = file.lines
        var found: [Declaration] = []
        var index = 0
        while index < lines.count {
            guard let name = declaredViewName(in: lines[index]) else {
                index += 1
                continue
            }
            var depth = 0
            var started = false
            var end = index
            while end < lines.count {
                depth += lines[end].utf8.reduce(0) { $0 + ($1 == UInt8(ascii: "{") ? 1 : $1 == UInt8(ascii: "}") ? -1 : 0) }
                if lines[end].contains("{") { started = true }
                if started, depth <= 0 { break }
                end += 1
            }
            let last = min(end, lines.count - 1)
            found.append(Declaration(name: name, firstLine: index + 1, lastLine: last + 1, text: lines[index...last].joined(separator: "\n")))
            index = last + 1
        }
        return found
    }

    static func declarations(of file: TreeFile) -> [Declaration] { read.value(of: file) }

    /// The name behind `struct Name: View {`, also with a generic list and
    /// for a `ViewModifier`, which owns a body and runs again with it.
    static func declaredViewName(in line: String) -> String? {
        guard line.contains("struct "), line.contains("{") else { return nil }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.hasPrefix("//"), let start = trimmed.range(of: "struct ") else { return nil }
        let rest = trimmed[start.upperBound...]
        let name = String(rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
        guard !name.isEmpty, let colon = rest.firstIndex(of: ":"), let brace = rest.firstIndex(of: "{"), colon < brace else { return nil }
        let words = rest[rest.index(after: colon)..<brace].split { !$0.isLetter && !$0.isNumber }
        return words.contains("View") || words.contains("ViewModifier") ? name : nil
    }

    /// Whether a declaration observes `publisher` itself.
    static func observes(_ publisher: String, in text: String) -> Bool {
        text.split(separator: "\n").contains { line in
            line.contains(publisher) && observationMarkers.contains(where: line.contains)
                && !line.trimmingCharacters(in: .whitespaces).hasPrefix("//")
        }
    }
}

extension SourceFences {
    /// A view that shows a state of a store observes the store or is handed
    /// the value. A read past an observation is current only while a page
    /// above happens to observe, and goes stale when that page stops. A read
    /// through another object, such as a model that asks the store while it
    /// computes, passes this.
    @Suite struct ObservationFenceTests {
        private static func planted(_ text: String) -> TreeFile { TreeFile(path: "Sources/Views/X.swift", text: text) }

        /// The lines that match outside a comment while the smallest view
        /// around them does not observe `publisher`.
        static func reads(_ file: TreeFile, matching pattern: String, unlessObserving publisher: String) -> [Int] {
            let blocks = ViewReader.declarations(of: file)
            return CodeReader.codeLines(file).filter { CodeReader.count(pattern, in: $0.line) > 0 }.map(\.number).filter { number in
                let holder = blocks.filter { $0.firstLine <= number && number <= $0.lastLine }
                    .min { $0.lastLine - $0.firstLine < $1.lastLine - $1.firstLine }
                return holder.map { !ViewReader.observes(publisher, in: $0.text) } ?? true
            }
        }

        // MARK: The downloads

        static let managerPath = "Sources/Networking/DownloadManager.swift"

        /// The questions that answer from the published state. The published
        /// properties are read from the manager, so a new one is measured
        /// without a change here.
        static let queries = ["isDownloaded", "isDeletableDownload", "isDownloading", "hasPartialDownload", "downloadSize"]

        static func publishedProperties(_ manager: TreeFile) -> [String] {
            CodeReader.groups(#"@Published\s+(?:(?:file)?private\(set\)\s+)?var\s+(\w+)"#, in: manager.text).map { $0[1] }
        }

        /// The names a file binds to the manager without observing it: a read
        /// through one is the same read.
        static func unobservedNames(_ file: TreeFile) -> [String] {
            CodeReader.codeLines(file).compactMap { _, line in
                guard line.contains("DownloadManager.shared"), !ViewReader.observationMarkers.contains(where: line.contains) else { return nil }
                return CodeReader.groups(#"\b(?:let|var)\s+(\w+)\b[^=\n{]*(?:=|\{)\s*DownloadManager\.shared\b"#, in: line).first?[1]
            }
        }

        /// Each member is covered by the notifier that carries it: observing
        /// the stock does not wake a view for the progress of one item.
        static func unobservedReads(_ file: TreeFile, members: [String]) -> [Int] {
            guard file.text.contains("DownloadManager.shared") else { return [] }
            let holders = ([#"DownloadManager\.shared"#] + unobservedNames(file).map { #"\b"# + $0 }).joined(separator: "|")
            let ofOneItem = members.filter { ["phase", "isDownloading"].contains($0) }, ofTheStock = members.filter { !ofOneItem.contains($0) }
            return Set([(ofOneItem, "ItemDownloadProgress"), (ofTheStock, "DownloadManager.stock")].flatMap { group, notifier in
                group.isEmpty ? [] : reads(file, matching: "(?:\(holders))" + #"\.(?:"# + group.joined(separator: "|") + #")\b"#, unlessObserving: notifier)
            }).sorted()
        }

        /// The function a line stands in: the first declaration on the way up
        /// through lines indented less. A property or a body answers nil; a
        /// function beside it is not on the way.
        static func enclosingFunction(ofLine number: Int, in file: TreeFile) -> String? {
            func indent(_ line: String) -> Int { line.prefix { $0 == " " }.count }
            var level = indent(file.lines[number - 1])
            for line in file.lines[..<(number - 1)].reversed() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty, !trimmed.hasPrefix("//"), indent(line) < level else { continue }
                level = indent(line)
                if let function = CodeReader.groups(#"\bfunc\s+(\w+)"#, in: trimmed).first { return function[1] }
                if CodeReader.count(#"^(?:(?:private|fileprivate|internal|public|static|nonisolated|@\w+)\s+)*(?:var|init|subscript|struct|enum|class|extension)\b"#, in: trimmed) > 0 { return nil }
            }
            return nil
        }

        static let downloadStock: [String: (count: Int, reason: String)] = [
            "BookGridComponents.swift": (1, "the badge of a downloaded book in its row; the library page above it observes until the publisher is finer"),
            "PodcastComponents.swift": (4, "three reads of the episode row (delete, offline, badge) that rely on the host, and one closure handed to a scope that observes and evaluates it"),
            "PodcastHelpers.swift": (2, "the context menu of an episode, which observes nothing"),
        ]

        /// Reads at the time of a call, never in a body. Each is free for one
        /// function of one file, and each must still stand.
        static let callTimeReads: [(place: String, reason: String)] = [
            ("PodcastAutoContinue.swift next", "picks the next episode when one ends"),
            ("PodcastSections.swift snapshot", "a snapshot of the state, called only from tasks and async functions"),
            ("PodcastsView.swift compute", "a token of a change that is itself a way of publishing"),
            ("BookProgressReport.swift text", "the report of the diagnosis, built once when a book is tapped"),
        ]

        @Test("no view reads the state of the downloads without observing it")
        func viewsDoNotReadDownloadStateWithoutObserving() throws {
            let manager = try Tree.shared.file(Self.managerPath)
            let free = Set(Self.callTimeReads.map(\.place))
            try Fence.wholeSet(Tree.shared.files(in: ["Sources/Views"]) + [manager], offenders: [
                Self.planted("struct Row: View {\n    var body: some View {\n        Text(DownloadManager.shared.isDownloaded(itemId: id) ? \"a\" : \"b\")\n    }\n}"),
                manager.replacing("func isDownloaded(", with: "func other("), manager.replacing("@Published", with: "@Kept"),
            ]) { files in
                let source = try files.at(manager.path)
                let published = Self.publishedProperties(source)
                var seen: Set<String> = []
                let counts = CodeReader.counts(files.filter { $0.path != manager.path }) { file in
                    Self.unobservedReads(file, members: published + Self.queries).count { line in
                        guard let function = Self.enclosingFunction(ofLine: line, in: file), free.contains("\(file.name) \(function)") else { return true }
                        seen.insert("\(file.name) \(function)")
                        return false
                    }
                }
                return allOf(
                    StockDrift.findings(counts: counts, stock: Self.downloadStock.mapValues(\.count)),
                    free.subtracting(seen).sorted().map { "\($0): named and reads nothing" },
                    ["downloadedItemIds", "phase", "totalDownloadsSize", "sizeByItem"].filter { !published.contains($0) }.map { "\($0): no published property" },
                    Self.queries.filter { !source.text.contains("func \($0)(") }.map { "\($0): no question of the manager" })
            }
        }

        @Test("the counter sees a read past the observation, also through a name, and no action")
        func theCounterSeesTheReadAndOnlyTheUnobservedOne() {
            func lines(_ text: String) -> [Int] { Self.unobservedReads(Self.planted(text), members: ["isDownloaded", "phase"]) }
            func row(_ observed: String, _ read: String) -> String {
                "struct Row: View {\n    \(observed)\n    var body: some View {\n        \(read)\n    }\n}"
            }
            let badge = "Text(DownloadManager.shared.isDownloaded(itemId: id) ? \"a\" : \"b\")"
            let stock = "@ObservedObject private var downloadStock = DownloadManager.stock"
            #expect(lines(row("", badge)) == [4])
            #expect(lines(row(stock, badge)).isEmpty)
            #expect(lines(row(stock, "if DownloadManager.shared.phase[id] != nil { Text(\"a\") }")) == [4], "the stock does not wake a view for progress")
            #expect(lines(row("// DownloadManager.shared.isDownloaded", "Button(\"x\") { DownloadManager.shared.deleteDownload(itemId: id) }")).isEmpty)
            #expect(lines("let p = DownloadManager.shared.phase[id]") == [1], "outside a view it counts too")
            #expect(lines(row("private var downloads: DownloadManager { DownloadManager.shared }", "if downloads.isDownloaded(itemId: id) { Text(\"a\") }")) == [4])
            #expect(lines(row("private let held = DownloadManager.shared", "if held.phase[id] != nil { Text(\"b\") }")) == [4])
        }

        @Test("a read is free inside its function, not in a property or a body below it")
        func theFunctionAroundALine() {
            let page = Self.planted("""
            struct Page: View {
                static func compute() -> String {
                    let token = DownloadManager.shared.downloadedItemIds
                    return "\\(token)"
                }
                private var badge: Bool {
                    DownloadManager.shared.isDownloaded(itemId: id)
                }
                var body: some View {
                    Text("x")
                }
            }
            """)
            #expect(Self.enclosingFunction(ofLine: 3, in: page) == "compute")
            #expect(Self.enclosingFunction(ofLine: 7, in: page) == nil)
            #expect(Self.enclosingFunction(ofLine: 10, in: page) == nil)
        }

        // MARK: The lock of a paid feed

        static let lockPattern = #"PodcastSubscriptions\.(?:isPremiumFeed|isManuallyMarkedPremium)\(|\.lock\(feedURL:"#

        /// Cells and pages that carry no observer of the store, because a
        /// frequent publisher in a scrolling container costs every cell; each
        /// is drawn again by its host.
        static let lockStock: [String: (count: Int, reason: String)] = [
            "PodcastComponents.swift": (2, "the lock on the featured card and on the tile of a recommendation"),
            "LatestEpisodesGrid.swift": (1, "the locks of its row, asked once"),
            "HomeView.swift": (2, "the lock on the show and on the episode of Rediscover"),
            "MixedMediaPage.swift": (1, "the lock on an episode"),
            "PodcastsView.swift": (1, "the lock on the page Continue"),
        ]

        @Test("no view reads the mark of a paid feed without observing the subscriptions")
        func viewsDoNotReadThePremiumMarkWithoutObserving() throws {
            func locks(_ file: TreeFile) -> Int {
                guard file.text.contains("Premium") || file.text.contains(".lock(") else { return 0 }
                return Self.reads(file, matching: Self.lockPattern, unlessObserving: "PodcastSubscriptions.shared").count
            }
            func view(_ observed: String, _ read: String) -> TreeFile {
                Self.planted("struct Tile: View {\n    \(observed)\n    var body: some View {\n        \(read)\n    }\n}")
            }
            try Fence.wholeSet(Tree.shared.files(in: ["Sources/Views"]), offenders: [
                view("", "Lock(PodcastSubscriptions.isPremiumFeed(url))"), view("", "Lock(subs.lock(feedURL: url))"),
            ]) { StockDrift.findings(counts: CodeReader.counts($0, locks), stock: Self.lockStock.mapValues(\.count)) }
            #expect(locks(view("@ObservedObject private var subs = PodcastSubscriptions.shared", "if PodcastSubscriptions.isManuallyMarkedPremium(url) { Text(\"x\") }")) == 0)
        }

        @Test("the reader of the views finds a view and a modifier, also behind a generic list")
        func theReaderFindsTheViews() {
            #expect(ViewReader.declaredViewName(in: "struct Plain: View {") == "Plain")
            #expect(ViewReader.declaredViewName(in: "private struct Scope<Content: View>: View {") == "Scope")
            #expect(ViewReader.declaredViewName(in: "private struct Menu: ViewModifier {") == "Menu")
            #expect(ViewReader.declaredViewName(in: "struct Rules: Equatable {") == nil)
            #expect(ViewReader.declaredViewName(in: "// struct Commented: View {") == nil)
        }
    }
}
