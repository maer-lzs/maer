// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import WidgetKit
@testable import Maer

/// The Continue Listening widget draws its cover to every edge in both
/// home sizes while it shows its one title: the cover is the widget's
/// background, the text stands over it. The rows of the large and medium
/// widget and the two lock screen families go without, since the lock
/// screen draws in one tone. The widget target has no test host, so its
/// decisions lie in the shared rules, and these cases ask them.
struct ContinueListeningWidgetFenceTests {

    @Test("the one title carries its cover to the edge in both home sizes; rows and the lock screen go without",
          arguments: [WidgetFamily.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular])
    func theCoverReachesEveryEdge(family: WidgetFamily) {
        let onTheLockScreen = [WidgetFamily.accessoryRectangular, .accessoryCircular].contains(family)
        #expect(ContinueGround.of(family, face: .oneTitle) == (onTheLockScreen ? .clear : .cover))
        for face in [ContinueFace.rows, .nothingYet] {
            #expect(ContinueGround.of(family, face: face) == (onTheLockScreen ? .clear : .system))
        }
    }

    @Test("the rows share the whole height under the heading, the cover grows square with the row up to its limit")
    func theRowsShareTheWholeHeight() {
        #expect(WidgetRows.rowHeight(available: 300, rows: 4, spacing: 12) == 66)
        #expect(WidgetRows.rowHeight(available: 120, rows: 1, spacing: 8) == 120)
        #expect(WidgetRows.rowHeight(available: 100, rows: 0, spacing: 8) == 0)
        func side(_ height: CGFloat, large: Bool, covers: Bool = true, accessibility: Bool = false) -> CGFloat? {
            WidgetRows.rowCoverSide(rowHeight: height, isLarge: large, covers: covers, accessibilitySize: accessibility)
        }
        #expect(side(66, large: true) == 66 && side(66, large: false) == 66)
        #expect(side(300, large: true) == 140 && side(120, large: false) == 96, "a single row's title loses its room")
        #expect(side(66, large: false, covers: false) == nil, "beside the playing title a row carries its cover")
        #expect(side(66, large: true, accessibility: true) == nil)
    }

    private static func row(_ id: String, _ source: WidgetSource, at playedAt: Double) -> WidgetSourceRow {
        WidgetSourceRow(source: source, itemId: id, title: id, subtitle: nil, fraction: 0.5, remainingText: nil,
                        isLive: false, kindSymbol: "book", cover: nil, playedAt: playedAt)
    }

    @Test("medium during playback: the playing title on the left, the rows without it on the right; otherwise the full width")
    func theMediumSplitsWhilePlaying() {
        let rows = [Self.row("playing", .audiobooks, at: 3), Self.row("episode", .podcasts, at: 2),
                    Self.row("album", .music, at: 1)]
        let beside = WidgetRows.besidePlaying(rows, playing: "playing", layout: .mediumRecent, accessibilitySize: false)
        #expect(beside.map(\.itemId) == ["episode", "album"], "the right half: \(beside.map(\.itemId))")
        #expect(WidgetRows.splitsWhilePlaying(isMedium: true, isPlaying: true, accessibilitySize: false, besideCount: 2))
        #expect(!WidgetRows.splitsWhilePlaying(isMedium: true, isPlaying: false, accessibilitySize: false, besideCount: 2),
                "without playback the rows keep the whole width")
        #expect(!WidgetRows.splitsWhilePlaying(isMedium: false, isPlaying: true, accessibilitySize: false, besideCount: 2))
        #expect(!WidgetRows.splitsWhilePlaying(isMedium: true, isPlaying: true, accessibilitySize: true, besideCount: 2))
        #expect(!WidgetRows.splitsWhilePlaying(isMedium: true, isPlaying: true, accessibilitySize: false, besideCount: 0),
                "nothing beside the title: the one face")
    }
}
#endif
