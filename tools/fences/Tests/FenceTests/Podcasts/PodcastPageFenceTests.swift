// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What every page of podcasts owes its reader: it follows the changes
    /// it shows, says what a tap did not do, and marks many episodes in one go.
    @Suite struct PodcastPageFenceTests {
        private static let view = Pattern(#"\bstruct (\w+)(?:<[^>{]*>)?\s*:\s*[^{]*\bView\b"#)

        /// Every view of a file with its whole declaration.
        static func views(in file: TreeFile) -> [(name: String, body: String)] {
            view.matches(in: file.code).compactMap { match in
                guard match.count > 1, let body = file.declaration("struct \(match[1])") else { return nil }
                return (match[1], body)
            }
        }

        /// The views that hold `need` and miss `owed`.
        private static func missing(_ file: TreeFile, need: [String], owed: String, says: String) -> [String] {
            views(in: file).filter { view in need.contains { view.body.contains($0) } && !view.body.contains(owed) }
                .map { "\($0.name) \(says)" }
        }

        private static func pages() throws -> [TreeFile] { try Tree.shared.files(in: ["Sources/Views"]) }

        @Test("a page that leaves out the titles hidden from Continue hears when one is hidden")
        func theHiddenTitleLeavesItsPage() throws {
            let need = ["ContinueHiddenStore.markers()", "SharedRows.notHidden("]
            let pages = try Self.pages()
            #expect(pages.contains { page in need.contains { page.code.contains($0) } }, "no page leaves them out: the fence has no subject")
            Fence.eachFile(pages, offenders: [
                .planted("struct Page: View {\n    var body: some View { list }\n    func load() { items = shown(ContinueHiddenStore.markers()) }\n}"),
                .planted("struct Page: View {\n    var body: some View { list }\n    func load() { items = SharedRows.notHidden(items) }\n}"),
            ]) { file in
                Self.missing(file, need: need, owed: "publisher(for: .continueHiddenChanged)", says: "never hears that a title was hidden")
            }
        }

        /// Start keys its rows on a gate of its own (`HomeRecomputeToken`),
        /// which counts the shows, the listening revision and the hidden titles.
        private static let ownGate = "Sources/Views/HomeView.swift"

        @Test("a page that lists episodes of the shows follows new episodes, subscriptions and downloads")
        func everyPageFollowsTheShows() throws {
            let need = ["PodcastAutoContinue.allShows()", "PodcastSections.newestPerShow(", "PodcastSections.snapshot("]
            try Fence.eachFile(Self.pages().filter { $0.path != Self.ownGate }, offenders: need.map {
                .planted("struct Page: View {\n    var body: some View { list.task(id: revision) { items = \($0.hasSuffix("(") ? $0 + ")" : $0) } }\n}")
            }) { file in
                Self.missing(file, need: need, owed: ".taskOnPodcastChange", says: "computes once and stays")
            }
        }

        @Test("a page of podcasts takes its sections through the way that drops a late answer; Start still asks for itself")
        func noLateAnswer() throws {
            try Fence.stock(Self.pages(), ["PodcastSections.swift": 1, "HomeView.swift": 1], offenders: [
                .planted("let sections = await PodcastSections.computeDetached(shows: shows, snapshot: snapshot)"),
            ]) { file in
                file.count(of: "computeDetached(") - file.count(of: "func computeDetached(")
            }
        }

        @Test("a page draws the shows on offer; what is owned only keeps shows out of the suggestions")
        func noPageDrawsWhatIsOnlyOwned() throws {
            try Fence.stock(Self.pages(), ["HomeView.swift": 1], offenders: [
                .planted("ForEach(PodcastShowSources.ownedShows()) { show in Tile(show) }"),
            ]) { $0.count(of: "ownedShows()") }
        }

        private static let loop = Pattern(#"\bfor \w+ in [^{}]*\{ podcastSetPlayed\("#)

        @Test("many episodes are marked in one go, in one place")
        func manyMarksInOneGo() throws {
            try Fence.stock(Tree.shared.sources(), ["PodcastPlayState.swift": 1], offenders: [
                .planted("for ep in show.episodes {\n    podcastSetPlayed(item(ep), true)\n}"),
            ]) { Self.loop.count(in: $0.squeezed) }
        }

        /// The rules decide nothing unless their page asks them.
        /// STOCK WITHOUT SINGLE REASONS: the form names the page that has to ask.
        static let calls: [String: [String: Int]] = [
            "if marksServer { podcastMarkOnServer([item], played, router: router, server: server) }": ["Sources/Views/Podcasts/PodcastPlayState.swift": 1],
            "podcastMarkOnServer(items, played)": ["Sources/Views/Podcasts/PodcastPlayState.swift": 1],
            "switch ListenHistoryScreen.face(unread: unread, loaded: loaded, isEmpty: entries.isEmpty) {": ["Sources/Views/Podcasts/PodcastHistoryView.swift": 1],
            "newLinkFailure = Self.newLinkFailure(tap)": ["Sources/Views/PodcastsView.swift": 1],
            "await PodcastAutoDownload.apart { await PodcastAutoDownload.run(shows: shows) }": ["Sources/Views/PodcastsView.swift": 1],
            "asked: askedServer, now: serverQuestion) {": ["Sources/Views/PodcastsView.swift": 1],
            ".task(id: serverQuestion) {": ["Sources/Views/PodcastsView.swift": 1],
            ".asksForAllShows($podcastGenerals)": ["Sources/Views/SettingsView.swift": 1],
            "PodcastAutoDownload.Place.app.inPlayer = {": ["Sources/AppSession.swift": 1],
            // The writers of a choice that travels which the fence of the switches does not see.
            "isOn: $allowed.travelling(as: source.storageKey)": ["Sources/Views/SourcesSettingsView.swift": 1],
            "podcastIndexConfigured: AppStorageKeys.podcastIndexConfigured, note: { AppStorageKeys.noteChoice($0, key: $1) })": ["Sources/Views/SourcesSettingsView.swift": 1],
            "AppRows.setVisible(row, newValue, note: { AppStorageKeys.noteChoice($0, key: $1) })": ["Sources/Views/RowsSettingsView.swift": 1, "Sources/Views/SettingsView.swift": 1],
            "AppStorageKeys.noteChoice(languages, key: AppStorageKeys.suggestionLanguages)": ["Sources/Views/SuggestionLanguagesView.swift": 1],
            "if AppStorageKeys.setABSPodcastsEnabled(": ["Sources/Views/SourceMapCard.swift": 1, "Sources/Views/PodcastSourceView.swift": 1],
            "Self.saysNoMatch(": ["Sources/Views/PodcastsView.swift": 1],
            "adding = true": ["Sources/Views/PodcastSourceView.swift": 1],
            "Self.takesAdd(": ["Sources/Views/PodcastSourceView.swift": 2],
            "PodcastSubscriptions.holdsLogin(atOriginOf: show.feedURL)": ["Sources/Views/PodcastSourceView.swift": 1],
            ".withoutShow(cancelled: Task.isCancelled)": ["Sources/Views/Podcasts/PodcastShowView.swift": 1],
            "Self.opens(entry.guid": ["Sources/Views/Podcasts/PodcastHistoryView.swift": 1],
            "EpisodeDownloadFailure(itemId: item.id)": ["Sources/Views/Podcasts/PodcastEpisodeDetailView.swift": 1],
            "offer.marksAndLoads": ["Sources/Views/Podcasts/PodcastComponents.swift": 1],
        ]

        @Test("each page of podcasts asks its rule where it acts, as often as it acts", arguments: calls.keys.sorted())
        func theRulesAreAsked(_ form: String) throws { try Fence.places(of: form, are: Self.calls[form] ?? [:]) }

        /// The switches on a choice that travels which note nothing, so the
        /// change loses to an older one of another device.
        private static let mute: [String: Int] = [:]

        /// The limit: the fence sees a switch bound to a stored value of the
        /// same file, not a picker, not
        /// a state whose change is stored in `onChange` (`RuleCallersFenceTests`)
        /// and not a binding built by hand.
        @Test("a switch on a choice that travels notes the change; the stock names the files with mute ones")
        func aTravellingSwitchNotes() throws {
            let keys = try Tree.shared.file("Sources/Models/AppStorageKeys.swift")
            let family = try Tree.shared.file("Sources/Models/UserChoiceSync.swift")
            let travels = Set(Pattern(#""(\w+)": \.travels"#).matches(in: family.code).map { $0[1] })
            let names = Set(Pattern(#"static let (\w+)(?:: String)? = "(\w+)""#).matches(in: keys.code)
                .filter { travels.contains($0[2]) }.map { $0[1] })
            #expect(names.contains("podcastSubscribeToServer"), "the choices that travel were not read")
            let stored = Pattern(#"@AppStorage\(AppStorageKeys\.(\w+)[^)\n]*\)[^\n]*?\bvar (\w+)"#)
            try Fence.stock(Self.pages(), Self.mute, offenders: [
                .planted("@AppStorage(AppStorageKeys.podcastSubscribeToServer) private var on = true\nvar row: some View { AppSwitch(isOn: $on) { Text(name) } }"),
            ]) { file in
                stored.matches(in: file.code).filter { names.contains($0[1]) }.reduce(0) { sum, found in
                    sum + Pattern(#"isOn: \$"# + found[2] + #"\b(?!\.travelling\()"#).count(in: file.code)
                }
            }
        }

        /// Where a bracket opened at `start` closes, one past it.
        private static func end(of start: String.Index, in text: String) -> String.Index {
            var depth = 0
            var index = start
            while index < text.endIndex {
                if "{(".contains(text[index]) { depth += 1 }
                if "})".contains(text[index]) { depth -= 1 }
                index = text.index(after: index)
                if depth == 0 { return index }
            }
            return index
        }

        private static let trailing = Pattern(#"^ ?(?:\w+: )?\{"#)
        private static let modifier = Pattern(#"^ ?\.(\w+) ?[({]"#)
        private static let onceEach: Set<String> = [
            "sheet", "alert", "confirmationDialog", "sentenceAlert", "fullScreenCover", "popover", "fileImporter",
            "task", "onAppear", "onDisappear", "onChange", "onReceive",
        ]

        /// The modifiers that open or run something on a `Section`, on a
        /// `Group` that holds one, or on a `Picker` that lays its choices out
        /// as rows: SwiftUI attaches them once per row.
        static func hungOnRows(_ file: TreeFile) -> [String] {
            let text = file.squeezed
            var found: [String] = []
            for start in text.ranges(of: /\b(?:Section|Group|Picker) ?[({]/) {
                var at = end(of: text.index(before: start.upperBound), in: text)
                func passBlocks() {
                    while let open = trailing.matches(in: String(text[at...].prefix(60))).first?[0] {
                        at = end(of: text.index(at, offsetBy: open.count - 1), in: text)
                    }
                }
                passBlocks()
                if text[start].hasPrefix("Group"), !text[start.lowerBound..<at].contains(/\bSection ?[({]/) { continue }
                let chain = at
                var hung: [String] = []
                while let next = modifier.matches(in: String(text[at...].prefix(60))).first {
                    at = end(of: text.index(at, offsetBy: next[0].count - 1), in: text)
                    passBlocks()
                    if onceEach.contains(next[1]) { hung.append(".\(next[1]) hangs on a section or a picker, once per row") }
                }
                let asRows = text[chain..<at].contains(".choicesAsRowsWhenLarge()") || text[chain..<at].contains(".pickerStyle(.inline)")
                if !text[start].hasPrefix("Picker") || asRows { found += hung }
            }
            return found
        }

        @Test("on the podcast pages no sheet, question or start hangs on a section, a group of sections or a picker that lays its choices out as rows")
        func nothingHangsOnASection() throws {
            try Fence.eachFile(Self.pages().filter { $0.path.hasPrefix("Sources/Views/Podcast") }, offenders: [
                .planted("Section {\n    row\n} footer: {\n    Text(\"x\")\n}\n.disabled(busy)\n.sheet(item: $target) { Page($0) }"),
                .planted("Picker(name, selection: $raw) {\n    row\n}\n.choicesAsRowsWhenLarge()\n.alert(title, isPresented: $asks) { Button(\"OK\") {} }"),
                .planted("Group {\n    Section(\"a\") { row }\n    Section { row }\n}\n.onAppear(perform: reload)"),
            ], rule: Self.hungOnRows)
            #expect(Self.hungOnRows(.planted("Section { Button(\"x\") {}.sheet(item: $a) { Page($0) } }\nGroup { Text(\"x\") }.onAppear { load() }\nPicker(\"x\", selection: $a) { row }.onChange(of: a) { note() }")).isEmpty,
                    "a row's own sheet counts as the section's")
        }

        /// The pages of podcasts and what they draw.
        private static func ofPodcasts() throws -> [TreeFile] {
            try pages().filter { $0.path.hasPrefix("Sources/Views/Podcast") }
        }

        private static let fixedGlyph = Pattern(#"\.font\(\.system\(size: [0-9]"#)

        @Test("no glyph of a podcast page has a size of its own that ignores the text size")
        func everyGlyphFollowsTheTextSize() throws {
            try Fence.eachFile(Self.ofPodcasts(), offenders: [
                TreeFile(path: "Sources/Views/Podcasts/Planted.swift", text: "Image(systemName: name)\n    .font(.system(size: 30))"),
            ]) { file in Self.fixedGlyph.isFound(in: file.squeezed) ? ["a glyph with a fixed size"] : [] }
        }

        @Test("what plays or opens on a podcast page is a button; only the description unfolds by a bare tap")
        func aTapThatActsIsAButton() throws {
            try Fence.stock(Self.ofPodcasts(), ["PodcastShowView.swift": 1], offenders: [
                TreeFile(path: "Sources/Views/Podcasts/Planted.swift", text: "Row().onTapGesture { play() }"),
            ]) { $0.count(of: ".onTapGesture") }
        }

        private static let inTurn = Pattern(#"\bfor \w+ in [^{}]*\{ await CoverColorLoader\.prewarm\("#)

        /// The books tab still asks in turn, in a task of its own that
        /// nothing waits for.
        @Test("a page asks for the colours of its covers side by side, not each after the one before")
        func noCoverWaitsForTheOneBefore() throws {
            try Fence.stock(Self.pages(), ["LibraryView.swift": 1], offenders: [
                .planted("for item in items {\n    await CoverColorLoader.prewarm(url: router.coverURL(item.id))\n}"),
            ]) { Self.inTurn.count(in: $0.squeezed) }
        }

        private static let dropped = Pattern(#"_ = await (?:\w+\.)*\w*[sS]ubscribe\w*\("#)

        @Test("no view throws away what a subscribe answered")
        func noAnswerOfASubscribeIsDropped() throws {
            try Fence.eachFile(Self.pages(), offenders: [
                .planted("Task { _ = await performSubscribe(feedURL: url) }"),
                .planted("_ = await subs.subscribeUnlessOnServer(urlString: url)"),
            ]) { file in Self.dropped.isFound(in: file.squeezed) ? ["the answer of a subscribe is dropped"] : [] }
        }

        @Test("a view that subscribes hands the answer on and tells gpodder")
        func everySubscribeIsSettled() throws {
            let call = "SubscribeTap.subscribe("
            let owed = ["settle(tap, feedURL: feedURL)", "tellGpodder(onServer: onServer)"]
            let pages = try Self.pages()
            #expect(pages.contains { $0.code.contains(call) }, "no view subscribes: the fence has no subject")
            Fence.eachFile(pages, offenders: [
                .planted("let (tap, onServer) = await SubscribeTap.subscribe(feedURL)\nsettle(tap, feedURL: feedURL)"),
                .planted("let (tap, onServer) = await SubscribeTap.subscribe(feedURL)\nawait tellGpodder(onServer: onServer)"),
            ]) { file in
                file.code.contains(call) ? owed.filter { !file.squeezed.contains($0) }.map { "misses \($0)" } : []
            }
        }
    }
}
