// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Forms the sources of the app keep everywhere: one place per fact, and
    /// no form that failed before.
    @Suite struct ToolSourceFormFenceTests {
        private static func planted(_ text: String, name: String = "X.swift", in folder: String = "Sources") -> TreeFile {
            TreeFile(path: "\(folder)/\(name)", text: text)
        }

        /// The lines outside comments that hold a needle.
        private static func lines(_ file: TreeFile, with needle: String) -> [String] {
            CodeReader.codeLines(file).filter { $0.line.contains(needle) }.map { "line \($0.number): \($0.line.prefix(80))" }
        }

        /// The licence asks for the notice in the source files, not only in
        /// the root.
        @Test("every shipped file carries copyright, licence and the notice of the additional terms")
        func everySourceFileCarriesTheLicenceHeader() throws {
            let needed = ["Copyright (C)", "SPDX-License-Identifier: GPL-3.0-or-later", "see LICENSE-ADDITIONAL-TERMS"]
            let head = "// " + needed.joined(separator: "\n// ")
            try Fence.eachFile(Tree.shared.shipped(), offenders: needed.map { Self.planted(head.replacingOccurrences(of: $0, with: "")) }) { file in
                let top = file.text.prefix(400)
                return needed.filter { !top.contains($0) }.map { "without: \($0)" }
            }
        }

        /// A web token begins with the same letters in every signature.
        @Test("no access token is written into a shipped file")
        func noHardCodedTokens() throws {
            let token = "let t = \"" + "eyJ" + "hbGciOiJIUzI1NiJ9.eyJzdWIi\""
            try Fence.eachFile(Tree.shared.shipped(), offenders: [Self.planted(token)]) { file in
                file.text.contains("\"eyJ") ? CodeReader.matches(#""eyJ[A-Za-z0-9_-]{8,}\."#, in: file.text) : []
            }
        }

        /// An identifier on a container folds what it holds into one
        /// element: three controls reported one name. It belongs on the
        /// element it means.
        static func namedContainers(_ file: TreeFile) -> [String] {
            let lines = CodeReader.codeLines(file).filter { !$0.line.isEmpty }
            return lines.indices.dropFirst().compactMap { index in
                guard lines[index].line.contains(".accessibilityIdentifier("), !lines[index - 1].line.hasPrefix("."),
                      let component = CodeReader.groups(#"\b([A-Z][A-Za-z0-9]*(?:Card|Cell|Tile|Grid|Stage))\s*\("#, in: lines[index - 1].line).first
                else { return nil }
                return "line \(lines[index].number): \(component[1])"
            }
        }

        @Test("no accessibility identifier sits on a card, a cell, a tile, a grid or a stage")
        func identifiersNameTheElementNotTheContainer() throws {
            let card = Self.planted("ForEach(sources) { source in\n    PlaylistCard(source: source)\n        .accessibilityIdentifier(\"a\")")
            try Fence.eachFile(Tree.shared.files(in: ["Sources/Views"]), offenders: [card], rule: Self.namedContainers)
            #expect(Self.namedContainers(Self.planted("Button { open() } label: { x }\n    .buttonStyle(.plain)\n    .accessibilityIdentifier(name)")).isEmpty)
        }

        @Test("the default 'on' of a switch is composed in AppStorageKeys alone")
        func noScatteredDefaults() throws {
            try Fence.eachFile(Tree.shared.sources(), offenders: [Self.planted("defaults.object(forKey: k) as? Bool ?? true")]) { file in
                file.name == "AppStorageKeys.swift" ? [] : Self.lines(file, with: "as? Bool ?? true")
            }
        }

        // MARK: Views

        /// A call in the body of a view runs as often as the body does. It
        /// belongs in a handler. From each call the reader goes up to the
        /// nearest line that is one or the other.
        static func bodyCalls(_ file: TreeFile) -> [String] {
            let calls = [".stop(", ".pause(", ".play(", "reconcile("]
            guard calls.contains(where: file.text.contains) else { return [] }
            let handlers = [
                ".task", ".onChange", ".onAppear", ".onDisappear", ".onReceive", ".refreshable", "Button", "Task {",
                "Task.detached", "func ", ".onTapGesture", ".onSubmit", ".confirmationDialog", ".alert(", ".sheet(",
                ".swipeActions", ".contextMenu", "Menu", ".toolbar", "init(",
            ]
            func isBody(_ line: String) -> Bool {
                line.hasPrefix("var body") || (line.contains("var ") && line.contains("some View") && line.hasSuffix("{") && !line.contains("="))
            }
            let lines = file.lines.map { $0.trimmingCharacters(in: .whitespaces) }
            return lines.indices.compactMap { index in
                guard !lines[index].hasPrefix("//"), calls.contains(where: lines[index].contains) else { return nil }
                for above in lines[..<index].reversed() {
                    if isBody(above) { return "line \(index + 1): \(lines[index])" }
                    if handlers.contains(where: above.contains) { return nil }
                }
                return nil
            }
        }

        @Test("no body of a view starts, stops or syncs the player")
        func viewBodiesDoNotDrivePlayerOrSync() throws {
            func view(_ body: String) -> TreeFile { Self.planted("struct V: View {\n    \(body)\n}", in: "Sources/Views") }
            try Fence.eachFile(Tree.shared.files(in: ["Sources/Views"]), offenders: [
                view("var body: some View {\n        Text(\"x\")\n        coordinator.viewModel?.stop()\n    }"),
                // A value bound in between is no handler.
                view("var body: some View {\n        let x = 1\n        coordinator.viewModel?.stop()\n    }"),
                view("@ViewBuilder private var content: some View {\n        PodcastCloudSync.shared.reconcile()\n    }"),
            ], rule: Self.bodyCalls)
            let handled = view("var body: some View {\n        Text(\"x\").onDisappear {\n            coordinator.viewModel?.stop()\n        }\n    }")
            #expect(Self.bodyCalls(handled).isEmpty)
        }

        /// The slider of the system can crash on the Mac; the bar of the app
        /// stands in its place.
        @Test("no source builds a slider of the system")
        func sliderLivesOnlyInThePlatformScrubber() throws {
            try Fence.eachFile(Tree.shared.sources(), offenders: [Self.planted("        Slider(value: $x, in: 0...1)")]) {
                Self.lines($0, with: "Slider(")
            }
        }

        /// The way into the settings stands at the root of a tab, in the
        /// header row or at the top of the side column, never on a page
        /// pushed over it.
        static let gearStock: [String: (count: Int, reason: String)] = [
            "LibraryView.swift": (2, "the header row and the side column of the root of a tab"),
            "SettingsView.swift": (1, "the sign of the area General in the list of the settings, no way into them"),
        ]

        @Test("the gear stands at the root of a tab alone, and in the side column only where the rule shows it")
        func settingsGearLivesOnlyAtTheTabRoot() throws {
            let root = "Sources/Views/LibraryView.swift", rule = "if sideCogShown {"
            let opens = "label: \"Settings\") { showSettings = true }"
            let library = try Tree.shared.file(root)
            try Fence.wholeSet(Tree.shared.sources(), offenders: [
                Self.planted("Image(systemName: \"gearshape\")"), library.replacing(rule, with: "if true {"),
                library.replacing("gearshape", with: "star"), library.replacing(opens, with: "label: \"Settings\") { }"),
                library.replacing(opens, with: "label: \"Other\") { showSettings = true }"),
            ]) { files in
                let counts = CodeReader.counts(files) { Self.lines($0, with: "gearshape").count }
                let column = try files.at(root).squeezed.contains(rule + " SideRoundButton(systemImage: \"gearshape\", " + opens)
                return StockDrift.findings(counts: counts, stock: Self.gearStock.mapValues(\.count))
                    + (column ? [] : ["the gear of the column stands without its rule, or opens no settings"])
            }
        }

        /// A layout reads the size its window gives it, never the kind of the
        /// device or the size of the screen: a folded phone, an open one and
        /// a split window all differ from what the device says.
        static let deviceQuestions = ["userInterfaceIdiom", "UIScreen.main", ".screen.bounds", "screen?.bounds"]

        @Test("no source asks which device or how large the screen is")
        func noLayoutAsksTheDevice() throws {
            try Fence.eachFile(Tree.shared.sources(), offenders: Self.deviceQuestions.map { Self.planted("let w = scene\($0)") }) { file in
                Self.deviceQuestions.flatMap { Self.lines(file, with: $0) }
            }
        }

        /// Work that reads a whole holding stands once in the views, so a
        /// drawing does it once and hands the answer to its rows.
        static let onceInTheViews: [(work: String, reason: String)] = [
            (".currentStreak()", "walks every day of the statistics"),
            ("MusicPopularity.bars(", "reads the play counts of the whole album"),
            ("= popularity", "computes the bars of the whole album"),
            ("= splitShows()", "asks the lock of every show"),
            ("Self.titlesByFeed(", "normalizes the address of every show"),
            ("let feed = GPodderVisibleSubscriptions.form(show.feedURL)", "the one place that table is built"),
        ]

        @Test("the costly readings of a page stand once in the views, not once per row")
        func costlyReadingsStandOnce() throws {
            let views = try Tree.shared.files(in: ["Sources/Views"])
            let filters = "    private var premiumShows: [PodcastShow] { shows.filter(\\.isPremium) }"
            try Fence.wholeSet(views, offenders: Self.onceInTheViews.map { Self.planted("let again \($0.work)", in: "Sources/Views") } + [
                Self.planted("let b = popularity.indices.contains(i) ? popularity[i] : 0", in: "Sources/Views"),
                Self.planted(filters, in: "Sources/Views"),
            ]) { files in
                let code = files.map(\.squeezed)
                return Self.onceInTheViews.compactMap { entry in
                    let found = code.reduce(0) { $0 + CodeReader.occurrences(of: entry.work, in: $1) }
                    return found == 1 ? nil : "\(entry.work) stands \(found) times: \(entry.reason)"
                } + files.flatMap { Self.lines($0, with: "popularity[") + Self.lines($0, with: "var premiumShows: [PodcastShow] {") + Self.lines($0, with: "var freeShows: [PodcastShow] {") }
            }
        }

        // MARK: Types and doors

        /// Types that are stored and still live in a file of a framework. A
        /// type of its own goes into a pure file, or the pure layer cannot
        /// reach it.
        static let codableInFrameworkFiles: Set<String> = ["LibraryDiskCache", "ListeningStatsData", "LyricsLine", "SongLyrics"]

        static func codableTypes(_ file: TreeFile) -> [String] {
            guard ["import Combine", "import SwiftUI", "import UIKit"].contains(where: file.text.contains) else { return [] }
            return file.lines.flatMap { line in
                CodeReader.groups(#"^(?:nonisolated )?struct (\w+).*[:,] Codable"#, in: line).map { $0[1] }
            }
        }

        @Test("a stored type stands in a pure file, and the exceptions still stand where they are named")
        func codableTypesLiveInPureFiles() throws {
            let offender = Self.planted("import SwiftUI\nnonisolated struct X: Codable, Sendable {")
            try Fence.wholeSet(Tree.shared.sources(), offenders: [offender]) { files in
                let found = Set(files.flatMap(Self.codableTypes))
                return found.symmetricDifference(Self.codableInFrameworkFiles).sorted()
            }
            #expect(Self.codableTypes(Self.planted("import SwiftUI\n    struct Inner: Codable {")).isEmpty, "a nested type belongs to its owner")
        }

        /// The list of the files another check translates without the
        /// frameworks of Apple, with the modules it has.
        struct PureSources: Decodable {
            let sources: [String]
            let allowed: Set<String>
            let holdings: [String: Set<String>]

            enum CodingKeys: String, CodingKey {
                case sources = "quellen", allowed = "erlaubte_importe", holdings = "bestand"
            }
        }

        /// The modules a file imports; an attribute or the kind of a single
        /// declaration in front does not hide the module.
        static func imports(_ file: TreeFile) -> [String] {
            CodeReader.codeLines(file).flatMap { line in
                CodeReader.groups(#"^(?:@\w+ +)*import +(?:(?:struct|class|enum|protocol|typealias|func|var|let) +)?(\w+)"#, in: line.line).map { $0[1] }
            }
        }

        static let pureList = "tools/source-check/quellen.json"

        @Test("the files of the source check import only what Linux has")
        func pureSourcesImportOnlyWhatLinuxHas() throws {
            let list = try Tree.shared.file(Self.pureList)
            let decoded = try JSONDecoder().decode(PureSources.self, from: Data(list.text.utf8))
            let first = try #require(decoded.sources.first)
            try Fence.wholeSet(Tree.shared.sources() + [list], offenders: [
                "import SwiftUI", "@preconcurrency import Combine", "import struct UIKit.UIImage",
            ].map { TreeFile(path: first, text: $0) } + [
                list.replacing("\"\(first)\"", with: "\"\(first)\", \"\(first)\""), list.replacing(first, with: "Sources/Gone.swift"),
            ]) { files in
                let named = try JSONDecoder().decode(PureSources.self, from: Data(files.at(Self.pureList).text.utf8))
                let known = Dictionary(files.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
                return allOf(
                    (named.sources.count == Set(named.sources).count ? [] : ["a file stands twice in the list"]),
                    named.holdings.keys.filter { !named.sources.contains($0) }.map { "a holding for \($0), which is not in the list" },
                    named.sources.flatMap { path -> [String] in
                        guard let file = known[path] else { return ["\(path): in the list and not in the tree"] }
                        return Self.imports(file).filter { !named.allowed.contains($0) && named.holdings[path]?.contains($0) != true }.map { "\(path): \($0)" }
                    })
            }
        }

        /// One door raises the address of a picture to https; read past it,
        /// every feed with plain addresses showed a placeholder.
        @Test("the bytes of a picture come through the one door that raises http to https")
        func coverBytesPassTheOneDoor() throws {
            try Fence.eachFile(Tree.shared.sources(), offenders: [Self.planted("try await URLSession.coverImage\n    .data(from: url)")]) { file in
                file.name != "URLSession+Maer.swift" && CodeReader.bareCode(file).contains("coverImage.data(from:") ? ["reads past the door"] : []
            }
        }

        /// The identifier of archive.org is cut where the address of a song
        /// is known, or its mark ends up in every link.
        @Test("the identifier of archive.org is cut out of an id in one place")
        func archiveIdentifierIsCutInOnePlace() throws {
            let cut = "dropFirst(FreeCatalog.archivePrefix.count)"
            try Fence.eachFile(Tree.shared.sources(), offenders: [Self.planted("String(id.\(cut))")]) { file in
                file.name != "FreeCatalog.swift" && CodeReader.bareCode(file).contains(cut) ? ["cuts it itself"] : []
            }
        }

        /// The one row that spans its tiles over the width; a caller that
        /// spans them itself passed the wrong size class.
        @Test("only the shared slot spans the tiles of a row")
        func cardRowsAskTheSharedSlot() throws {
            let own = "\n    .containerRelativeFrame(.horizontal,\n        count: 3, spacing: 14)"
            try Fence.eachFile(Tree.shared.sources(), offenders: [Self.planted(own)]) { file in
                file.name != "TabContentLayout.swift" && CodeReader.bareCode(file).contains(".containerRelativeFrame(.horizontal,") ? ["spans its tiles itself"] : []
            }
        }

        /// The tiles that name a width of their own, per file.
        static let ownTileWidths: [String: (count: Int, reason: String)] = [
            "LibraryView.swift": (1, "the row of the newest books, larger than the other rows"),
        ]

        /// A tile of a fixed width shows the same few points on every
        /// device; the row's slot follows the screen.
        @Test("no tile of a row names a fixed width beside the shared slot")
        func rowTilesTakeTheSharedSlot() throws {
            func count(_ file: TreeFile) -> Int {
                CodeReader.matches(#"[A-Za-z](?:Cell|Tile|Card)\([^()]*\bwidth: [0-9]"#, in: file.code).count
            }
            try Fence.wholeSet(Tree.shared.sources(), offenders: [Self.planted("AlbumCell(item: item, width: 150, playerCoordinator: p)")]) { files in
                StockDrift.findings(counts: CodeReader.counts(files, count), stock: Self.ownTileWidths.mapValues(\.count))
            }
            #expect(count(Self.planted("AlbumCell(item: item, width: width, playerCoordinator: p).cardRowSlot(spacing: 14)")) == 0)
        }

        /// Calls that must stand nowhere, or in the one file that owns them.
        private static func owned(_ calls: [String], by owner: String? = nil, offenders: [String],
                                  passes: [String], sourceLocation: SourceLocation = #_sourceLocation) throws {
            func rule(_ file: TreeFile) -> [String] { file.name == owner ? [] : calls.filter(CodeReader.bareCode(file).contains) }
            try Fence.eachFile(Tree.shared.sources(), offenders: offenders.map { planted($0) }, sourceLocation: sourceLocation, rule: rule)
            for text in passes { #expect(rule(planted(text)).isEmpty, "\(text)", sourceLocation: sourceLocation) }
        }

        @Test("no page keeps a way of its own into the playlists")
        func playlistRoutesAreShared() throws {
            try Self.owned(["MaerPlaylistMenu(", "AddToPlaylistTarget(", ".addToPlaylistSheet(", "MaerPlaylistPresenter."],
                           offenders: ["MaerPlaylistMenu(itemId: item.id,\n    knownTitles: [:])", "t = AddToPlaylistTarget(itemId: id)",
                                       ".addToPlaylistSheet(target: $t)", "MaerPlaylistPresenter\n    .shared.show()"],
                           passes: ["AddToPlaylistButton(itemId: item.id, knownTitles: [item.id: item.title])"])
        }

        @Test("a playlist is created in the one dialog")
        func creatingHappensInOnePlace() throws {
            try Self.owned(["MaerPlaylists.shared.create(", "musicProvider.createPlaylist("], by: "AddToPlaylistSheet.swift",
                           offenders: ["MaerPlaylists.shared.create(name: name, itemIds: ids)",
                                       "_ = try? await AppSession.shared.musicProvider\n    .createPlaylist(name: name)"],
                           passes: ["PlaylistPresenter.shared.askToCreate(place: .device, host: host)"])
        }

        @Test("a request for a feed asks the one rule for its address")
        func feedRequestsAskTheSharedAddress() throws {
            try Self.owned(["URL(string:feedURL)", "URL(string:show.feedURL)", "URL(string:urlString)"], by: "PodcastFeedAddress.swift",
                           offenders: ["guard let url = URL(string: feedURL) else { return }", "if let url = URL(string: show.feedURL),\n    x {",
                                       "URL(string: urlString)"],
                           passes: ["guard let url = PodcastFeedAddress.requestURL(feedURL) else { return nil }"])
        }

        @Test("a settings key is named by its constant, never by a string")
        func storageKeysComeFromTheOnePlace() throws {
            try Self.owned(["@AppStorage(\""], offenders: ["@AppStorage(\"podcastAutoSaveOnPlay\") private var on = true"],
                           passes: ["@AppStorage(AppStorageKeys.podcastAutoSaveOnPlay) private var x = true"])
        }

        // MARK: Content types

        @Test("the old single content type of a server is asked by its storage and its catalog of keys alone")
        func legacyContentTypeIsNotAnAnswer() throws {
            let asked = ["subsonicIsAudiobooksValue", "subsonicContentType"]
            try Fence.eachFile(Tree.shared.sources(), offenders: [
                "let music = active && !AppStorageKeys.subsonicIsAudiobooksValue", "defaults.string(forKey: \"subsonicContentType\")",
            ].map { Self.planted($0) }) { file in
                ["AppStorageKeys.swift", "UserChoiceSync.swift"].contains(file.name) ? [] : asked.flatMap { Self.lines(file, with: $0) }
            }
        }

        /// The bare name belongs to the text field of one server ("book",
        /// "podcast"); a source answers with the set `mediaTypes`.
        @Test("the name mediaType stands for a text of the server, never for the type of the app")
        func mediaTypeNameIsNotAmbiguous() throws {
            func rule(_ file: TreeFile) -> [String] { ["mediaType: MediaType", "mediaType == .", "mediaType ?? ."].flatMap { Self.lines(file, with: $0) } }
            try Fence.eachFile(Tree.shared.sources(), offenders: [
                "    var mediaType: MediaType { .radio }", "where provider.mediaType == .audiobooks && provider.isAvailable {",
            ].map { Self.planted($0) }, rule: rule)
            for text in ["    var mediaType: String? = nil", #"libs.filter { ($0.mediaType ?? "book") == "book" }"#,
                         "func fetchLibraryItems(for type: MediaType) async throws -> [LibraryItem]"] {
                #expect(rule(Self.planted(text)).isEmpty, "\(text)")
            }
        }

        // MARK: Dates, tuples

        /// Without a fixed locale the same moment is written with another
        /// year under another calendar; where the text is stored or compared,
        /// that splits the data.
        static func localeLessFormats(_ file: TreeFile) -> [String] {
            let text = file.text
            var found: [String] = []
            var search = text.startIndex
            while let hit = text.range(of: "DateFormatter()", range: search..<text.endIndex) {
                search = hit.upperBound
                if text[..<hit.lowerBound].hasSuffix("ISO8601") { continue }
                let block = text[hit.upperBound...].prefix(400)
                if block.contains("dateFormat"), !block.contains("en_US_POSIX") { found.append("line \(CodeReader.lineNumber(of: hit.lowerBound, in: text))") }
            }
            return found
        }

        @Test("a fixed format of a date carries a fixed locale")
        func fixedFormatsCarryAFixedLocale() throws {
            try Fence.eachFile(Tree.shared.sources(), offenders: [
                "let f = DateFormatter()\nf.dateFormat = \"yyyy-MM-dd\"",
                "let f = DateFormatter()\nf.dateFormat = \"yyyy-MM-dd\"\nf.timeZone = TimeZone(identifier: \"UTC\")",
            ].map { Self.planted($0) }, rule: Self.localeLessFormats)
            let fixed = "let f = DateFormatter()\nf.locale = Locale(identifier: \"en_US_POSIX\")\nf.dateFormat = \"yyyy\""
            #expect(Self.localeLessFormats(Self.planted(fixed)).isEmpty)
            #expect(Self.localeLessFormats(Self.planted("let f = ISO8601DateFormatter()\nlet dateFormat = 1")).isEmpty)
        }

        /// The optimizer of Swift 6.4 breaks a returned tuple that holds the
        /// result of `try await`: the task group is torn down while its
        /// children run, and the app ends. Measured with `-O` on iOS 18.6
        /// and 27, inside `do` and `catch`: bare and wrapped in a case both
        /// end the app, a debug build never does. Taken into a value first
        /// it stays whole, so the rule allows no other form. A closure
        /// inside the tuple has a body of its own and does not count.
        /// Without a tuple nothing ends: a case, a struct or an optional
        /// that takes the result, twenty runs each on both systems, the
        /// shapes of the search among them. Those are free.
        static func tryAwaitReturns(in code: String) -> [Int] {
            guard code.contains("await") else { return [] }
            let chars = Array(code)
            var lines: [Int] = []
            for open in chars.indices where chars[open] == "(" && returnsATuple(chars, at: open) {
                var depth = 1
                var closures = 0
                var commas = 0
                var own = ""
                for char in chars[(open + 1)...] {
                    if "([{".contains(char) { depth += 1 }
                    if ")]}".contains(char) { depth -= 1 }
                    if depth == 0 { break }
                    if char == "{" { closures += 1 }
                    if closures == 0 { own.append(char) }
                    if char == "}" { closures -= 1 }
                    if depth == 1, char == "," { commas += 1 }
                }
                let words = own.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                let awaits = ["try await", "try? await", "try! await"].contains { words.contains($0) }
                if commas > 0, awaits { lines.append(chars[..<open].count { $0 == "\n" } + 1) }
            }
            return lines
        }

        /// Whether the bracket starts a returned value: after `return`, after
        /// the opening brace of a closure, or after its `in`.
        private static func returnsATuple(_ chars: [Character], at open: Int) -> Bool {
            var index = open - 1
            while index >= 0, chars[index].isWhitespace { index -= 1 }
            guard index >= 0 else { return false }
            if chars[index] == "{" { return true }
            let end = index
            while index >= 0, chars[index].isLetter { index -= 1 }
            return ["return", "in"].contains(String(chars[(index + 1)...max(index + 1, end)].prefix(end - index)))
        }

        @Test("no tuple of the sources returns the result of a try await")
        func noTupleReturnsATryAwait() throws {
            try Fence.eachFile(Tree.shared.sources(), offenders: [
                "do { return (key, try await ask(key), nil) } catch { }",
                "do { return (key, .success(try await ask(key))) } catch { return (key, .failure(error)) }",
            ].map { Self.planted($0) }) { file in
                // Comment lines are emptied, not dropped, so a finding names its line.
                let code = file.lines.map { $0.trimmingCharacters(in: .whitespaces).hasPrefix("//") ? "" : $0 }.joined(separator: "\n")
                return Self.tryAwaitReturns(in: code).map { "line \($0)" }
            }
        }

        @Test("the reader finds the breaking tuple and leaves the whole ones alone")
        func theReaderTellsTheForms() {
            #expect(Self.tryAwaitReturns(in: "return (\n    key,\n    try? await ask(key))") == [1])
            #expect(Self.tryAwaitReturns(in: "flights.value(for: id) { [self] in\n    (try await self.lookup(id), 0)\n}") == [2])
            #expect(Self.tryAwaitReturns(in: "group.addTask { (key, try? await ask(key)) }") == [1])
            #expect(Self.tryAwaitReturns(in: "return (index, .success(try await ask(key)))") == [1])
            #expect(Self.tryAwaitReturns(in: "return (index, .hit(try await ask(\n    key, limit: 3)))") == [1])
            #expect(Self.tryAwaitReturns(in: "both { source in\n    (source: 0, genres: try await source.genres())\n}") == [2])
            for whole in ["let answer = try await ask(key)\nreturn (index, .success(answer))", "return (index, { try await ask(key) })", "let tracks = try await ask(key)\nreturn (key, tracks, nil)",
                          "return (try await decode(data)).folders", "list.map { (name, value) in try await name }",
                          "let x = call(a, (b, try await c))"] {
                #expect(Self.tryAwaitReturns(in: whole).isEmpty, "\(whole)")
            }
        }
    }
}
