// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import TreeReader

extension SourceFences {
    /// The pages and tiles of the free catalogues.
    @Suite struct CatalogViewFormFenceTests {
        private static let names: Set<String> = ["DownloadRing.swift", "FreeAudiobooksPage.swift", "ArchiveMusicPages.swift",
                                                 "ShellacSection.swift", "MusopenViews.swift"]

        /// A number column of fixed width cuts its numbers at a large text
        /// size, a ring of fixed size stays small beside the text.
        @Test("no measure of a catalogue view is a fixed number of points")
        func measuresFollowTheTextSize() throws {
            let views = try Tree.shared.files(in: ["Sources/Views"]).filter { $0.name.hasPrefix("Catalog") || Self.names.contains($0.name) }
            #expect(views.count > Self.names.count, "the catalogue views were not found")
            Fence.eachFile(views, offenders: [TreeFile.planted("Text(number).frame(width: 34, alignment: .trailing)")]) { file in
                file.code.matches(of: #/\.frame\((?:width|height): \d{2,}/#).map { "a fixed measure: \($0.output)" }
            }
        }

        /// The views that ask a catalogue, or ask a switch before they load,
        /// and load by a way of their own, each with how it hears its switch.
        private static let withoutTheSharedLoad: [String: String] = [
            "ShellacSection": "a row: its tab draws it only while the source is on",
            "RadioView": "the shell hands the tab its switch, and the tab loads anew when that turns",
        ]

        private static func loadsBehindASwitch(_ view: ViewReader.Declaration) -> Bool {
            let text = TreeFile.planted(view.text).squeezed
            return text.contains(#/\b(?:JamendoLoader|MusopenLoader|ArchiveMusicLoader|CatalogPopularSource|CatalogShelfSource)\.(?:trove|shelves|shelfPage|readAll|areaPage|page|areaPopular|preview|musicPage)\(/#)
                || text.contains(#/guard [^{}]*(?:\.isAllowed\b|\bisAllowed\(|\bsourceIsOn\b|AppStorageKeys\.\w+Active\b)[^{}]*else \{ return/#)
        }

        /// The settings lie over an open page: a page that loads by a plain
        /// `.task` stays empty after its source is on again, and one that
        /// does not wait for its cancelled load never starts the next.
        @Test("every view that loads from a source with a switch loads through loads(whileOn:), or stands in the table with its reason")
        func everyPageHearsItsSwitch() throws {
            let views = try Tree.shared.files(in: ["Sources/Views"])
            let behind = views.flatMap { ViewReader.declarations(of: $0) }.filter(Self.loadsBehindASwitch)
            #expect(behind.count > Self.withoutTheSharedLoad.count, "the pages of the catalogues were not found")
            Fence.eachFile(views, offenders: [
                TreeFile.planted("struct NewPage: View {\n    var body: some View { list.task { await load() } }\n    func load() async { trove = await JamendoLoader.trove(limit: 9) }\n}"),
                TreeFile.planted("struct NewPage: View {\n    var body: some View { list.task { await load() } }\n    func load() async { guard source.isAllowed else { return } }\n}"),
            ]) { file in
                ViewReader.declarations(of: file)
                    .filter { Self.loadsBehindASwitch($0) && !$0.text.contains(".loads(whileOn:") && Self.withoutTheSharedLoad[$0.name] == nil }
                    .map { "\($0.name) does not hear that its source is on again" }
            }
            let own = Set(behind.filter { !$0.text.contains(".loads(whileOn:") }.map(\.name))
            let stale = Set(Self.withoutTheSharedLoad.keys).subtracting(own)
            #expect(stale.isEmpty, "the table names views that need no reason: \(stale.sorted())")
        }

        /// The views that load the detail of a title and draw no failure of
        /// it, each with what a failure does there.
        private static let withoutAFailurePage: [String: String] = [
            "Sources/Views/CatalogTrackCell.swift": "the tile keeps its placeholder and asks when it appears next",
            "Sources/Views/HomeView.swift": "the row leaves the title out, the log says why",
            "Sources/Views/PlayQueueView.swift": "the row stays the stub it was",
            "Sources/Views/Music/AddToPlaylistSheet.swift": "the release counts as not loaded",
            "Sources/Views/Podcasts/PodcastEpisodeDetailView.swift": "the page stands without chapters",
            "Sources/Views/Podcasts/PodcastHelpers.swift": "the automatic download, which takes episodes only",
        ]

        /// Only the page that asked knows the error. A page that draws a
        /// failure without this question promises a retry that cannot work.
        @Test("every view that loads the detail of a title asks whether its source is off, or stands in the table with its reason")
        func theProblemKnowsTheSwitch() throws {
            let asks: (TreeFile) -> Bool = { $0.code.contains("error is FreeCatalog.SourceSwitchedOff") }
            let loaders = try Tree.shared.files(in: ["Sources/Views"]).filter { $0.code.contains("fetchItemDetail(") }
            Fence.eachFile(loaders, offenders: [TreeFile.planted("detail = try await provider.fetchItemDetail(itemId: id)")]) { file in
                asks(file) || Self.withoutAFailurePage[file.path] != nil ? [] : ["loads a title and does not ask for the switch"]
            }
            let silent = Set(loaders.filter { !asks($0) }.map(\.path))
            let stale = Set(Self.withoutAFailurePage.keys).subtracting(silent)
            #expect(stale.isEmpty, "the table names views that load no title or ask for the switch: \(stale.sorted())")
        }
    }
}
