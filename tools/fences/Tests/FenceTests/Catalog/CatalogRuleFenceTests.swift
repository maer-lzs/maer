// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Decisions about a catalogue title that fall in one place, whoever
    /// draws the title.
    @Suite struct CatalogRuleFenceTests {
        /// At most four reads run at archive.org at once: whoever builds an
        /// address of its search sends it through the limit, and nothing
        /// beside it.
        @Test("every search at archive.org is read through the limit of its host")
        func everySearchKeepsTheLimit() throws {
            let address = "var comp = URLComponents(string: \"https://archive.org/advancedsearch.php\")!"
            let free = TreeFile(path: "Sources/Networking/X.swift",
                                text: "static func a() {\n\(address)\nlet (data, _) = try await RequestRetryPolicy.fetch(URLRequest(url: url))\n}")
            let files = try Tree.shared.sources().filter { $0.code.contains("archive.org/advancedsearch.php") }
            Fence.eachFile(files, offenders: [free]) { file in
                file.squeezed.components(separatedBy: "archive.org/advancedsearch.php").dropFirst().compactMap { piece in
                    let body = piece.components(separatedBy: " func ").first ?? piece
                    let reads = body.components(separatedBy: "RequestRetryPolicy.fetch(").count - 1
                    let limited = body.components(separatedBy: "HostReads.archive.run { try await RequestRetryPolicy.fetch(").count - 1
                    return reads > 0 && reads == limited ? nil : "\(limited) of \(reads) reads of a search go through the limit"
                }
            }
        }

        /// A page that waits for a fetch of the catalogue rows first asks
        /// the database for the kept ones and shows them.
        @Test("the kept rows are read and shown before a page waits for the fetch of its rows")
        func keptRowsStandBeforeAFetch() throws {
            let start = "async let a: Void = SourceBudget.run { await freeCatalogStore.ensureSourcesLoaded() }\n"
            let late = TreeFile(path: "Sources/Views/X.swift", text: start + "await a\nawait freeCatalogStore.restore()\nif freeCatalogStore.hasKeptRows {}")
            let never = TreeFile(path: "Sources/Views/X.swift", text: start + "await a")
            let unseen = TreeFile(path: "Sources/Views/X.swift", text: start + "await freeCatalogStore.restore()\nawait a")
            let fetch = #/async let (\w+)[^\n]*atalogStore\.ensure(?:Sources)?Loaded\(\)/#
            let files = try Tree.shared.sources().filter { $0.code.contains(fetch) }
            Fence.eachFile(files, offenders: [late, never, unseen]) { file in
                let code = file.code
                let awaited = code.matches(of: fetch).compactMap { code.range(of: "await \($0.output.1)")?.lowerBound }
                guard let first = awaited.min() else { return ["never waits for its fetch"] }
                let before = code[..<first]
                guard let kept = before.range(of: "await freeCatalogStore.restore()") else { return ["waits before it reads the kept rows"] }
                return before[kept.upperBound...].contains("freeCatalogStore.hasKeptRows") ? [] : ["reads the kept rows and does not show them"]
            }
        }

        /// The page of a catalogue source counts the titles its rows share
        /// in one line per pass. A pass a person starts again after a
        /// failure is not counted.
        @Test("every pass over the shelves of a source page ends with its line")
        func everyPassOfTheShelvesEndsWithItsLine() throws {
            let silent = TreeFile(path: "Sources/Views/X.swift", text: "await loadShelves(by: \"open\")\nlogOverlap(by: \"stock\")")
            let files = try Tree.shared.sources().filter { $0.code.contains("loadShelves(by: \"") }
            Fence.eachFile(files, offenders: [silent]) { file in
                file.code.matches(of: #/loadShelves\(by: "(\w+)"\)/#).filter { $0.output.1 != "retry" }.compactMap { pass in
                    file.code[pass.range.upperBound...].contains("logOverlap(by: \"\(pass.output.1)\")")
                        ? nil : "the pass \(pass.output.1) ends without its line"
                }
            }
        }

        /// The provider builds the songs of a release from one answer. A
        /// view that resolves them one by one asks once per song, and one
        /// that drops the count plays a shorter album without a word.
        @Test("a page that takes the songs of a release says how many are missing, and resolves none itself")
        func anAlbumPageSaysWhatIsMissing() throws {
            let ask = "let answer = await ArchiveMusicLoader.albumSongs(albumId: itemId, count: tracks.count)\n"
            let mute = TreeFile(path: "Sources/Views/X.swift", text: ask + "missingSongs = 0\nSelf.missingSongsLine(count: missingSongs)")
            let unsaid = TreeFile(path: "Sources/Views/X.swift", text: ask + "missingSongs = answer.missing")
            let single = TreeFile(path: "Sources/Views/X.swift", text: "await provider.resolveItem(forId: CatalogSongID.make(album: id, index: 0))")
            let asks = #/ArchiveMusicLoader\.albumSongs\(albumId: [^)]*count:/#
            try Fence.wholeSet(try Tree.shared.sources(), offenders: [mute, unsaid, single]) { files in
                let pages = files.filter { $0.code.contains(asks) }
                return (pages.isEmpty ? ["no page takes the songs of a release"] : [])
                    + pages.filter { !$0.code.contains("missingSongs = answer.missing") }.map { "\($0.path) drops the count of the missing songs" }
                    + pages.filter { !$0.code.contains("missingSongsLine(count: missingSongs)") }.map { "\($0.path) does not say the missing songs" }
                    + files.filter { $0.path.hasPrefix("Sources/Views/") && $0.code.contains("resolveItem(forId: CatalogSongID.make") }
                        .map { "\($0.path) resolves the songs one by one" }
            }
        }

        /// Where a hit of the search leads falls in `SearchScreen.choose`.
        @Test("a chosen hit of the search goes through the one choice")
        func aHitIsChosenInOnePlace() throws {
            let past = TreeFile(path: "Sources/Views/X.swift", text: "Button { onOpen(result) } label: { row }")
            let page = TreeFile(path: "Sources/Views/X.swift", text: "Button { onOpenLibraryPage(.author(result.title)) } label: { row }")
            let unasked = try Tree.shared.file("Sources/Views/SearchScreen.swift").replacing(" choose(result)", with: " model.commitQuery()")
            try Fence.wholeSet(try Tree.shared.sources(), offenders: [past, page, unasked]) { files in
                func places(_ call: String) -> [String] {
                    files.flatMap { file in Array(repeating: file.name, count: file.code.components(separatedBy: call).count - 1) }
                }
                return ["onOpen(result)", "onOpenLibraryPage(.author(", " choose(result)"].compactMap { call in
                    places(call) == ["SearchScreen.swift"] ? nil : "\(call) stands in \(places(call))"
                }
            }
        }

        /// The seal and the rule of the rights line stand in the one
        /// section; the page of a title, the page of a release and the
        /// player draw it.
        @Test("the rights of a catalogue title stand in the one section, on the two pages and in the player")
        func oneRightsSection() throws {
            let home = "Sources/Views/CatalogDetailExtras.swift"
            let surfaces: Set<String> = ["BookDetailScreen.swift", "CatalogSourcePage.swift", "PlayerView.swift"]
            let sealed = TreeFile(path: "Sources/Views/X.swift", text: "Label(licence, systemImage: \"checkmark.seal\")")
            let ruled = TreeFile(path: "Sources/Views/X.swift", text: "switch CatalogRightsLine.of(itemId: id, licence: nil, year: nil) {")
            let bare = TreeFile(path: "Sources/Views/PlayerView.swift", text: "struct PlayerView {}")
            try Fence.wholeSet(try Tree.shared.sources(), offenders: [sealed, ruled, bare]) { files in
                let others = files.filter { $0.path != home }
                return others.filter { $0.code.contains("\"checkmark.seal\"") }.map { "\($0.path) draws a seal of its own" }
                    + others.filter { $0.code.contains("CatalogRightsLine.of(") }.map { "\($0.path) decides a rights line of its own" }
                    + surfaces.symmetricDifference(others.filter { $0.code.contains("CatalogRightsSection(") }.map(\.name)).sorted()
                        .map { "\($0): the surfaces of the rights section changed" }
            }
        }

        @Test("the sentence on responsibility stands once, in the settings")
        func theResponsibilityStandsOnce() throws {
            let twice = TreeFile(path: "Sources/Views/X.swift", text: "Text(verbatim: UserResponsibility.sentence)")
            try Fence.wholeSet(try Tree.shared.sources(), offenders: [twice]) { files in
                let users = files.filter { $0.code.contains("UserResponsibility.sentence") }.map(\.name)
                return users == ["SettingsView.swift"] ? [] : ["the sentence stands in \(users)"]
            }
        }

        /// The parameter has a default for a source without titles of its
        /// own rights, so a caller can leave the question out unseen.
        @Test("whoever offers a download asks whether the title may be kept")
        func everyOfferAsks() throws {
            let offenders = ["if MediaDownloadOffer.isPossible(provider.capabilities) {",
                             "if MediaDownloadOffer.isPossible(provider.capabilities, mayKeep: true) {"]
                .map { TreeFile(path: "Sources/Views/X.swift", text: $0) }
            let files = try Tree.shared.sources().filter { $0.code.contains("MediaDownloadOffer.isPossible(") }
            Fence.eachFile(files, offenders: offenders) { file in
                file.squeezed.components(separatedBy: "MediaDownloadOffer.isPossible(").dropFirst()
                    .filter { $0.firstMatch(of: #/^[^{]*?mayKeep: [^{]*?\.mayKeep\(itemId:/#) == nil }
                    .map { "does not ask: \($0.prefix(80))" }
            }
        }

        /// A menu that offers Details of an archive release offers its
        /// download too. The shared menu of the collections carries both by
        /// itself (`CollectionMenuItems.catalog`).
        @Test("every tile menu of the archive's music carries the download entry of music")
        func archiveMusicTilesCarryTheEntry() throws {
            let pages = ["Sources/Views/Music/ArchiveMusicPages.swift", "Sources/Views/Music/ShellacSection.swift"]
            let without = TreeFile(path: pages[0], text: ".contextMenu {\n CatalogDetailsButton(itemId: item.id)\n CatalogQueueButtons(itemId: item.id)\n}")
            let none = TreeFile(path: pages[1], text: "struct ShellacSection {}")
            Fence.eachFile(try Tree.shared.files(pages), offenders: [without, none]) { file in
                let menus = file.code.components(separatedBy: ".contextMenu {").dropFirst().map { $0.prefix(320) }
                    .filter { $0.contains("CatalogQueueButtons(itemId: item.id)") }
                if menus.isEmpty { return ["no tile menu was read"] }
                return menus.filter { !$0.contains("MusicDownloadMenuItems(itemId: item.id)") }.map { "no download entry: \($0.prefix(80))" }
            }
        }

        @Test("the catalogue music tiles of Browse and of the Music tab share the one menu")
        func theMusicTilesShareTheMenu() throws {
            let files = try Tree.shared.files(["Sources/Views/BrowseRow.swift", "Sources/Views/Music/MusicView.swift"])
            Fence.eachFile(files, offenders: [TreeFile(path: "Sources/Views/BrowseRow.swift", text: ".contextMenu { Button(\"Play\") {} }")]) { file in
                file.code.contains("CollectionMenuItems.catalog(item, playerCoordinator: playerCoordinator)") ? [] : ["another menu"]
            }
        }

        @Test("every notice of a catalogue's stock on a catalogue page says when the stock was last updated")
        func theNoticeKnowsTheLastUpdate() throws {
            let silent = TreeFile(path: "Sources/Views/X.swift", text: "CatalogStockNotice(state: stockService.state(key), collection: name)")
            let files = try Tree.shared.sources().filter { $0.code.contains("CatalogStockNotice(") }
            Fence.eachFile(files, offenders: [silent]) { file in
                let notices = file.squeezed.components(separatedBy: "CatalogStockNotice(").count - 1
                let handed = file.squeezed.components(separatedBy: "lastUpdated: stockService.lastUpdated(").count - 1
                return handed < notices ? ["\(notices) notices, \(handed) with the last update"] : []
            }
        }

        /// The introduction of a page ends before the fold of an open
        /// device. A sentence above a strip that scrolls sideways is the
        /// sentence of a row and runs with it.
        @Test("every introduction of a catalogue page stays left of the fold")
        func everyIntroKeepsLeftOfTheFold() throws {
            let intro = #/(?:headerNote\)|[rR]ightsNotice\)|majorityRightsNote \{ Text\(note\)|the source states\."\))/#
            let wide = TreeFile(path: "Sources/Views/X.swift",
                                text: "Text(area.headerNote)\n .font(.caption)\n .foregroundStyle(.secondary)\n .padding(.horizontal)\nArchiveRightsNote()")
            let files = try Tree.shared.sources().filter { $0.path.hasPrefix("Sources/Views/") && $0.squeezed.firstMatch(of: intro) != nil }
            Fence.eachFile(files, offenders: [wide]) { file in
                file.squeezed.matches(of: intro).compactMap { match in
                    let after = file.squeezed[match.range.upperBound...].prefix(260)
                    return after.contains(".foldLeadingHalf()") || after.contains("ScrollView(.horizontal)")
                        ? nil : "runs over the fold: \(match.output) \(after.prefix(60))"
                }
            }
        }

        /// The places that show a failure of a catalogue, with how often.
        /// STOCK WITHOUT SINGLE REASONS: each count is the ways of one file that end in a failure a page shows.
        static let failureDoors: [String: Int] = [
            "CatalogPopularSource.swift": 1, "CatalogSourceLoader.swift": 1, "FreeCatalogLoader.swift": 4,
            "CatalogSourcePage.swift": 3, "ArchiveMusicPages.swift": 1, "MusicAlbumView.swift": 1,
        ]

        /// The door writes the measured reason to the log as it words the
        /// sentence, so a page that asks the bare sentence loses the reason.
        @Test("every catalogue page takes the sentence of a failure through the one door that also logs it")
        func everyPageGoesThroughTheDoor() throws {
            let bare = TreeFile(path: "Sources/Views/X.swift", text: "problem = FreeCatalog.failureReason(error, online: true)")
            let silent = TreeFile(path: "Sources/Views/Music/MusicAlbumView.swift", text: "struct MusicAlbumView {}")
            try Fence.wholeSet(try Tree.shared.sources(), offenders: [bare, silent]) { files in
                let homes: Set<String> = ["FreeCatalog.swift", "CatalogPageFailure.swift"]
                let beside = files.filter { !homes.contains($0.name) && $0.code.contains("FreeCatalog.failureReason(") }
                    .map { "\($0.path) asks the sentence beside the door" }
                let doors = Dictionary(files.map { ($0.name, $0.code.components(separatedBy: "CatalogPageFailure.sentence(for:").count - 1) },
                                       uniquingKeysWith: +)
                return beside + StockDrift.findings(counts: doors, stock: Self.failureDoors)
            }
        }

        /// The draw of a catalogue stands in the menu of its page. The row
        /// buttons are the shellac rows and the netlabels and Jamendo rows
        /// of the music tab; no further row grows one.
        @Test("every area page carries the shuffle of its catalogue in the menu, no further row a button")
        func theShuffleStandsInTheMenu() throws {
            let pages = ["ArchiveMusicPages.swift": 2, "MusicLibraryPages.swift": 1, "CatalogSourcePage.swift": 1]
            let buttons = ["MusicView.swift": 2, "ArchiveMusicPages.swift": 2, "ShellacSection.swift": 1]
            let row = TreeFile(path: "Sources/Views/X.swift", text: ".jamendoShuffle(coordinator: playerCoordinator)")
            let label = TreeFile(path: "Sources/Views/X.swift", text: "Label(\"Play something at random\", systemImage: \"shuffle\")")
            let page = TreeFile(path: "Sources/Views/CatalogSourcePage.swift", text: "struct CatalogSourcePage: View {}")
            try Fence.wholeSet(try Tree.shared.sources().filter { $0.path.hasPrefix("Sources/Views/") },
                               offenders: [row, label, page]) { files in
                func count(_ calls: [String]) -> [String: Int] {
                    Dictionary(files.map { file in
                        (file.name, calls.reduce(0) { $0 + file.code.components(separatedBy: $1).count - 1 })
                    }, uniquingKeysWith: +)
                }
                return StockDrift.findings(counts: count([".catalogShuffleActions"]), stock: pages).map { "area page: \($0)" }
                    + StockDrift.findings(counts: count([".catalogShuffle(area:", ".jamendoShuffle("]), stock: buttons).map { "row button: \($0)" }
                    + StockDrift.findings(counts: count(["Label(\"Play something at random\""]), stock: ["TabContentLayout.swift": 1]).map { "entry: \($0)" }
            }
        }

        /// The tiles that carry Details: the menu of the music collections,
        /// the four kinds of rows of an archive music area, the shellac
        /// rows, the Jamendo page and shelf, the Musopen and the Gutenberg
        /// tile.
        @Test("Details of a catalogue tile is the one button, no surface presents a sheet of its own")
        func detailsIsTheOneButton() throws {
            let sheet = TreeFile(path: "Sources/Views/X.swift", text: ".sheet(item: $detailItem) { FreeCatalogDetailSheet(item: $0) }")
            let more = TreeFile(path: "Sources/Views/X.swift", text: "CatalogDetailsButton(itemId: item.id)")
            try Fence.wholeSet(try Tree.shared.sources().filter { $0.path.hasPrefix("Sources/Views/") }, offenders: [sheet, more]) { files in
                let sheets = files.filter { file in
                    ["FreeCatalogDetailSheet", "$detailItem", "$freeDetailItem"].contains { file.code.contains($0) }
                }.map { "\($0.path) presents a details sheet" }
                let buttons = files.reduce(0) { $0 + $1.code.components(separatedBy: "CatalogDetailsButton(itemId:").count - 1 }
                return sheets + (buttons == 10 ? [] : ["\(buttons) details buttons instead of 10"])
            }
        }

        @Test("the rows of the catalogue are touched in their one store")
        func theRowsHaveOneStore() throws {
            let second = TreeFile(path: "Sources/ViewModels/X.swift", text: "try await connection.query(\"SELECT id FROM catalog_row\")")
            let files = try Tree.shared.sources().filter { $0.name != "CatalogRowStore.swift" }
            Fence.eachFile(files, offenders: [second]) { $0.text.contains("catalog_row") ? ["touches the rows of the catalogue"] : [] }
        }
    }
}
