// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Every row drawn at a tab root stands in `AppRows`, every entry of
    /// `AppRows` is drawn or named as an asker that is no row, and each tab
    /// draws its rows in the order of the list. Read at the sources in both
    /// directions.
    @Suite struct AppRowsFenceTests {
        static let list = "Sources/Models/AppRows.swift"

        /// The keys of the list, in its order.
        static func keys(_ files: [TreeFile]) throws -> [String] {
            try files.at(list).code.matches(of: /AppRow\(key: "([^"]+)"/).map { String($0.1) }
        }

        /// Where a row is drawn: the tab root's struct, the property or
        /// function inside it, and, where one declaration draws several rows,
        /// a literal on the heading line or the line above it.
        struct Site: Hashable, CustomStringConvertible {
            let owner: String
            let name: String
            var anchor: String? = nil
            var description: String { "\(owner).\(name)" + (anchor.map { " [\($0)]" } ?? "") }
        }

        /// The tab roots, and the catalog page that signed out IS the
        /// audiobooks tab.
        static let roots: [(file: String, owner: String)] = [
            ("Sources/Views/HomeView.swift", "HomeView"),
            ("Sources/Views/LibraryView.swift", "LibraryView"),
            ("Sources/Views/FreeAudiobooksPage.swift", "FreeAudiobooksPage"),
            ("Sources/Views/Music/MusicView.swift", "MusicView"),
            ("Sources/Views/PodcastsView.swift", "PodcastsView"),
            ("Sources/Views/Radio/RadioView.swift", "RadioView"),
        ]

        static let sites: [String: [Site]] = [
            "home.continue": [Site(owner: "HomeView", name: "continueSection")],
            "home.routines": [Site(owner: "HomeView", name: "routinesSection")],
            "home.upNext": [Site(owner: "HomeView", name: "upNextSection")],
            "home.listenAgain": [Site(owner: "HomeView", name: "recentlyPlayedSection")],
            "home.latestEpisodes": [Site(owner: "HomeView", name: "latestEpisodesSection")],
            "home.rediscover": [Site(owner: "HomeView", name: "rediscoverSection")],
            // The three shares of the one Browse row.
            "home.recommendations": [Site(owner: "HomeView", name: "browseSection")],
            "home.discoverMusic": [Site(owner: "HomeView", name: "browseSection")],
            "home.discoverBooks": [Site(owner: "HomeView", name: "browseSection")],
            "home.recentlyAdded": [Site(owner: "HomeView", name: "recentlyAddedSection")],

            // A media tab draws its catalog rows as sections without a server
            // of the area and folds them into its Browse row with one.
            "books.catalog": [Site(owner: "LibraryView", name: "freeAudiobooksSection"),
                              Site(owner: "FreeAudiobooksPage", name: "feedSection"),
                              Site(owner: "FreeAudiobooksPage", name: "tileSection"),
                              Site(owner: "FreeAudiobooksPage", name: "failureLine")],
            "books.charts": [Site(owner: "FreeAudiobooksPage", name: "chartsSection")],
            "books.localFiles": [Site(owner: "LibraryView", name: "localFilesSection")],
            "books.continue": [Site(owner: "LibraryView", name: "continueFeaturedSection")],
            "books.recentlyAdded": [Site(owner: "LibraryView", name: "recentlyAddedGrid")],
            "books.downloaded": [Site(owner: "LibraryView", name: "downloadedSection")],
            "books.playlists": [Site(owner: "LibraryView", name: "playlistsSection")],
            "books.allBooks": [Site(owner: "LibraryView", name: "allBooksSection")],

            "music.netlabels": [Site(owner: "MusicView", name: "catalogSections", anchor: "\"Netlabels\""),
                                Site(owner: "MusicView", name: "browseRow")],
            "music.oldRecords": [Site(owner: "MusicView", name: "catalogSections", anchor: "ShellacSection("),
                                 Site(owner: "MusicView", name: "browseRow")],
            "music.jamendo": [Site(owner: "MusicView", name: "catalogSections", anchor: "\"Music (Jamendo)\""),
                              Site(owner: "MusicView", name: "browseRow")],
            "music.musopen": [Site(owner: "MusicView", name: "catalogSections", anchor: "MusopenRow("),
                              Site(owner: "MusicView", name: "browseRow")],
            "music.playlists": [Site(owner: "MusicView", name: "playlistRow")],
            "music.recentlyPlayed": [Site(owner: "MusicView", name: "recentlyPlayedRow")],
            // The shelf function draws only this row now; its call is counted below.
            "music.recentlyAdded": [Site(owner: "MusicView", name: "shelf")],

            "podcasts.continue": [Site(owner: "PodcastsView", name: "nextUpSection")],
            "podcasts.radioPlays": [Site(owner: "PodcastsView", name: "hoerspieleSection"),
                                    Site(owner: "PodcastsView", name: "browseRow")],
            "podcasts.recommended": [Site(owner: "PodcastsView", name: "recommendationsSection"),
                                     Site(owner: "PodcastsView", name: "browseRow")],
            "podcasts.subscriptions": [Site(owner: "PodcastsView", name: "recentlyUpdatedSection")],
            "podcasts.latestEpisodes": [Site(owner: "PodcastsView", name: "latestEpisodesSection")],
            "podcasts.coListened": [Site(owner: "PodcastsView", name: "coListenedSection")],
            "podcasts.pinchflat": [Site(owner: "PodcastsView", name: "pinchflatGroupSection")],
            "podcasts.notFollowed": [Site(owner: "PodcastsView", name: "needsSignInSection")],
            "podcasts.premium": [Site(owner: "PodcastsView", name: "premiumSection")],
            "podcasts.downloaded": [Site(owner: "PodcastsView", name: "downloadedShelf")],
            "podcasts.playlists": [Site(owner: "PodcastsView", name: "foldersSection"),
                                   Site(owner: "PodcastsView", name: "playlistsSection")],

            "radio.myStations": [Site(owner: "RadioView", name: "body", anchor: "RadioFeaturedCardRow(")],
            "radio.catalog": [Site(owner: "RadioView", name: "body", anchor: "RowHeading<RadioRoute>("),
                              Site(owner: "RadioView", name: "genreSection"),
                              Site(owner: "RadioView", name: "regionSection")],
            "radio.recentlyPlayed": [Site(owner: "RadioView", name: "cardRow")],
        ]

        /// Entries that ask a service without drawing a row of their own.
        static let askers: Set<String> = ["books.search", "podcasts.search", "radio.search", "radio.stationLogos"]

        /// Headings at a tab root that head no row, each with its reason.
        static let notRows: [Site: String] = [
            Site(owner: "PodcastsView", name: "body", anchor: "\"No podcasts yet\""):
                "the empty state's way to add a first show",
            Site(owner: "RadioView", name: "browseCardScroller"):
                "the cards under a counted heading drawn above them, by the rows that call it; no title of its own",
        ]

        /// What heads a row: the shared heading, a heading set by hand, and
        /// the parts that carry their own heading.
        static let heading = try! NSRegularExpression(pattern: #"RowHeading|\.font\(\.title3\)\.bold\(\)|LatestEpisodesGrid\(|ShellacSection\(|FreeCatalogRows\(|RadioFeaturedCardRow\(|RadioCardRow\(|BrowseRow\(|StartBrowse\(|PlaylistHomeSection\(|PodcastFolderRow\(|MusopenRow\("#)
        static let declaration = try! NSRegularExpression(pattern: #"^\s*(?:@\w+\s+)*(?:(?:private|fileprivate|static|nonisolated)\s+)*(?:var|func)\s+(\w+)"#)

        /// One heading found at a tab root: its owner, its declaration, and
        /// the line with the one above it, for the anchors.
        struct Found {
            let owner: String
            let name: String
            let lines: String
            let number: Int
        }

        /// The headings inside the root struct and its extensions, each with
        /// the nearest declaration above it.
        static func headings(in code: String, owner: String) -> [Found] {
            let lines = code.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            var inside = false
            var current = "?"
            var found: [Found] = []
            for (index, line) in lines.enumerated() {
                if !line.hasPrefix(" "), line.range(of: #"^(?:\w+\s+)*(?:struct|extension)\s+\#(owner)\b"#,
                                                   options: .regularExpression) != nil {
                    inside = true
                    continue
                }
                if inside, line == "}" { inside = false; continue }
                guard inside else { continue }
                let range = NSRange(line.startIndex..., in: line)
                if let match = declaration.firstMatch(in: line, range: range),
                   let name = Range(match.range(at: 1), in: line) {
                    current = String(line[name])
                }
                let code = line.components(separatedBy: "//").first ?? line
                if heading.firstMatch(in: code, range: NSRange(code.startIndex..., in: code)) != nil {
                    let above = index > 0 ? lines[index - 1] : ""
                    found.append(Found(owner: owner, name: current, lines: above + "\n" + line, number: index + 1))
                }
            }
            return found
        }

        static func matches(_ site: Site, _ found: Found) -> Bool {
            site.owner == found.owner && site.name == found.name
                && (site.anchor.map { found.lines.contains($0) } ?? true)
        }

        /// The order of the tabs: per tab, the calls at the root in the
        /// order they must render, each with the row it draws (nil for what
        /// is no row: a notice, the library deck, a branch). Read in sequence,
        /// each one after the one before.
        struct Order {
            let file: String
            let from: String
            let steps: [(call: String, key: String?)]
        }

        static let orders: [Order] = [
            Order(file: "Sources/Views/HomeView.swift",
                  from: "LazyVStack(alignment: .leading, spacing: TabContentLayout.sectionSpacing) {",
                  steps: [("continueSection", "home.continue"), ("routinesSection", "home.routines"),
                          ("upNextSection", "home.upNext"),
                          ("recentlyPlayedSection", "home.listenAgain"), ("latestEpisodesSection", "home.latestEpisodes"),
                          ("if recentlyAddedRowVisible { recentlyAddedSection }", "home.recentlyAdded"),
                          ("if rediscoverRowVisible { rediscoverSection }", "home.rediscover"),
                          ("if browseVisible { browseSection }", "home.recommendations")]),
            Order(file: "Sources/Views/LibraryView.swift",
                  from: "private var content: some View {",
                  steps: [("AbsSessionStateBanner()", nil), ("continueFeaturedSection", "books.continue"),
                          ("if !AppSession.shared.authViewModel.isLoggedIn {", nil),
                          ("localFilesSection", "books.localFiles"), ("stockSections", nil),
                          ("allBooksSection", "books.allBooks"),
                          ("browseOffer", "books.catalog"),
                          ("} else {", nil), ("stockSections", nil),
                          ("librarySectionState", nil), ("allBooksSection", "books.allBooks"),
                          ("browseOffer", "books.catalog"), ("bookTabDeck", nil), ("historySection", nil)]),
            Order(file: "Sources/Views/LibraryView.swift",
                  from: "private var stockSections: some View {",
                  steps: [("downloadedSection", "books.downloaded"), ("recentlyAddedGrid", "books.recentlyAdded"),
                          ("playlistsSection", "books.playlists")]),
            Order(file: "Sources/Views/Music/MusicView.swift",
                  from: "private var content: some View {",
                  steps: [("playlistRow", "music.playlists"), ("vm.errorText", nil),
                          ("recentlyPlayedRow", "music.recentlyPlayed"), ("libraryList", nil),
                          ("shelf(\"Recently Added\"", "music.recentlyAdded"),
                          ("case .row: browseRow", nil), ("case .sections: catalogSections", nil),
                          ("ListeningHistoryRow(route: MusicRoute.history", nil),
                          // The sections in their own declaration, below the tab's body.
                          ("\"Netlabels\"", "music.netlabels"),
                          ("ShellacSection(", "music.oldRecords"), ("\"Music (Jamendo)\"", "music.jamendo"),
                          ("MusopenRow(", "music.musopen")]),
            Order(file: "Sources/Views/PodcastsView.swift",
                  from: "VStack(alignment: .leading, spacing: TabContentLayout.sectionSpacing) {",
                  steps: [("nextUpSection", "podcasts.continue"), ("needsSignInSection", "podcasts.notFollowed"),
                          ("latestEpisodesSection", "podcasts.latestEpisodes"), ("foldersSection", "podcasts.playlists"),
                          ("pinchflatGroupSection", "podcasts.pinchflat"),
                          ("premiumSection", "podcasts.premium"), ("recentlyUpdatedSection", "podcasts.subscriptions"),
                          ("playlistsSection", nil),
                          ("downloadedShelf", "podcasts.downloaded"), ("coListenedSection", "podcasts.coListened"),
                          ("case .row: browseRow", nil), ("case .sections: catalogSections", nil),
                          ("historyRow", nil),
                          // The sections in their own declaration, below the tab's body.
                          ("if recommendedRowVisible { recommendationsSection }", "podcasts.recommended"),
                          ("hoerspieleSection", "podcasts.radioPlays")]),
            Order(file: "Sources/Views/Radio/RadioView.swift",
                  from: "LazyVStack(alignment: .leading, spacing: TabContentLayout.sectionSpacing) {",
                  steps: [("RadioFeaturedCardRow(", "radio.myStations"),
                          ("cardRow(title: String(localized: \"Recently Played\")", "radio.recentlyPlayed"),
                          ("if showsPopular {", "radio.catalog"), ("if catalogRowVisible { regionSection }", "radio.catalog"),
                          ("genreSection", "radio.catalog")]),
        ]

        /// Where each call stands, searched in sequence from `from`; nil for a
        /// call that does not follow the one before it.
        static func sequence(_ order: Order, in code: String) -> [Int?] {
            guard let start = code.range(of: order.from) else { return order.steps.map { _ in nil } }
            var cursor = start.upperBound
            return order.steps.map { step in
                guard let hit = code.range(of: step.call, range: cursor..<code.endIndex) else { return nil }
                cursor = hit.upperBound
                return code.distance(from: code.startIndex, to: hit.lowerBound)
            }
        }

        static func allHeadings(_ files: [TreeFile]) throws -> [Found] {
            try roots.flatMap { root in headings(in: try files.at(root.file).text, owner: root.owner) }
        }

        static func rootsAndList() throws -> [TreeFile] { try Tree.shared.files(roots.map(\.file) + [list]) }

        @Test("every heading at a tab root belongs to a row of the list, and every row is drawn or a named asker")
        func theListAndTheTabsAgree() throws {
            let files = try Self.rootsAndList()
            let home = try files.at("Sources/Views/HomeView.swift")
            let stray = home.replacing("private var rediscoverSection: some View {",
                                       with: "private var strange: some View {\n        RowHeading.plain(\"X\")\n    }\n    private var rediscoverSection: some View {")
            let undrawn = home.replacing("private var rediscoverSection: some View {", with: "private var elsewhere: some View {")
            let unlisted = try files.at(Self.list).replacing("AppRow(key: \"home.rediscover\"", with: "AppRow(key: \"home.other\"")
            try Fence.wholeSet(files, offenders: [stray, undrawn, unlisted]) { files in
                let found = try Self.allHeadings(files)
                let keys = Set(try Self.keys(files))
                var broken = found.count > 30 ? [] : ["the reading found only \(found.count) headings"]
                let known = Self.sites.values.flatMap { $0 } + Array(Self.notRows.keys)
                broken += found.filter { heading in !known.contains { Self.matches($0, heading) } }
                    .map { "\($0.owner).\($0.name) draws a row without an entry" }
                broken += Set(Self.sites.keys).subtracting(keys).sorted().map { "\($0) has a place and no entry" }
                broken += keys.subtracting(Self.sites.keys).subtracting(Self.askers).sorted().map { "\($0) has an entry and no place" }
                broken += Self.askers.subtracting(keys).sorted().map { "\($0) asks without an entry" }
                for (key, places) in Self.sites {
                    broken += places.filter { site in !found.contains { Self.matches(site, $0) } }.map { "\(key): \($0) draws no heading" }
                }
                broken += Self.notRows.keys.filter { site in !found.contains { Self.matches(site, $0) } }.map { "\($0) is gone, take it out of the stock" }
                return broken
            }
        }

        @Test("the shelf and the card row that draw one row each are called for that row alone")
        func oneCallOneRow() throws {
            let music = try Tree.shared.file("Sources/Views/Music/MusicView.swift")
            let radio = try Tree.shared.file("Sources/Views/Radio/RadioView.swift")
            Fence.wholeSet([music, radio], offenders: [music.appending("\nshelf(\"Other\")"),
                                                       radio.appending("\ncardRow(title: String(localized: \"Other\"))")]) { files in
                [("shelf(\"", "shelf(\"Recently Added\""),
                 ("cardRow(title: String(localized:", "cardRow(title: String(localized: \"Recently Played\")")].compactMap { call, own in
                    let calls = files.map { $0.code.components(separatedBy: call).count - 1 }.reduce(0, +)
                    let right = files.map { $0.code.components(separatedBy: own).count - 1 }.reduce(0, +)
                    return calls == 1 && right == 1 ? nil : "\(call) is called \(calls) times, \(right) for its row"
                }
            }
        }

        @Test("every tab stands in its order, and the list of rows too")
        func everyTabStandsInItsOrder() throws {
            let files = try Self.rootsAndList()
            let home = try files.at("Sources/Views/HomeView.swift")
            let swapped = home.replacing("if rediscoverRowVisible { rediscoverSection }", with: "")
            let list = try files.at(Self.list)
            let reordered = list.replacing("\"home.upNext\"", with: "\"-\"").replacing("\"home.routines\"", with: "\"home.upNext\"")
                .replacing("\"-\"", with: "\"home.routines\"")
            try Fence.wholeSet(files, offenders: [swapped, reordered]) { files in
                let all = try Self.keys(files)
                return try Self.orders.flatMap { order in
                    let places = Self.sequence(order, in: try files.at(order.file).code)
                    var broken = zip(order.steps, places).filter { $0.1 == nil }
                        .map { "\(order.file): \($0.0.call) does not follow the call before it" }
                    var drawn: [String] = []
                    for key in order.steps.compactMap({ $0.key }) where !drawn.contains(key) { drawn.append(key) }
                    let listed = all.filter { drawn.contains($0) }
                    if listed != drawn { broken.append("\(order.file): the list says \(listed), the tab draws \(drawn)") }
                    return broken
                }
            }
        }

        @Test("the reading itself: heading, declaration, anchor and order")
        func theReadingItself() {
            let code = """
            struct Other: View {
                var body: some View { RowHeading.plain("x") }
            }
            struct Root: View {
                private var one: some View {
                    RowHeading.plain("One")
                }
                // RowHeading in a comment counts not
                func two() -> some View {
                    Text("Two")
                        .font(.title3).bold()
                }
            }
            """
            let found = Self.headings(in: code, owner: "Root")
            #expect(found.map(\.name) == ["one", "two"])
            #expect(found.last.map { Self.matches(Site(owner: "Root", name: "two", anchor: "\"Two\""), $0) } == true)
            #expect(found.last.map { Self.matches(Site(owner: "Root", name: "two", anchor: "\"One\""), $0) } == false)
            let probe = Order(file: "", from: "start", steps: [("a", nil), ("b", nil)])
            #expect(!Self.sequence(probe, in: "start a b").contains(nil))
            #expect(Self.sequence(probe, in: "start b a") == [8, nil], "the reading sees no order")
        }

        /// The settings that switch a row, as the list names them.
        static func switches(_ list: TreeFile) -> Set<String> {
            Set(list.code.matches(of: /storageKey: AppStorageKeys\.(\w+)/).map { String($0.1) })
        }

        @Test("no surface writes a row's switch itself: `AppRows.setVisible` does, and runs the cleanup rule")
        func oneWritePathForARow() throws {
            let switches = Self.switches(try Tree.shared.file(Self.list))
            #expect(switches.count > 10, "the list names only \(switches.count) switches")
            let held = "@AppStorage(AppStorageKeys.homeRecommendations) private var row = true\n"
            let past: [String] = [
                held + "AppSwitch(isOn: $row)", held + "Button { row = false }", held + "Button { row.toggle() }",
                "defaults.set(false, forKey: AppStorageKeys.homeRecommendations)", "AppStorageKeys.set(false, for: AppStorageKeys.homeRecommendations)",
                "AppStorageKeys.set(newValue, for: row.storageKey ?? \"\")", "defaults.set(newValue, forKey: row.storageKey!)",
                "_shown = AppStorage(wrappedValue: true, row.storageKey!)", "_shown = AppStorage(row.storageKey!)",
            ]
            let offenders = past.map { TreeFile(path: "Sources/Views/X.swift", text: $0) }
            let files = try Tree.shared.sources().filter { $0.path.hasPrefix("Sources/Views/") }
            Fence.eachFile(files, offenders: offenders) { file in
                var broken = file.squeezed.matches(of: /, for(?:Key)?: AppStorageKeys\.(\w+)/).map { String($0.1) }
                    .filter { switches.contains($0) }.map { "writes \($0)" }
                // The page of the rows knows a key only as the row's own.
                broken += file.squeezed.matches(of: /set\([^)]*\.storageKey|AppStorage\((?:[^)]*[ .])?row\.storageKey/)
                    .map { "writes a row's own key: \($0.output)" }
                for held in file.code.matches(of: /@AppStorage\(AppStorageKeys\.(\w+)\)\s+(?:private\s+)?var\s+(\w+)/)
                where switches.contains(String(held.1)) {
                    let name = String(held.2)
                    // Behind the declaration: a binding, an assignment, a toggle.
                    let rest = String(file.code[held.range.upperBound...].drop { $0 != "\n" })
                    if rest.contains("$\(name)") || rest.contains("\(name).toggle()")
                        || rest.range(of: "(?<![A-Za-z0-9_.])\(name) = ", options: .regularExpression) != nil {
                        broken.append("writes \(held.1) through \(name)")
                    }
                }
                return broken
            }
        }

        /// Lines naming `token` that stand outside an `#if DEBUG` block.
        static func outsideDebug(_ token: String, in text: String) -> Int {
            var depth = 0
            var count = 0
            for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("#if") {
                    if depth > 0 || trimmed.hasPrefix("#if DEBUG") { depth += 1 }
                } else if trimmed.hasPrefix("#endif") {
                    depth = max(0, depth - 1)
                } else if depth == 0, !trimmed.hasPrefix("//"), trimmed.contains(token) {
                    count += 1
                }
            }
            return count
        }

        @Test("a diagnosis section of a tab exists only in the development build")
        func aDiagnosisIsDebugOnly() throws {
            let files = try Tree.shared.sources().filter { $0.code.contains("DiagnosisSection") }
            Fence.eachFile(files, offenders: [TreeFile(path: "Sources/Views/X.swift", text: "#if DEBUG\nlogoDiagnosisSection\n#endif\nlogoDiagnosisSection")]) { file in
                let lines = Self.outsideDebug("DiagnosisSection", in: file.text)
                return lines == 0 ? [] : ["\(lines) lines reach a release build"]
            }
        }
    }
}
