// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What the buttons and pages of titles must ask before they show or do
    /// something. The rules themselves are run by the tests of the app.
    @Suite struct TitleSurfaceFenceTests {
        private static func planted(_ text: String) -> TreeFile { TreeFile(path: "Sources/Views/Planted.swift", text: text) }

        private static func views() throws -> [TreeFile] { try Tree.shared.files(in: ["Sources/Views"]) }

        // MARK: The mark and the restart

        private static let unmarkLabels = ["\"Mark as Unplayed\"", "\"Mark as Unfinished\"", "\"Mark Unfinished\""]
        /// The forms a toggle takes that reads what the row shows.
        private static let readsTheDisplay = ["podcastSetPlayed(item, !", "= !isFinished", "!(entry.progress?.isFinished"]

        /// Per place with the words of the mark: whether they follow the
        /// gesture (`.marksPlayed`). A `switch` over it is one place,
        /// however many of its cases carry a word.
        static func labelSites(in file: TreeFile) -> (asked: Int, unasked: Int) {
            var asked = 0, unasked = 0
            var inAskingSwitch = false, switchCounted = false
            for line in file.codeLines {
                let code = line.trimmingCharacters(in: .whitespaces)
                if code.contains("switch"), code.contains(".marksPlayed") {
                    inAskingSwitch = true
                    switchCounted = false
                    continue
                }
                let named = unmarkLabels.contains { code.contains($0) }
                if inAskingSwitch {
                    if code.hasPrefix("case ") || code.hasPrefix("default") {
                        if named, !switchCounted {
                            asked += 1
                            switchCounted = true
                        }
                        continue
                    }
                    inAskingSwitch = false
                }
                guard named else { continue }
                if code.contains(".marksPlayed") { asked += 1 } else { unasked += 1 }
            }
            return (asked, unasked)
        }

        /// The episode row's swipe, the episode's menu and page, the book's
        /// page and grid menu, the player.
        private static let markPlaces = 6

        @Test("each button that marks a title asks for the gesture at the true end, never what the row shows")
        func everyToggleAsksTheRule() throws {
            let shown = "Label(isPlayed ? String(localized: \"Mark as Unplayed\") : String(localized: \"Mark as Played\"))"
            let asked = "Label(gesture.marksPlayed ? String(localized: \"Mark as Played\") : String(localized: \"Mark as Unplayed\"))"
            let shownSwitch = "switch (!isFinished, compact) {\ncase (false, false): String(localized: \"Mark as Unfinished\")\n}"
            Fence.wholeSet(try Self.views(), offenders: [
                Self.planted(shown), Self.planted(shownSwitch), Self.planted("podcastSetPlayed(item, !isPlayed)"),
                // A seventh place, and one that names the gesture without asking the rule.
                Self.planted(asked + "\nlet gesture = podcastMarkGesture(item)"), Self.planted(asked),
            ]) { files in
                var found: [String] = [], places = 0
                for file in files {
                    let sites = Self.labelSites(in: file)
                    places += sites.asked
                    if sites.unasked > 0 { found.append("\(file.path): the words follow what the row shows") }
                    if Self.readsTheDisplay.contains(where: { file.code.contains($0) }) { found.append("\(file.path): the mark turns what the row shows") }
                    if sites.asked > 0, !file.code.contains("podcastMarkGesture("), !file.code.contains("markGesture") {
                        found.append("\(file.path): the rule is not asked")
                    }
                }
                return found + (StockDrift.total(places, stock: Self.markPlaces).map { [$0] } ?? [])
            }
            let compact = "switch (gesture.marksPlayed, compact) {\ncase (true, false): String(localized: \"Mark as Finished\")\n"
                + "case (false, false): String(localized: \"Mark as Unfinished\")\ncase (false, true): String(localized: \"Mark Unfinished\")\n}"
            let one = Self.labelSites(in: Self.planted(compact))
            #expect(one.asked == 1 && one.unasked == 0, "one button with two words counts twice")
            let none = Self.labelSites(in: Self.planted("// " + shown))
            #expect(none.asked == 0 && none.unasked == 0, "a comment counts")
        }

        /// The play buttons of an episode's row and page.
        private static let restartPlaces = 2

        /// The branch of a tap named restart asks where the tap is decided.
        /// The mark goes with the first heard second (`PlayerViewModel+StartOver`),
        /// not with the tap.
        @Test("each play button that begins anew asks whether the title stands at its true end, and takes no mark back itself")
        func everyRestartInAViewAsksTheTrueEnd() throws {
            func sites(_ file: TreeFile) -> (asked: Int, unasked: Int) {
                let lines = file.lines
                let decided = file.code.contains("restarts: podcastRestartsOnPlay(")
                var asked = 0, unasked = 0
                for (index, line) in lines.enumerated() {
                    guard !line.trimmingCharacters(in: .whitespaces).hasPrefix("//"), line.contains("restart: true") else { continue }
                    let before = lines[max(0, index - 5)..<index].filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                    if before.contains(where: { $0.contains("podcastSetPlayed(") }) { unasked += 1 } else if before.contains(where: { $0.contains("podcastRestartsOnPlay(") || (decided && $0.contains("case .restart:")) }) { asked += 1 } else { unasked += 1 }
                }
                return (asked, unasked)
            }
            let opens = "    podcastSetPlayed(item, false)\n    await c.open(item: item, restart: true)\n}"
            Fence.wholeSet(try Self.views(), offenders: [
                Self.planted("} else if podcastPlayState(for: item) == .played {\n" + opens),
                Self.planted("} else if podcastRestartsOnPlay(item) {\n" + opens),
                Self.planted("switch Tap.of(restarts: podcastPlayState(for: item) == .played) {\ncase .restart:\n" + opens),
            ]) { files in
                var found: [String] = [], places = 0
                for file in files {
                    let here = sites(file)
                    places += here.asked
                    if here.unasked > 0 { found.append("\(file.path): begins anew without the question, or takes the mark back with the tap") }
                }
                return found + (StockDrift.total(places, stock: Self.restartPlaces).map { [$0] } ?? [])
            }
        }

        // MARK: Network and downloads

        /// The files that hold both facts near each other for another question.
        private static let otherQuestions = [
            "Sources/ViewModels/PlayerViewModel.swift": "the repair of a download with missing tracks, not whether it plays",
            "Sources/Views/Podcasts/PodcastComponents.swift": "the badge of a downloaded episode, a fact by itself",
        ]

        @Test("whether a title plays now is asked of MediaAvailability, never joined by hand from the network and the download")
        func nobodyJoinsTheTwoFactsByHand() throws {
            func joins(_ file: TreeFile) -> Bool {
                let flat = file.squeezed
                return flat.ranges(of: "isDownloaded(itemId:").contains { range in
                    // An argument of the rule itself is the question asked.
                    let ahead = flat.index(range.lowerBound, offsetBy: -60, limitedBy: flat.startIndex) ?? flat.startIndex
                    if flat[ahead..<range.lowerBound].contains("isDownloaded:") { return false }
                    let from = flat.index(range.lowerBound, offsetBy: -90, limitedBy: flat.startIndex) ?? flat.startIndex
                    let to = flat.index(range.upperBound, offsetBy: 90, limitedBy: flat.endIndex) ?? flat.endIndex
                    return ["isConnected", "isOnline", "isOffline", "offline", "online"].contains { flat[from..<to].contains($0) }
                }
            }
            Fence.wholeSet(try Tree.shared.sources(), offenders: [
                Self.planted("if network.isConnected || m.isDownloaded(itemId: id) { play() }"),
                Self.planted("let a = MediaAvailability.canPlayNow(isConnected: c, isDownloaded: x)\n"
                             + String(repeating: "let filler = 1\n", count: 12) + "if !offline, m.isDownloaded(itemId: id) { play() }"),
            ]) { files in
                Set(files.filter(joins).map(\.path)).symmetricDifference(Self.otherQuestions.keys).sorted()
                    .map { "\($0) joins the network and the download itself, or no longer does" }
            }
        }

        /// The files that start a download without offering one.
        private static let startsWithoutOffering = [
            "Sources/ViewModels/PlayerViewModel.swift": "the repair asks whether the source is downloadable beside it",
        ]

        @Test("a file that starts a download asks whether the source can give one")
        func noOfferWithoutTheQuestion() throws {
            let files = try Tree.shared.sources().filter { Self.startsWithoutOffering[$0.path] == nil }
            Fence.eachFile(files, offenders: [Self.planted("await m.download(item: item, provider: p)")]) { file in
                file.code.contains(".download(item:") && !file.code.contains("MediaDownloadOffer.isPossible")
                    ? ["offers a download without the question"] : []
            }
        }

        // MARK: One title per model

        @Test("the title of a model is set when it loads, nowhere else")
        func theTitleIsSetOnce() throws {
            let models = try Tree.shared.files(["Sources/ViewModels/PlayerViewModel.swift", "Sources/ViewModels/PlayerViewModel+Sync.swift"])
            Fence.wholeSet(models, offenders: [models[1].appending("\nself.item = other\n")]) { files in
                let sets = files.map { $0.code.components(separatedBy: "self.item = ").count - 1 }.reduce(0, +)
                return StockDrift.total(sets, stock: 1).map { ["the title is set: \($0)"] } ?? []
            }
        }

        // MARK: The listening history

        @Test("the history page reads once per listening event, in one list without steps or a spinner")
        func theHistoryPageReadsOnce() throws {
            let page = try Tree.shared.file("Sources/Views/ListenHistoryScreen.swift")
            let asks = "guard readAt != revision.value else { return }"
            Fence.eachFile([page], offenders: [page.replacing(asks, with: ""), page.appending("\nProgressView()"),
                                               page.appending("\nentries.prefix(50)"),
                                               page.replacing("guard !Task.isCancelled else { return }", with: "")]) { file in
                var found = ["ProgressView", "prefix("].filter { file.code.contains($0) }.map { "\($0) stands in the page" }
                if !file.squeezed.contains(".task(id: revision.value) { \(asks) let asked = revision.value") { found.append("it reads at every appearance") }
                if !file.squeezed.contains("let read = await history.historyOffMain(family) guard !Task.isCancelled else { return } readAt = asked entries = read") {
                    found.append("an answer that comes after its task ended is shown, or counts as read")
                }
                return found
            }
        }

        @Test("the history reads its rows and sorts them in two tasks off the main thread")
        func theHistoryReadsAndSortsOffTheMain() throws {
            let store = try Tree.shared.file("Sources/Storage/ListenHistory.swift")
            let sort = "Task.detached(priority: .userInitiated) { Self.historyList(snapshot, family: family) }.value"
            Fence.eachFile([store], offenders: [
                store.replacing("await " + sort, with: "Self.historyList(snapshot, family: family)"),
                store.replacing("try RowKeeper<Entry>.readNow(database: database, table: .listenHistory)", with: "keeper.startNow()"),
            ]) { file in
                let read = file.declaration("func historyOffMain(") ?? ""
                return ["RowKeeper<Entry>.readNow(", "Self.historyList(snapshot"].filter { step in
                    // Each step stands in a detached task of its own.
                    !read.components(separatedBy: "Task.detached").dropFirst().contains { $0.contains(step) }
                }.map { "\($0) does not run in a detached task" }
                    + (read.components(separatedBy: "Task.detached").count == 3 ? [] : ["not two detached tasks"])
            }
        }

        @Test("the books tab ends with its history with and without a server, and no tab carries a history tile")
        func everyTabEndsWithItsHistory() throws {
            let books = "Sources/Views/LibraryView.swift", music = "Sources/Views/Music/MusicView.swift"
            let files = try Tree.shared.files([books, music])
            try Fence.wholeSet(files, offenders: [
                TreeFile(path: books, text: try files.at(books).squeezed.replacingOccurrences(of: "bookTabDeck historySection }", with: "bookTabDeck }")),
                TreeFile(path: books, text: try files.at(books).squeezed.replacingOccurrences(of: "historySection } else {", with: "} else {")),
                try files.at(music).appending("\nTile(route: .history)"),
            ]) { files in
                let tab = try files.at(books).squeezed
                var found = ["bookTabDeck historySection }", "historySection } else {"].filter { !tab.contains($0) }
                    .map { "the books tab ends without its history: \($0)" }
                if try files.at(music).squeezed.contains("route: .history)") { found.append("the music tab carries a history tile") }
                return found
            }
        }

        @Test("the German name of the listening history is Hörverlauf")
        func theGermanNameIsHoerverlauf() throws {
            let catalog = try Tree.shared.file("Sources/Localizable.xcstrings")
            try Fence.eachFile([catalog], offenders: [
                catalog.replacing("\"Hörverlauf\"", with: "\"Verlauf\""),
                catalog.replacing("\"Noch kein Hörverlauf\"", with: "\"Noch kein Gehört-Verlauf\""),
            ]) { file in
                let german = try StringCatalog.values(of: file).filter { $0.language == "de" }
                let wanted = ["Listening History": "Hörverlauf", "No listening history yet": "Noch kein Hörverlauf"]
                return wanted.filter { key, text in !german.contains { $0.key == key && $0.part.isEmpty && $0.text == text } }
                    .map { "\($0.key) is not \($0.value)" }.sorted()
                    + german.filter { $0.text.contains("Gehört-Verlauf") }.map { "\($0.key) carries the old name" }
            }
        }

        // MARK: The journeys

        @Test("a journey reaches the map of the sources through the settings, since Start shows it only while nothing is set up")
        func theMapIsReachedThroughTheSettings() throws {
            let offender = "func testMap() { app.buttons[\"source-map-music\"].tap() }"
            Fence.eachFile(try Tree.shared.files(in: ["MaerUITests"]),
                           offenders: [TreeFile(path: "MaerUITests/Planted.swift", text: offender)]) { file in
                file.code.components(separatedBy: "func test").dropFirst().compactMap { body in
                    guard let map = body.range(of: "\"source-map-") else { return nil }
                    let before = body[..<map.lowerBound]
                    if before.contains("\"open-settings\"") || before.contains("openSettings(app)") || body.contains("-uitest-setup") { return nil }
                    return "test\(body.prefix { $0 != "(" }) looks for the map on Start"
                }
            }
        }
    }
}
