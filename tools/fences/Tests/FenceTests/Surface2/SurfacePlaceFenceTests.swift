// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What the surfaces build at one place stands at that place only: each
    /// passage with the files that hold it. One more is a second way.
    @Suite struct SurfacePlaceFenceTests {
        struct Passage: Sendable {
            let text: String
            var places: [String: Int] = [:]
            /// The one file asked; nil asks all of the shipped code.
            var only: String?
            let otherwise: String
        }

        private static let library = "Sources/Views/LibraryView.swift"
        private static let continueWidget = "LiveActivityWidget/ContinueListeningWidget.swift"
        private static let upNextWidget = "LiveActivityWidget/PodcastUpNextWidget.swift"
        /// The three source forms, each once.
        private static let forms = Dictionary(uniqueKeysWithValues: ["GPodderSettingsView", "JellyfinSourceView", "SubsonicSourceView"]
            .map { ("Sources/Views/\($0).swift", 1) })

        static let ownPlaces: [Passage] = [
            // The title of the tab roots: the older modifier wins over the
            // newer one and lays the title in a row of its own.
            Passage(text: ".toolbarTitleDisplayMode(.inlineLarge)", places: [library: 1], otherwise: "the title leaves the height of the gear"),
            Passage(text: "toolbarTitleDisplayMode(", places: [library: 1], otherwise: "a second title mode at the tab roots"),
            Passage(text: "navigationBarTitleDisplayMode(", only: library, otherwise: "the older modifier lays the title in a row of its own"),
            // One way for one thing.
            Passage(text: "Label(\"Play\", systemImage: \"play.fill\")",
                    places: ["Sources/Views/BookGridComponents.swift": 1, "Sources/Views/CatalogItemTile.swift": 1,
                             "Sources/Views/Music/MusicLibraryPages.swift": 1, "Sources/Views/Music/MusicView.swift": 2,
                             "Sources/Views/Music/ShellacSection.swift": 1, "Sources/Views/Podcasts/PodcastHelpers.swift": 1,
                             "Sources/Views/Radio/RadioComponents.swift": 1],
                    otherwise: "a catalog tile builds its own menu"),
            Passage(text: "RadioStationCard(",
                    places: ["Sources/Views/HomeView.swift": 1, "Sources/Views/MixedMediaPage.swift": 1,
                             "Sources/Views/Radio/RadioComponents.swift": 1],
                    otherwise: "a station card is built beside the row"),
            Passage(text: "parts.append(String(localized: \"Played\"))", places: ["Sources/Models/EpisodeMetaLine.swift": 1],
                    otherwise: "an episode's line is built beside the one rule"),
            Passage(text: "Show All (", places: ["Sources/Views/Podcasts/PodcastShowView.swift": 1, "Sources/Views/SearchScreen.swift": 1],
                    otherwise: "a shelf expands in place instead of leading to its page"),
            Passage(text: "HStack { ProgressView(); Text(", otherwise: "a working line is built beside the one"),
            Passage(text: "extractItunesImage", otherwise: "a second reader of a feed's image"),
            Passage(text: "topPodcasts(genreId:",
                    places: ["Sources/Providers/PodcastDirectory.swift": 2, "Sources/Providers/PodcastRecommendationsStore.swift": 1,
                             "Sources/ViewModels/CatalogChartPool.swift": 1, "Sources/ViewModels/SearchDoor.swift": 1],
                    otherwise: "a chart pool is asked beside the one rule"),
            // The source forms.
            Passage(text: "SourceConnectionTest.run(", places: forms, otherwise: "a form tests its connection by itself"),
            Passage(text: "SourceStatusFooter(", places: forms, otherwise: "a form ends on a footer of its own"),
            Passage(text: ".tellsSourceStatus(isWorking: isTesting", places: forms, otherwise: "a form leaves its outcome unspoken and out of sight"),
            Passage(text: "KnownServers.remember(",
                    places: ["Sources/Networking/MaerSyncSignIn.swift": 1, "Sources/Networking/UserChoiceCloudSync.swift": 2,
                             "Sources/ViewModels/AuthViewModel.swift": 1, "Sources/ViewModels/SourceConnectionTest.swift": 2,
                             "Sources/Views/JellyfinSourceView.swift": 1, "Sources/ViewModels/PinchflatConnect.swift": 1],
                    otherwise: "a form remembers its field instead of the address that was tested"),
            // An access that cannot be read is not an absent one.
            Passage(text: "MaerSyncAccess.stored() != nil", otherwise: "an unreadable access reads as none"),
            Passage(text: "MaerSyncAccess.stored() == nil", otherwise: "an unreadable access reads as none"),
            // An address on the screen comes from the component that leaves
            // out its access.
            Passage(text: "Text(PodcastIdentity.shownFeedAddress(", otherwise: "an address is shortened beside the component"),
            Passage(text: "activeTintColor:",
                    otherwise: "a surface gives the AirPlay mark a second colour while a route is in use"),
            // The widgets build each of their parts once.
            Passage(text: "ProgressView(value:", places: [continueWidget: 1], only: continueWidget, otherwise: "the bar is built more than once"),
            Passage(text: "Button(intent: ResumeListeningIntent", places: [continueWidget: 1], otherwise: "the button is built more than once"),
            Passage(text: "JSONDecoder().decode(", places: ["Sources/Models/WidgetShared.swift": 1], only: "Sources/Models/WidgetShared.swift",
                    otherwise: "a file of the app group is decoded at a second place, with a handling of its own"),
            Passage(text: "WidgetCovers.images(", places: [continueWidget: 1, upNextWidget: 1], otherwise: "a widget reads its covers itself"),
            Passage(text: "url(named:",
                    places: ["LiveActivityWidget/WidgetParts.swift": 1, "Sources/Models/WidgetShared.swift": 1,
                             "Sources/Providers/WidgetCoverWriter.swift": 2],
                    otherwise: "a widget reads its covers itself"),
            Passage(text: "WidgetCoverTile(", places: [continueWidget: 1, upNextWidget: 1], otherwise: "a widget draws its own cover field"),
            Passage(text: "WidgetEmptyFace(", places: [continueWidget: 1, upNextWidget: 1], otherwise: "a widget draws its own empty face"),
            // A name of the harness outside its own file goes through the
            // table of the store pictures.
            Passage(text: "\"Seed ", places: ["Sources/Views/Radio/RadioView.swift": 3], only: "Sources/Views/Radio/RadioView.swift",
                    otherwise: "a harness name without its store name"),
            Passage(text: "UITestSeed.shown(\"Seed ", places: ["Sources/Views/Radio/RadioView.swift": 3],
                    otherwise: "a harness name without its store name"),
        ]

        /// The offenders are made from the row: the passage at one more place,
        /// and gone from the first of its own.
        @Test("each part of the surfaces is built at its own place", arguments: (ownPlaces + wires).indices)
        func everyPassageHasItsPlaces(index: Int) throws {
            let passage = (Self.ownPlaces + Self.wires)[index]
            let files = try passage.only.map { [try Tree.shared.file($0)] } ?? Tree.shared.shipped()
            var offenders: [TreeFile] = [
                passage.only == nil ? .planted("let planted = 0\n" + passage.text + "next") : files[0].appending("\n" + passage.text + "next"),
            ]
            if let own = passage.places.keys.min() {
                let file = try files.at(own)
                offenders.append(TreeFile(path: own, text: file.squeezed.replacingOccurrences(of: passage.text, with: " ")))
            }
            var known: [ObjectIdentifier: Int] = [:]
            Fence.wholeSet(files, offenders: offenders) { files in
                var counts: [String: Int] = [:]
                for file in files {
                    let count = known[ObjectIdentifier(file)] ?? passages(passage.text, in: [file])[file.path] ?? 0
                    known[ObjectIdentifier(file)] = count
                    if count > 0 { counts[file.path] = count }
                }
                return StockDrift.findings(counts: counts, stock: passage.places).map { "\(passage.otherwise): \($0)" }
            }
        }

        @Test("a harness name stands in no other file of the app")
        func noHarnessNameElsewhere() throws {
            let own = ["Sources/UITestSeed.swift", "Sources/Views/Radio/RadioView.swift"]
            let files = try Tree.shared.sources().filter { !own.contains($0.path) }
            Fence.eachFile(files, offenders: [
                TreeFile(path: "Sources/Views/X.swift", text: "Text(\"Seed Region\")"),
                TreeFile(path: "Sources/Views/X.swift", text: "let title = \"Filler Book 9\""),
            ]) { file in
                ["\"Seed ", "\"Filler "].filter { file.code.contains($0) }.map { "a harness name: \($0)" }
            }
        }
    }

    /// A line of the source navigation names its target by `logged`, which
    /// leaves out the access of a feed address.
    @Suite struct SourceTargetLogFenceTests {
        @Test("every line that names a target writes its logged form")
        func theLinesNameNoAddress() throws {
            let player = try Tree.shared.file("Sources/Views/PlayerView.swift")
            Fence.wholeSet(try Tree.shared.sources(), offenders: [
                player.replacing("PLAYERSOURCE tap target=\\(target.logged, privacy: .public)", with: "PLAYERSOURCE tap target=\\(String(describing: target), privacy: .public)"),
                TreeFile(path: "Sources/Views/X.swift", text: "logger.notice(\"PLAYERSOURCE opens target=\\(feedURL)\")"),
            ]) { files in
                let lines: [(path: String, line: Substring)] = files.flatMap { file in
                    file.codeLines.filter { $0.contains("PLAYERSOURCE") && $0.contains("target=") }
                        .map { (path: file.path, line: $0) }
                }
                return (lines.count < 2 ? ["the lines of the navigation were not found: \(lines.count)"] : [])
                    + lines.filter { !$0.line.contains("target=\\(target.logged") }.map { "\($0.path): \($0.line)" }
            }
        }
    }

    /// The harness's seeded progress is what a server would send: a moment
    /// in milliseconds and a position, and the detail carries the same.
    @Suite struct SeededProgressFenceTests {
        @Test("every seeded progress has its moment through msAgo and its position, and the detail carries it")
        func everyProgressIsComplete() throws {
            let seed = try Tree.shared.file("Sources/UITestSeed.swift")
            Fence.eachFile([seed], offenders: [
                seed.replacing("lastUpdate: msAgo(3600),", with: "lastUpdate: 1_784_541_600,"),
                seed.replacing("currentTime: 0.6 * fullBookDuration", with: ""),
                seed.replacing("contentUrl: seedBookAudioURL", with: "contentUrl: \"\""),
                seed.replacing("userMediaProgress: entry.progress.map { progress in", with: "userMediaProgress: nil"),
            ]) { file in
                // Each call ends with `))`, its own and the entry's; a single
                // `)` closes `msAgo(…)` inside it.
                let calls = file.squeezed.components(separatedBy: "BookProgress(").dropFirst()
                    .map { $0.components(separatedBy: "))").first ?? "" }
                var found = calls.count == 4 ? [] : ["\(calls.count) seeded progresses, not 4"]
                for call in calls where !call.contains("lastUpdate: msAgo(") || !call.contains("currentTime: ") {
                    found.append("a seeded progress without its moment or its position: \(call)")
                }
                // Every seeded book has a track as long as itself, so a
                // position lands.
                for part in ["contentUrl: seedBookAudioURL", "userMediaProgress: entry.progress.map { progress in"]
                where !file.squeezed.contains(part) {
                    found.append("gone: \(part)")
                }
                return found
            }
        }
    }
}

extension TextGate {
    @Suite struct FoldTitleFenceTests {
        private static let page = "Sources/Views/Podcasts/PodcastSubscriptionFoldSection.swift"
        private static let catalog = "Sources/Localizable.xcstrings"
        private static let titles: [String: [String: String]] = [
            "Show premium feeds in the subscription list": [
                "de": "Premium-Feeds in der Aboliste zeigen", "fr": "Afficher les flux premium dans la liste des abonnements"],
            "Show Pinchflat feeds in the subscription list": [
                "de": "Pinchflat-Feeds in der Aboliste zeigen", "fr": "Afficher les flux Pinchflat dans la liste des abonnements"],
        ]
        /// Titles that name the feeds by comparison, not by their place.
        private static let otherTitles = "like other feeds"

        @Test("the two switches of the subscription list carry their titles in three languages, and no other")
        func theFoldTitles() throws {
            let files = try Tree.shared.files([Self.page, Self.catalog])
            let page = try files.at(Self.page), catalog = try files.at(Self.catalog)
            try Fence.wholeSet(files, offenders: [
                page.replacing("Label(\"Show premium feeds in the subscription list\"", with: "Label(\"Show premium feeds like other feeds\""),
                catalog.replacing("Premium-Feeds in der Aboliste zeigen", with: "Premium-Feeds wie andere Feeds zeigen"),
                page.appending("\nText(\"Pinchflat \(Self.otherTitles)\")"),
                catalog.replacing("\"Show Pinchflat feeds in the subscription list\"", with: "\"Pinchflat \(Self.otherTitles)\""),
            ]) { files in
                let code = try files.at(Self.page).squeezed
                let values = try StringCatalog.values(of: try files.at(Self.catalog))
                var found = Self.titles.keys.filter { !code.contains("Label(\"\($0)\"") }.map { "the page has no switch \($0)" }
                if code.contains(Self.otherTitles) { found.append("the page has a title \(Self.otherTitles)") }
                if values.contains(where: { $0.key.hasSuffix(Self.otherTitles) }) { found.append("the catalog has a title \(Self.otherTitles)") }
                for (key, wanted) in Self.titles {
                    for (language, text) in wanted
                    where !values.contains(where: { $0.key == key && $0.language == language && $0.text == text }) {
                        found.append("\(language): \(key) does not read \(text)")
                    }
                }
                return found.sorted()
            }
        }
    }

    @Suite struct SoundBoostPageFenceTests {
        private static let core = "Sources/Models/SoundCore.swift"
        private static let pages = ["docs/features.md": "volume boost of up to", "docs/features.de.md": "Verstärkung bis"]

        @Test("both feature pages name the boost the limit gives")
        func thePagesNameTheBoost() throws {
            let files = try Tree.shared.files([Self.core] + Self.pages.keys.sorted())
            let core = try files.at(Self.core), english = try files.at("docs/features.md")
            try Fence.wholeSet(files, offenders: [
                core.replacing("static let gainLimit: Double = 2.0", with: "static let gainLimit: Double = 4.0"),
                english.replacing("volume boost of up to 6 dB", with: "volume boost of up to 10 dB"),
            ]) { files in
                let declared = try files.at(Self.core).code.components(separatedBy: "static let gainLimit: Double = ")
                guard declared.count == 2, let limit = Double(declared[1].prefix { $0.isNumber || $0 == "." }) else {
                    return ["the limit was not read"]
                }
                let level = "\(Int((20 * log10(limit)).rounded())) dB"
                return try Self.pages.sorted { $0.key < $1.key }.flatMap { path, words in
                    let text = try files.at(path).text
                    return (text.contains("\(words) \(level)") ? [] : ["\(path) does not name \(words) \(level)"])
                        + (text.contains("10 dB") ? ["\(path) names 10 dB"] : [])
                }
            }
        }
    }
}
