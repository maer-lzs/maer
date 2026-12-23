// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import TreeReader

extension SourceFences {
    /// No page shows an address as its host and its path: access in the path
    /// (`…/private/<id>`) would stand on the screen. A page shows a feed address
    /// through `shownFeedAddress`, and the pages with an address of a feed or a
    /// station through the one component that asks it.
    ///
    /// The limit: the fence reads one line at a time. A host and a path joined
    /// across lines, or through a name that holds one of them, pass it.
    @Suite struct HostPathFenceTests {
        private static let path = Pattern(#"\.path\b(?!Component|Extension)"#)

        @Test("no page shows an address as its host and its path")
        func noPageShowsHostAndPath() throws {
            try Fence.eachFile(Tree.shared.files(in: ["Sources/Views"]), offenders: [
                .planted("        return (url.host ?? \"\") + url.path"), .planted("Text(\"\\(url.host ?? \"\")\\(url.path)\")"),
            ], rule: Self.hostAndPath)
            for text in ["return PodcastIdentity.shownFeedAddress(url.host! + url.path)", "Text(url.host ?? \"\")",
                         "let name = url.host ?? url.pathComponents.last", "    // url.host + url.path was shown here"] {
                #expect(Self.hostAndPath(in: .planted(text)).isEmpty, "\(text)")
            }
        }

        static func hostAndPath(in file: TreeFile) -> [String] {
            guard file.code.contains(".host") else { return [] }
            return file.codeLines.map(String.init).filter {
                $0.contains(".host") && path.isFound(in: $0) && !$0.contains("shownFeedAddress(")
            }
        }

        /// A text that shows an address as it is, by the names the addresses of
        /// feeds and streams have.
        private static let bare = Pattern(#"\b(?:Text|Label)\((?:verbatim: )?(?:"\\\()?[A-Za-z_.?!]*\b(?:feedURL|streamURL|enclosureURL|rawFeed)\b"#)

        @Test("no page shows the address of a feed or a stream but through its shown form")
        func thePagesShowTheShownForm() throws {
            try Fence.eachFile(Tree.shared.files(in: ["Sources/Views"]), offenders: [
                .planted("Text(show.feedURL)"), .planted("Text(verbatim: station.streamURL)"), .planted("Label(entry.feedURL, systemImage: \"x\")"),
                .planted("Text(\"\\(show.feedURL)\")"),
            ]) { file in Self.bare.matches(in: file.squeezed).map { "an address as it is: \($0[0])" } }
            #expect(!Self.bare.isFound(in: "ShownAddressText(show.feedURL)"))
        }

        /// The two rules that make an address fit to be shown, and who asks.
        static let decisions = [
            OneDecision("PodcastIdentity.shownFeedAddress(", in: "Sources/Models/PodcastIdentity.swift", askedIn: [
                "Sources/Views/GPodderConflictResolutionView.swift": ["PodcastIdentity.shownFeedAddress(raw ?? feed)"],
                "Sources/Views/PlayerSourceNavigation.swift": ["PodcastIdentity.shownFeedAddress(feedURL)"],
                "Sources/Views/Radio/RadioComponents.swift": ["PodcastIdentity.shownFeedAddress(station.streamURL)"],
                "Sources/Views/ShownAddressText.swift": ["PodcastIdentity.shownFeedAddress(raw)"],
            ]),
            OneDecision("SyncHistory.redactedFeedLine(", in: "Sources/Models/SyncHistory.swift", askedIn: [
                "Sources/Views/SyncHistoryView.swift": ["SyncHistory.redactedFeedLine(feed)"],
            ]),
        ]

        @Test("the page component and the history ask the rule of the shown form")
        func theShownFormIsAsked() throws {
            let files = try Tree.shared.files(in: ["Sources/Views"]) + Tree.shared.files(Self.decisions.map(\.home))
            for decision in Self.decisions {
                let others = Set(Self.decisions.map(\.home)).subtracting([decision.home])
                try Fence.decision(decision, in: files.filter { !others.contains($0.path) })
            }
        }
    }
}
