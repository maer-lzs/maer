// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Which places may start, delete and show a download, and what they ask
    /// before they do.
    @Suite struct DownloadFenceTests {
        /// How many code lines of each file hold one of the needles, by path.
        static func counts(of needles: [String], in files: [TreeFile]) -> [String: Int] {
            Dictionary(uniqueKeysWithValues: files.map { file in
                (file.path, file.codeLines.count { line in needles.contains { line.contains($0) } })
            })
        }

        /// The struct each matching line stands in, as `File.swift:Type`.
        static func owners(of needle: String, in file: TreeFile) -> [String] {
            var owner = "?"
            var found: [String] = []
            for line in file.codeLines {
                if line.contains("struct "), let declared = line.firstMatch(of: #/^(?:private |fileprivate )?struct (\w+)/#) {
                    owner = String(declared.output.1)
                }
                if line.contains(needle) { found.append("\(file.name):\(owner)") }
            }
            return found
        }

        // MARK: Deleting

        /// Every place that deletes a download, with what it asks first.
        static let deletes = [
            "Sources/Views/BookGridComponents.swift": 1,        // menu of a book, asks isDeletableDownload
            "Sources/Views/BookDetailScreen.swift": 1,          // the page's bin, asks isDeletableDownload
            "Sources/Views/Music/MusicAlbumView.swift": 1,      // menu of an album, asks isDeletableDownload
            "Sources/Views/Music/MusicView.swift": 1,           // menu of a title, asks isDeletableDownload
            "Sources/Views/Podcasts/PodcastComponents.swift": 1, // menu of an episode row, asks isDeletableDownload
            // The episode menu asks isDeletableDownload; two sweeps delete
            // what PodcastAutoDownloadRules names, only their own downloads;
            // the fourth is the requirement of the protocol they delete through.
            "Sources/Views/Podcasts/PodcastHelpers.swift": 4,
            "Sources/Providers/AudiobookPreloader.swift": 1,    // AudiobookPreload.plan over its own downloads
            "Sources/Views/SettingsView.swift": 1,              // per kind, counted from downloadedItemIds
            // One and many, everything at once, and the remnants without a
            // mark, which remnantClears judges, and a list its server names
            // as empty, which deleteEmptied judges.
            "Sources/Networking/DownloadManager.swift": 6,
        ]

        @Test("every place that deletes a download is in the stock with what it asks first")
        func everyDeleteIsKnown() throws {
            let files = try Tree.shared.sources()
            let offender = TreeFile(path: "Sources/Views/X.swift", text: "Button { downloads.deleteDownload(itemId: id) }")
            let gone = try files.at("Sources/Views/SettingsView.swift").replacing("deleteDownloads(", with: "drop(")
            Fence.wholeSet(files, offenders: [offender, gone]) { files in
                StockDrift.findings(counts: Self.counts(of: ["deleteDownload(itemId:", "deleteDownloads("], in: files), stock: Self.deletes)
            }
        }

        /// `isDownloaded` answers whether a title plays without a network,
        /// also for an imported file that was never loaded.
        @Test("no button that deletes a download is offered by what plays offline")
        func noDeleteAsksTheAvailability() throws {
            let offender = "if downloads.isDownloaded(itemId: id) {\n    Button(role: .destructive) {\n"
            Fence.eachFile(try Tree.shared.sources(), offenders: [TreeFile(path: "Sources/Views/X.swift", text: offender)]) { file in
                let lines = file.code.components(separatedBy: "\n")
                return lines.indices.filter { index in
                    lines[index].contains("isDownloaded(itemId:")
                        && lines[index..<min(index + 3, lines.count)].contains { $0.contains("role: .destructive") }
                }.map { "asks the availability: \(lines[$0].trimmingCharacters(in: .whitespaces))" }
            }
        }

        @Test("exactly one view deletes all downloads at once, the row in the settings")
        func oneRowDeletesEverything() throws {
            let offender = TreeFile(path: "Sources/Views/X.swift", text: "struct X: View {\n    Button { m.deleteAllDownloads() }\n}")
            let gone = try Tree.shared.file("Sources/Views/SettingsView.swift").replacing("deleteAllDownloads()", with: "nothing()")
            Fence.wholeSet(try Tree.shared.files(in: ["Sources/Views"]), offenders: [offender, gone]) { files in
                let callers = files.flatMap { Self.owners(of: "deleteAllDownloads(", in: $0) }
                return callers == ["SettingsView.swift:StorageDeleteRow"] ? [] : ["deleted at once by \(callers)"]
            }
        }

        /// The row that deletes downloads stands under General for all of
        /// them, in the section of a kind, and under General again for a
        /// kind whose tab is missing.
        @Test("the row that deletes downloads stands in its three places")
        func theDeleteRowStandsInItsPlaces() throws {
            let places = ["SettingsView.swift:SettingsView", "SettingsView.swift:StorageKindSection", "SettingsView.swift:StorageUnreachableKindRows"]
            let offender = TreeFile(path: "Sources/Views/X.swift", text: "struct X: View {\n    StorageDeleteRow(kind: .music)\n}")
            let gone = try Tree.shared.file("Sources/Views/SettingsView.swift").replacing("StorageDeleteRow(kind: nil)", with: "EmptyView()")
            Fence.wholeSet(try Tree.shared.files(in: ["Sources/Views"]), offenders: [offender, gone]) { files in
                let found = files.flatMap { Self.owners(of: "StorageDeleteRow(kind:", in: $0) }.sorted()
                return found == places ? [] : ["it stands in \(found)"]
            }
        }

        /// A tap on a control that shows a finished download deletes
        /// nothing: a delete is a button marked as destructive, a named
        /// VoiceOver action, or a choice no button makes.
        @Test("a view deletes a download only from a destructive button or a named action")
        func aStateDeletesNothing() throws {
            // Not from a tap on a state: the sweeps, the protocol and the
            // bin of the book page.
            let judged = ["Sources/Views/Podcasts/PodcastHelpers.swift": 3, "Sources/Views/BookDetailScreen.swift": 1]
            let files = try Tree.shared.files(in: ["Sources/Views"])
            let offender = TreeFile(path: "Sources/Views/X.swift", text: ".onTapGesture {\n    m.deleteDownload(itemId: i)\n}")
            let plain = TreeFile(path: "Sources/Views/Y.swift", text: "Button { m.deleteDownload(itemId: i) } label: { x }")
            Fence.wholeSet(files, offenders: [offender, plain]) { files in
                let bare = Dictionary(uniqueKeysWithValues: files.map { file -> (String, Int) in
                    let lines = file.code.components(separatedBy: "\n")
                    return (file.path, lines.indices.count { index in
                        guard lines[index].contains("deleteDownload(itemId") else { return false }
                        let opened = index > 0 ? lines[index - 1] : ""
                        return !opened.contains("role: .destructive") && !opened.contains(".accessibilityAction(named:")
                    })
                })
                return StockDrift.findings(counts: bare, stock: judged)
            }
        }

        // MARK: Starting

        /// The files that start a download with a detail they hold already;
        /// every other one starts from an id through `startDownload`, which
        /// says when the fetch fails.
        static let holdsTheDetail: Set<String> = [
            "Sources/ViewModels/PlayerViewModel.swift",          // repairs a track of the title that plays
            "Sources/Views/BookDetailScreen.swift",              // the page's own detail, with the source that gave it
            "Sources/Views/Music/MusicAlbumView.swift",          // the page's own detail
            "Sources/Views/Podcasts/PodcastHelpers.swift",       // the automatic run, with its own message per episode
            "Sources/Providers/AudiobookPreloader.swift",        // needs the file sizes before it starts
        ]

        @Test("whoever loads from an id takes the one action that reports a failed fetch")
        func startingFromAnIdTakesTheOneAction() throws {
            let files = try Tree.shared.sources()
            let offender = TreeFile(path: "Sources/Views/X.swift", text: "await downloads.download(item: detail, provider: p, kind: nil)")
            let gone = try files.at("Sources/Providers/AudiobookPreloader.swift").replacing(".download(item:", with: ".take(item:")
            Fence.wholeSet(files, offenders: [offender, gone]) { files in
                let callers = Set(files.filter { $0.code.contains(".download(item:") || $0.code.contains(".downloadByHand(item:") || $0.code.contains(".fetchMissing(item:") }.map(\.path))
                return callers.symmetricDifference(Self.holdsTheDetail).sorted()
            }
        }

        /// A fixed source is the wrong server for every title that is not its own.
        @Test("no download names its source: it comes from the title")
        func noDownloadNamesItsSource() throws {
            let files = try Tree.shared.sources().filter { $0.code.contains("ownload(item") }
            let named = "downloads.download(\n    item: detail, provider: AppSession.shared.rssProvider, kind: nil)"
            let single = "downloads.startDownload(itemId: id, kind: .music, provider: SubsonicProvider.shared)"
            Fence.eachFile(files, offenders: [named, single].map { TreeFile(path: "Sources/Views/X.swift", text: $0) }) { file in
                let calls = file.squeezed.matches(of: #/ownload(?:ByHand)?\(\s?item(?:Id)?:[^{}]{0,160}?provider:\s?(AppSession\.shared\.\w*[pP]rovider|\w+Provider\.shared)(?![\w(])/#)
                return calls.map { "a download from \($0.output.1)" }
            }
        }

        // MARK: Showing

        /// The surfaces that draw the mark of a stored title. Tiles and
        /// cards draw it through their one stack of marks.
        static let marks = ["CoverGlyphStack.swift": 1, "MediaRowContent.swift": 1, "PodcastComponents.swift": 1]

        @Test("stored has one glyph, written once and drawn by the one mark")
        func storedHasOneGlyph() throws {
            let files = try Tree.shared.sources()
            let literal = TreeFile(path: "Sources/Views/X.swift", text: "Image(systemName: \"arrow.down.circle.fill\")")
            let mark = TreeFile(path: "Sources/Views/Y.swift", text: "DownloadedMark(size: .row)")
            Fence.wholeSet(files, offenders: [literal, mark]) { files in
                let written = files.filter { $0.code.contains("\"arrow.down.circle.fill\"") }.map(\.name)
                let drawn = Dictionary(files.map { ($0.name, $0.code.components(separatedBy: "DownloadedMark(size:").count - 1) }, uniquingKeysWith: +)
                return (written == ["CoverBadge.swift"] ? [] : ["the glyph is written in \(written)"])
                    + StockDrift.findings(counts: drawn, stock: Self.marks)
            }
        }

        /// The check in a circle means heard. A download question asked up
        /// to eight lines above a check is the question the check answers.
        @Test("no check shows a stored title")
        func noCheckShowsStored() throws {
            let questions = ["isDownloaded(", "isDeletableDownload(", "downloadedBadge", "showsDownloadedState"]
            let control = "if downloads.isDownloaded(itemId: item.id) {\n    if showsDownloadedState {\n        Image(systemName: \"checkmark.circle\")"
            let badge = "} else if downloads.isDownloaded(itemId: itemId) {\n    badge {\n        Image(systemName: \"checkmark\").font(.subheadline)"
            Fence.eachFile(try Tree.shared.sources(), offenders: [control, badge].map { TreeFile(path: "Sources/Views/X.swift", text: $0) }) { file in
                let lines = file.code.components(separatedBy: "\n")
                return lines.indices.filter { index in
                    lines[index].contains("\"checkmark")
                        && lines[max(0, index - 8)..<index].contains { line in questions.contains { line.contains($0) } }
                }.map { "a check for a stored title: \(lines[$0].trimmingCharacters(in: .whitespaces))" }
            }
        }

        /// Loading and deleting live in the long press of the covers and
        /// rows. The one arrow left keeps an episode on the server.
        @Test("no surface offers a download by a bare arrow")
        func noBareArrowOffersADownload() throws {
            let files = try Tree.shared.files(in: ["Sources/Views"])
            let offender = TreeFile(path: "Sources/Views/X.swift", text: "Image(systemName: \"arrow.down.circle\")")
            Fence.wholeSet(files, offenders: [offender]) { files in
                StockDrift.findings(counts: Self.counts(of: ["Image(systemName: \"arrow.down.circle\")", "Image(systemName: \"arrow.down\")"], in: files),
                                    stock: ["Sources/Views/Podcasts/PodcastShowView.swift": 1])
            }
        }

        /// How often each page carries the entries that load and delete.
        static let menus = [
            "Sources/Views/BookDetailScreen.swift": 1, "Sources/Views/BookGridComponents.swift": 1,
            "Sources/Views/CatalogSourcePage.swift": 1, "Sources/Views/Music/ArchiveMusicPages.swift": 5,
            "Sources/Views/Music/MusicAlbumView.swift": 3, "Sources/Views/Music/MusicView.swift": 2,
            "Sources/Views/Music/MusopenViews.swift": 1, "Sources/Views/Music/PlaylistCard.swift": 1,
            "Sources/Views/Music/ShellacSection.swift": 1,
            // The episodes' menu.
            "Sources/Views/Podcasts/LatestEpisodesGrid.swift": 1, "Sources/Views/Podcasts/PodcastComponents.swift": 2,
            "Sources/Views/Podcasts/PodcastEpisodeDetailView.swift": 1, "Sources/Views/PodcastsView.swift": 1,
        ]

        @Test("every page with something to load carries the entries that load and delete it")
        func everyPageCarriesTheEntries() throws {
            let files = try Tree.shared.files(in: ["Sources/Views"])
            let gone = try files.at("Sources/Views/Music/PlaylistCard.swift").replacing("MusicDownloadMenuItems(itemId:", with: "EmptyMenu(id:")
            Fence.wholeSet(files, offenders: [gone]) { files in
                StockDrift.findings(counts: Self.counts(of: ["DownloadMenuItems(itemId:", ".podcastEpisodeMenu("], in: files), stock: Self.menus)
            }
        }

        /// The album has no control of its own: its menu is the only place
        /// that ends a running download of it. The book's menu can pause
        /// too, a title's cannot cancel, so the order is the album's alone.
        @Test("the album's menu deletes what is stored, cancels what loads and offers the rest, on the cover too")
        func theAlbumMenuFollowsTheDownload() throws {
            let steps = ["isDeletableDownload(itemId: itemId)", "deleteDownload(itemId: itemId)",
                         "if case .downloading = downloadProgress.phase", "cancelDownload(itemId: itemId)",
                         "downloadByHand(item: detail"]
            let page = try Tree.shared.file("Sources/Views/Music/MusicAlbumView.swift")
            let endless = page.replacing("cancelDownload(", with: "look(")
            let bare = page.replacing(".contextMenu {", with: ".overlay {")
            Fence.eachFile([page], offenders: [endless, bare]) { file in
                let code = file.squeezed
                var found = code.contains(".contextMenu { AlbumDownloadMenuItems(itemId: item.id") ? [] : ["the cover has no such menu"]
                guard let menu = code.range(of: "struct AlbumDownloadMenuItems") else { return found + ["the menu is gone"] }
                var rest = code[menu.upperBound...]
                for step in steps {
                    guard let hit = rest.range(of: step) else {
                        found.append("not in its place: \(step)")
                        break
                    }
                    rest = rest[hit.upperBound...]
                }
                return found
            }
        }

        @Test("the corner of a card shows and cancels a download, it starts none")
        func theCardsCornerStartsNothing() throws {
            let card = try Tree.shared.file("Sources/Views/CardDownloadBadge.swift")
            let starts = [".startDownload(", ".downloadByHand(", ".download(item:"]
            Fence.eachFile([card], offenders: starts.map { card.appending("\ndownloads\($0) id)") }) { file in
                starts.filter { file.code.contains($0) }.map { "starts a download with \($0)" }
            }
        }

        /// A view woken by every step of a download it does not show, and a
        /// view that walks a folder while it is drawn, both cost frames.
        @Test("whoever observes the progress of a download reads it; no view measures a folder")
        func observersReadTheProgress() throws {
            let files = try Tree.shared.files(in: ["Sources/Views"]).filter {
                $0.code.contains("DownloadManager.progress.item(") || $0.code.contains("downloadSize(forItemId")
            }
            let idle = "struct B: View {\n    init(id: String) { _p = ObservedObject(wrappedValue: DownloadManager.progress.item(id)) }\n    var body: some View { Text(\"x\") }\n}"
            let walks = "Text(\"\\(downloads.downloadSize(forItemId: id))\")"
            Fence.eachFile(files, offenders: [idle, walks].map { TreeFile(path: "Sources/Views/X.swift", text: $0) }) { file in
                var findings = file.code.contains("downloadSize(forItemId") ? ["measures a folder while it is drawn"] : []
                let lines = file.code.components(separatedBy: "\n")
                for index in lines.indices where lines[index].contains("DownloadManager.progress.item(") {
                    let start = lines[...index].lastIndex { $0.firstMatch(of: #/^\s*(?:private |fileprivate )?struct \w+/#) != nil } ?? 0
                    var depth = 0
                    var body = ""
                    for line in lines[start...] {
                        depth += line.count { $0 == "{" } - line.count { $0 == "}" }
                        body += line + "\n"
                        if depth <= 0, body.contains("{") { break }
                    }
                    if !body.contains(".phase"), !body.contains("isDownloading(") {
                        findings.append("observes the progress and does not read it: \(lines[start].trimmingCharacters(in: .whitespaces))")
                    }
                }
                return findings
            }
        }

        /// The pages of downloads, in the app and in the car, take their
        /// rows from these three places, which order them by the one rule.
        @Test("every page of downloads takes its rows from the one order")
        func everyPageTakesTheOneOrder() throws {
            let places = [
                "DownloadKind.podcasts.ordered(": ["SharedRows.swift"],
                "DownloadKind.music.ordered(": ["SharedRows.swift"],
                "DownloadKind.audiobooks.ordered(": ["LibraryViewModel.swift"],
                "SharedRows.podcastDownloads(": ["CarPlaySceneDelegate.swift", "PodcastsView.swift"],
                "SharedRows.musicDownloads(": ["CarPlaySceneDelegate.swift", "MusicLibraryPages.swift"],
            ]
            let files = try Tree.shared.sources()
            let gone = try files.at("Sources/Views/PodcastsView.swift").replacing("SharedRows.podcastDownloads(", with: "ownRows(")
            Fence.wholeSet(files, offenders: [gone]) { files in
                places.sorted { $0.key < $1.key }.compactMap { call, expected in
                    let found = files.filter { $0.squeezed.contains(call) }.map(\.name).sorted()
                    return found == expected ? nil : "\(call) stands in \(found)"
                }
            }
        }

        // MARK: The held hand-over

        @Test("no log keeps a held hand-over of its own beside HandOverHold")
        func noLogKeepsAHoldOfItsOwn() throws {
            let files = try Tree.shared.sources()
            let own = TreeFile(path: "Sources/Storage/XLog.swift", text: "private var pendingOwner: (scope: String, previous: String?)?")
            let lost = try files.at("Sources/Storage/ListenHistory.swift").replacing("ShelfLogOwner<", with: "Shelf<")
            Fence.wholeSet(files, offenders: [own, lost]) { files in
                // The subscriptions note nothing while a hand-over waits: they keep only whom it is for.
                let holds = Set(files.filter {
                    $0.code.firstMatch(of: #/:\s*\(\s*scope:\s*String\s*,\s*previous:\s*String\?\s*\)/#) != nil
                }.map(\.name))
                let named: Set<String> = ["HandOverHold.swift", "PodcastSubscriptions.swift"]
                let copies = holds.subtracting(named).sorted().map { "\($0): a hold of its own" }
                    + named.subtracting(holds).sorted().map { "\($0): holds nothing any more" }
                let taking = Set(files.filter { $0.code.contains("HandOverHold<") || $0.code.contains("ShelfLogOwner<") }.map(\.name))
                let missing = ["PodcastListenLog.swift", "PlaybackNotices.swift", "ListenHistory.swift", "ShelfLogOwner.swift"].filter { !taking.contains($0) }
                return copies + missing.map { "\($0): does not take the one hold" }
            }
        }
    }
}
