// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The decisions of the small surfaces each fall in one function, which a
    /// test of the app runs; here stands who asks it.
    @Suite struct FormDecisionFenceTests {
        static let decisions = [
            OneDecision("SyncHistory.heading(", in: "Sources/Models/SyncHistory.swift", askedIn: [
                "Sources/Views/SyncHistoryView.swift": ["SyncHistory.heading(of: entry, service: serviceLabel(entry.service))"],
            ]),
            OneDecision("SyncHistory.progressSourceName(", in: "Sources/Models/SyncHistory.swift", askedIn: [
                "Sources/Networking/SyncQueue.swift": ["SyncHistory.progressSourceName(key: key, musicName: musicNames[key])"],
            ]),
            OneDecision("vm.refresh(", in: "Sources/Views/Music/MusicViewModel.swift", askedIn: [
                "Sources/Views/Music/MusicView.swift": ["vm.refresh(renewing: { item in if let url = router.coverURL(item.id) { Artwork.invalidate(url) } })"],
            ]),
            OneDecision("PodcastFeedAuth.refusal(", in: "Sources/Networking/PodcastFeedAuth.swift", askedIn: [
                "Sources/Views/PodcastSourceView.swift": ["PodcastFeedAuth.refusal(storing: feedKey, user: SourcePageWrite.typed(user), password: password)"],
            ]),
            OneDecision("LocalAddress.export(", in: "Sources/Views/LocalAddress.swift", askedIn: [
                "Sources/Views/PodcastSourceView.swift": ["LocalAddress.export(doc)"],
            ]),
        ]

        @Test("each decision falls in its one function, and each surface asks it", arguments: decisions.indices)
        func theDecision(index: Int) throws { try Fence.decision(Self.decisions[index], in: Tree.shared.sources()) }

        /// A tile and a page of lists name the place of a list on it.
        private static let capsule = Pattern(#"if let \w+ = source\.placeCapsule \{ OriginCapsule\("#)

        @Test("the page of the playlists draws the capsule of a list")
        func thePageDrawsTheCapsule() throws {
            let file = try Tree.shared.file("Sources/Views/Music/MusicBrowseViews.swift")
            Fence.eachFile([file], offenders: [file.replacing("if let capsule = source.placeCapsule {", with: "if false {")]) {
                Self.capsule.isFound(in: $0.squeezed) ? [] : ["a list of its own stands without its capsule"]
            }
        }
    }
}
