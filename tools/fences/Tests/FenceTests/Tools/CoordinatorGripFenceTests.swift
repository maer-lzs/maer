// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import TreeReader

extension SourceFences {
    /// A view gets the player coordinator handed in; it does not reach for the
    /// session's.
    @Suite struct CoordinatorGripFenceTests {
        static let stock: [String: (count: Int, reason: String)] = [
            "LibraryView.swift": (1, "the root that creates the observed property"),
            "RootView.swift": (1, "the root that hands it to the sheet of the next steps"),
            "PlayingNow.swift": (1, "the named door of the rows to what plays here or over there; it reads the claim sync as well"),
            "PodcastPlayState.swift": (1, "`podcastSetPlayed`, the one place that draws the consequence of marking an episode played"),
        ]

        @Test("views get the coordinator handed in")
        func viewsGetTheCoordinatorHandedIn() throws {
            try Fence.stock(Tree.shared.files(in: ["Sources/Views"]), Self.stock.mapValues(\.count), offenders: [
                .planted("AppSession.shared.playerCoordinator.open(x)"),
                .planted("private static let session = AppSession.shared\nf(Self.session.playerCoordinator)"),
                .planted("AppSession.shared // why\n    .playerCoordinator"),
            ]) { SessionReads.count(of: ["playerCoordinator"], in: $0) }
            #expect(SessionReads.count(of: ["playerCoordinator"], in: .planted("PlayQueueSheet(playerCoordinator: coordinator)")) == 0)
        }
    }
}
