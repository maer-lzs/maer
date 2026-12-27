// swift-tools-version: 6.2
// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import PackageDescription

/// The rules of `Sources/Models` built a second time, for the Mac and without
/// the app: the same files through a link, with the isolation the app target
/// builds them with. The module carries the app's name, so a test that moves
/// here keeps its `@testable import Maer`. The package lies outside the
/// folders the Xcode project synchronizes, so nothing of it reaches the app.
///
/// The files left out reach what the Mac or this package does not have. A
/// file leaves this list when its reach is gone, never by a copy of its code.
let reachesOutside = [
    // The audio session of iOS, and the two files that draw on its tap.
    "SoundTap.swift", "SoundSurface.swift", "SoundCurve.swift",
    // Intents of iOS 26 and WidgetKit, and the two files that use their types.
    "WidgetShared.swift", "ContinueBySource.swift", "ResumeLinkCheck.swift",
    // The rows of the database and the carriers of the statistics, and the
    // two files that work on a pot of theirs.
    "ListeningStats.swift", "ListeningStatsSync.swift", "EpisodeNameStats.swift", "FormerPots.swift",
    // The names of the signposts.
    "MetricGate.swift", "ReviewPromptRules.swift",
    // Types and functions of the layers above, each named in one place.
    "CatalogStockSurfaces.swift", "DerivedStores.swift", "FreeTwin.swift", "LibraryRowDiff.swift",
    "MediaDownloadOffer.swift", "PlaylistDestination.swift", "TestProcess.swift",
]

let package = Package(
    name: "rules",
    platforms: [.macOS(.v15)],
    targets: [
        .target(
            name: "Maer",
            exclude: reachesOutside.map { "Models/" + $0 },
            swiftSettings: [
                .defaultIsolation(MainActor.self),
                .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
                .enableUpcomingFeature("InferIsolatedConformances"),
                .enableUpcomingFeature("MemberImportVisibility"),
            ]
        ),
        // Without a default isolation, so the cases run side by side; a case
        // that needs the main actor says so.
        .testTarget(name: "RuleTests", dependencies: ["Maer"]),
    ],
    swiftLanguageModes: [.v6]
)
