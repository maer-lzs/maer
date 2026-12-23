// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The observation of a publisher that reports often belongs in the smallest
    /// view that shows the value, never in one that carries scroll content: the
    /// body of that one runs again on every report. Measured on one download of
    /// 100 steps: the stock of the downloads reports 3 times, its progress 102.
    @Suite struct ObserverPlaceFenceTests {
        /// The publishers whose place matters: how an observation names each,
        /// how many may sit in a view with scroll content, and why.
        static let publishers: [String: (spelling: String, allowed: Int, reason: String)] = [
            "DownloadStock": ("DownloadManager.stock", 3, "the two pages of the downloads and the library's row of them, which are the downloaded set"),
            "DownloadProgress": ("ItemDownloadProgress", 0, "reports every step of a download"),
            "PodcastSubscriptions": ("PodcastSubscriptions.shared", 11, "the pages of the shows and of a folder ask the locks of their tiles while observing the store"),
            "ABSPodcastProvider": ("ABSPodcastProvider.shared", 3, "the pages that list the server's shows"),
        ]

        static let observations = ["@ObservedObject", "@StateObject", "@EnvironmentObject", "@Bindable"]

        /// What scrolls. A stack of rows, `Grid` and `ForEach` do not. Of the tab
        /// styles only the paged one does. `DetailScrollColumns` and
        /// `DetailListColumns` lay what a page hands them into a `ScrollView`
        /// and a `List`.
        static let scrolling = ["ScrollView", "List(", "List {", "LazyVGrid", "LazyHGrid", "LazyVStack", "LazyHStack",
                                "Form(", "Form {", "PageTabViewStyle", ".tabViewStyle(.page", "DetailScrollColumns", "DetailListColumns"]

        /// A declared view with its extent. A `ViewModifier` counts as one: it
        /// owns a body and runs again with it.
        struct Declaration {
            let name: String
            let lines: ClosedRange<Int>
            let scrolls: Bool
        }

        private static let head = Pattern(#"\bstruct (\w+)[^:{]*:([^{]*)\{"#)
        private static let view = Pattern(#"\b(?:View|ViewModifier)\b"#)

        static func declaredView(in line: String) -> String? {
            guard line.contains("struct "), !line.trimmingCharacters(in: .whitespaces).hasPrefix("//"),
                  let match = head.matches(in: line).first, view.isFound(in: match[2]) else { return nil }
            return match[1]
        }

        static func scrolls(_ lines: some Sequence<String>) -> Bool {
            lines.contains { line in
                !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") && scrolling.contains { line.contains($0) }
            }
        }

        static func declarations(in lines: [String]) -> [Declaration] {
            var found: [Declaration] = []
            var index = 0
            while index < lines.count {
                guard let name = declaredView(in: lines[index]) else { index += 1; continue }
                var depth = 0
                var end = index
                while end < lines.count {
                    for character in lines[end].utf8 {
                        if character == UInt8(ascii: "{") { depth += 1 }
                        if character == UInt8(ascii: "}") { depth -= 1 }
                    }
                    if depth <= 0 { break }
                    end += 1
                }
                let last = min(end, lines.count - 1)
                found.append(Declaration(name: name, lines: index...last, scrolls: scrolls(lines[index...last])))
                index = last + 1
            }
            return found
        }

        /// The observations in views with scroll content, per publisher. One
        /// the reader cannot place is a finding of its own, or it would leave
        /// the count in silence.
        static func misplaced(in file: TreeFile) -> [String: Int] {
            guard publishers.values.contains(where: { file.text.contains($0.spelling) }) else { return [:] }
            let blocks = declarations(in: file.lines)
            var found: [String: Int] = [:]
            for (number, line) in file.lines.enumerated()
            where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") && observations.contains(where: { line.contains($0) }) {
                for (name, publisher) in publishers where line.contains(publisher.spelling) {
                    if let holder = blocks.first(where: { $0.lines.contains(number) }) {
                        if holder.scrolls { found[name, default: 0] += 1 }
                    } else {
                        found["\(file.name):\(number + 1) \(name) in no view the reader knows", default: 0] += 1
                    }
                }
            }
            return found
        }

        @Test("an observation of a publisher that reports often sits in no scrolling container beyond the stock")
        func frequentPublishersAreNotObservedInScrollingContainers() throws {
            try Fence.stock(Tree.shared.files(in: ["Sources/Views"]), keyed: Self.publishers.mapValues(\.allowed).filter { $0.value > 0 }, offenders:
                Self.publishers.values.sorted { $0.spelling < $1.spelling }.map { publisher in
                    TreeFile.planted("struct P: View {\n    @ObservedObject var x = \(publisher.spelling)\n    var body: some View { ScrollView { Text(\"x\") } }\n}")
                } + [TreeFile.planted("@ObservedObject var x = PodcastSubscriptions.shared")], counts: Self.misplaced)
        }

        @Test("the reader finds a view, also generic and as a modifier, and every way of scrolling")
        func theReader() {
            #expect(Self.declaredView(in: "struct Plain: View {") == "Plain")
            #expect(Self.declaredView(in: "private struct Scope<Content: View>: View {") == "Scope")
            #expect(Self.declaredView(in: "private struct Menu: ViewModifier {") == "Menu")
            #expect(Self.declaredView(in: "struct Rules: Equatable {") == nil)
            #expect(Self.declaredView(in: "// struct Commented: View {") == nil)
            for marker in Self.scrolling { #expect(Self.scrolls(["var body: some View { \(marker) Text(\"x\") } }"]), "\(marker)") }
            for still in ["// the ScrollView used to live here", "VStack { Text(\"x\") }", "Grid { GridRow { Text(\"x\") } }",
                          "ForEach(items) { Text($0.name) }", "TabView { Text(\"x\") }"] {
                #expect(!Self.scrolls([still]), "\(still)")
            }
            let leaf = "struct P: View {\n    @ObservedObject var x = PodcastSubscriptions.shared\n    var body: some View { Text(\"x\") }\n}\nstruct Q: View {\n    var body: some View { List { P() } }\n}"
            #expect(Self.misplaced(in: .planted(leaf)).isEmpty, "a leaf beside a list counts as the list")
        }
    }
}
