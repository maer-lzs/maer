// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// A form the app writes in one place: a time, a duration, a hint's
    /// tone, a stack of marks. The table names the places of each form and
    /// how often it stands there; a new place, or one that left, is a finding.
    @Suite struct OneFormFenceTests {
        struct Form: Sendable, CustomTestStringConvertible {
            let name: String
            /// Read in the code with every whitespace as one space.
            let pattern: String
            /// What the fence must find when it stands anywhere else.
            let offender: String
            /// The files the rule holds for; empty for all that ship.
            var within = ""
            /// The places of the form; nil where the number says nothing.
            var places: [String: Int?] = [:]
            var testDescription: String { name }

            func findings(_ files: [TreeFile]) throws -> [String] {
                let expression = try NSRegularExpression(pattern: pattern)
                var found: [String: Int] = [:]
                for file in files {
                    let code = file.squeezed
                    let count = expression.numberOfMatches(in: code, range: NSRange(code.startIndex..., in: code))
                    if count > 0 { found[file.path] = count }
                }
                var broken = found.filter { places[$0.key] == nil }.map { "\($0.key) writes \(name) by hand, \($0.value) times" }
                for (path, count) in places {
                    guard let stands = found[path] else { broken.append("\(path) no longer writes \(name)"); continue }
                    if let count, count != stands { broken.append("\(path) writes \(name) \(stands) times, \(count) stand in the table") }
                }
                return broken.sorted()
            }
        }

        static let forms: [Form] = [
            // A form that is lost is a finding as well: a fixed number beside a
            // growing text, or a cell that changes its height while it scrolls.
            Form(name: "a measure that grows with the text", pattern: #"@ScaledMetric"#,
                 offender: "@ScaledMetric var width: CGFloat = 22",
                 places: ["Sources/Views/BookDetailScreen.swift": 4,
                          "Sources/Views/BookFeaturedCard.swift": 3,
                          "Sources/Views/BookGridComponents.swift": 1,
                          "Sources/Views/CardDownloadBadge.swift": 1,
                          "Sources/Views/CatalogDetailExtras.swift": 1,
                          "Sources/Views/CatalogSourcePage.swift": 1,
                          "Sources/Views/CategoryTile.swift": 1,
                          "Sources/Views/CoverCapsule.swift": 1,
                          "Sources/Views/DownloadRing.swift": 1,
                          "Sources/Views/FreeCatalogRows.swift": 1,
                          "Sources/Views/HomeView.swift": 1,
                          "Sources/Views/MediaTile.swift": 2,
                          "Sources/Views/Music/MusicBrowseViews.swift": 2,
                          "Sources/Views/Music/MusicView.swift": 3,
                          "Sources/Views/Music/PlaylistCard.swift": 3,
                          "Sources/Views/Music/PlaylistNameList.swift": 1,
                          "Sources/Views/Music/PopularityBars.swift": 4,
                          "Sources/Views/Podcasts/PodcastComponents.swift": 5,
                          "Sources/Views/Podcasts/PodcastEpisodeDetailView.swift": 1,
                          "Sources/Views/Podcasts/PodcastShowSettingsSheet.swift": 1,
                          "Sources/Views/Radio/RadioComponents.swift": 2,
                          "Sources/Views/RowLabelStyle.swift": 1,
                          "Sources/Views/RowsSettingsView.swift": 1,
                          "Sources/Views/SettingsView.swift": 1,
                          "Sources/Views/StatsView.swift": 1]),
            Form(name: "a line that keeps its room when its text is short", pattern: #"reservesSpace: true"#,
                 offender: "Text(title).lineLimit(2, reservesSpace: true)",
                 places: ["Sources/Views/BookGridComponents.swift": 3,
                          "Sources/Views/MediaRowContent.swift": 3,
                          "Sources/Views/MediaTile.swift": 3,
                          "Sources/Views/Music/MusicLibraryPages.swift": 2,
                          "Sources/Views/Music/MusicView.swift": 2,
                          "Sources/Views/Music/OwnListTile.swift": 2,
                          "Sources/Views/Podcasts/PodcastComponents.swift": 1,
                          "Sources/Views/Radio/RadioComponents.swift": 3,
                          "Sources/Views/SeriesStackCell.swift": 1]),
            Form(name: "a time as m:ss", pattern: #"String\(format: "%d:%02d|"%02d:%02d"|\.hourMinuteSecond|\.time\(pattern:"#,
                 offender: "String(format: \"%d:%02d\", 1, 2)",
                 places: ["Sources/Models/ClockText.swift": 2,
                          "Sources/Views/DriveModeView.swift": 1]),
            Form(name: "a duration with an hour or minute unit", pattern: #"\\\((?:[^()"\n]|\([^()"\n]*\))*\) (h|hr|min)(?![A-Za-z])"#,
                 offender: "Text(\"\\(m) min\")",
                 places: ["Sources/Models/DurationText.swift": 8]),
            Form(name: "a second type beside ChoiceStatement", pattern: #"VariantStatement"#,
                 offender: "struct VariantStatement {}"),
            Form(name: "a working line: a spinner before a sentence", pattern: #"ProgressView\(\)(\s*\.[A-Za-z]+\([^()]*(\([^()]*\))?[^()]*\))*\s*;?\s*(if [^{]*\{\s*)?Text\("#,
                 offender: "ProgressView().controlSize(.small) Text(\"Loading\")",
                 places: ["Sources/Views/WorkingLine.swift": 1,
                          "Sources/Views/PlayerView.swift": 1]),
            Form(name: "the table that decodes the entities of HTML", pattern: #""&lt;"(,|:) "<""#,
                 offender: "[\"&lt;\": \"<\"]",
                 places: ["Sources/Views/Podcasts/PodcastHelpers.swift": 1]),
            Form(name: "the pattern that removes tags", pattern: #""<\[\^>\]\+>""#,
                 offender: "text.replacingOccurrences(of: \"<[^>]+>\", with: \"\")",
                 places: ["Sources/Views/Podcasts/PodcastHelpers.swift": 1,
                          "Sources/Networking/APIClient.swift": 1]),
            Form(name: "the question before a playlist is deleted", pattern: #""Delete this playlist\?""#,
                 offender: "Text(\"Delete this playlist?\")",
                 places: ["Sources/Views/Music/PlaylistDeleteQuestion.swift": 1]),
            Form(name: "a stack of marks", pattern: #"CoverGlyphStack\(present:"#,
                 offender: "CoverGlyphStack(present: marks)",
                 places: ["Sources/Views/CoverGlyphStack.swift": 1]),
            Form(name: "the tone of the marks", pattern: #"\.white\.opacity\(0\.22\)"#,
                 offender: "Color.white.opacity(0.22)",
                 places: ["Sources/Views/CoverGlyphStack.swift": 1]),
            Form(name: "a settled, measured height", pattern: #"DetailCoverSide\.settled\("#,
                 offender: "DetailCoverSide.settled(kept, measured: $0)",
                 places: ["Sources/Views/PlayerView.swift": 1]),
            Form(name: "the height of the bottom bar, read by a page", pattern: #"bottomBarInset"#,
                 offender: "@Environment(\\.bottomBarInset) var inset",
                 places: ["Sources/Views/BottomBarInset.swift": nil,
                          "Sources/Views/LibraryView.swift": nil]),
            Form(name: "the states of a page in its head", pattern: #"DetailStates\("#,
                 offender: "DetailStates(favorite: true)",
                 places: ["Sources/Views/Music/MusicAlbumView.swift": 1]),
            Form(name: "the menu of a page", pattern: #"Image\(systemName: "ellipsis\.circle"\)"#,
                 offender: "Image(systemName: \"ellipsis.circle\")",
                 places: ["Sources/Views/DetailHeader.swift": 1]),
            Form(name: "the system's empty state", pattern: #"ContentUnavailableView"#,
                 offender: "ContentUnavailableView(\"x\", systemImage: \"y\")",
                 places: ["Sources/Views/EmptyStateView.swift": nil]),
            Form(name: "a hint in the one hint tone", pattern: #"HintTone\.color(?![A-Za-z0-9_])"#,
                 offender: "Text(\"x\").foregroundStyle(HintTone.color)",
                 places: ["Sources/Views/HintLine.swift": 1,
                          "Sources/Views/SyncHistoryView.swift": 1,
                          "Sources/Views/RowsSettingsView.swift": 2,
                          "Sources/Views/CatalogDetailExtras.swift": 1]),
            Form(name: "the value of the hint tone by hand", pattern: #"(?i)A35F00"#,
                 offender: "Color(hex: 0xa35f00)"),
            Form(name: "orange beside the hint line", pattern: #"\.orange(?![A-Za-z0-9_])"#,
                 offender: "flag ? .orange : .secondary", within: "Sources/Views/",
                 places: ["Sources/Views/Podcasts/ShowAccessRefusedBanner.swift": 2,
                          "Sources/Views/CoverGlyphStack.swift": 1,
                          "Sources/Views/AbsSessionStateBanner.swift": 2]),
            Form(name: "a tint of its own on the glass", pattern: #"\.regular\.tint\(|glassAccent|lightAccent:"#,
                 offender: ".glassEffect(.regular.tint(.red), in: shape)",
                 places: ["Sources/Views/FullPlayerOverlay.swift": 1]),
            Form(name: "the glass of the system", pattern: #"\.glassEffect\(\.regular, in: shape\)"#,
                 offender: "content.glassEffect(.regular, in: shape)",
                 places: ["Sources/Views/AdaptiveGlassBackground.swift": 3]),
            Form(name: "a second scroll of the full player", pattern: #"ScrollView"#,
                 offender: "ScrollView { controls }", within: "Sources/Views/PlayerView.swift"),
            Form(name: "a tile of the full page at a fixed width", pattern: #"width: 150[,)]"#,
                 offender: "AlbumCell(item: item, width: 150, x: y)", within: "Sources/Views/MixedMediaPage.swift"),
            Form(name: "the scroll bars", pattern: #"scrollIndicators\(|showsIndicators:"#,
                 offender: "ScrollView(.horizontal, showsIndicators: false) {}",
                 places: ["Sources/Views/AppearanceHost.swift": 1]),
            Form(name: "scroll bars the Mac may bring back", pattern: #"scrollIndicators\(\.hidden"#,
                 offender: ".scrollIndicators(.hidden)"),
            Form(name: "the skip interval in the full player", pattern: #"setSkipInterval|PlaybackSkip\.options|skipIntervalMenu"#,
                 offender: "viewModel.setSkipInterval(30)", within: "Sources/Views/PlayerView.swift"),
            Form(name: "the start page fetching an item", pattern: #"fetchItemDetail\("#,
                 offender: "provider.fetchItemDetail(itemId: a); provider.fetchItemDetail(itemId: b)", within: "Sources/Views/HomeView.swift",
                 places: ["Sources/Views/HomeView.swift": 1]),
            Form(name: "the series folded by the deck itself", pattern: #"baseSeriesName\("#,
                 offender: "LibraryViewModel.baseSeriesName(name)", within: "Sources/ViewModels/SearchDeck.swift"),
            Form(name: "the book page naming its entry past the detail", pattern: #"entry\.item\.(title|author)\b"#,
                 offender: "Text(entry.item.title)", within: "Sources/Views/BookDetailScreen.swift"),
            // `SpeedText` knows the decimal mark of the language.
            Form(name: "a speed", pattern: "×\"",
                 offender: "Text(\"\\(rate)×\")", places: ["Sources/Models/SpeedText.swift": 1]),
        ]

        @Test("a form with one place is written nowhere else", arguments: forms)
        func theFormStandsInItsPlace(form: Form) throws {
            let files = try Tree.shared.shipped().filter { $0.path.hasPrefix(form.within) }
            let planted = form.within.hasSuffix(".swift") ? form.within : form.within + "Sources/Planted.swift"
            var offenders = [TreeFile(path: planted, text: form.offender)]
            // A place that stands in the table and in no file any more.
            if let place = form.places.keys.sorted().first { offenders.append(TreeFile(path: place, text: "")) }
            try Fence.wholeSet(files, offenders: offenders) { try form.findings($0) }
        }

        @Test("the reader finds a duration once per unit and passes a time and a comment")
        func theReader() throws {
            let duration = try #require(Self.forms.first { $0.name.hasPrefix("a duration") })
            func count(_ text: String) throws -> Int {
                let code = TreeFile(path: "x.swift", text: text).squeezed
                return try NSRegularExpression(pattern: duration.pattern).numberOfMatches(in: code, range: NSRange(code.startIndex..., in: code))
            }
            #expect(try count(#"String(localized: "\(total / 60) h \(total % 60) min")"#) == 2)
            #expect(try count(#"Text("\(left) in chapter, ends \(time)")"#) == 0)
            #expect(try count(#"// "\(m) min""#) == 0)
        }
    }
}
