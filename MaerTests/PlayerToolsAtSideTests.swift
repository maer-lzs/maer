// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
import UIKit
@testable import Maer

/// With the tabs at the side the full player stands its own side column,
/// where the library's stands and from the same two parts: its glyph tools
/// and the sleep timer in the capsule, AirPlay as the round button at its
/// foot. Its content keeps to the free area, its ground reaches every
/// corner, its dismiss zones leave the column's strip free. Everywhere else
/// the player stays as it was.
struct PlayerToolsAtSideTests {
    private func source(_ path: String) throws -> String {
        SyncContractFenceTests.stripped(
            try String(contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8))
    }

    @Test("with a side bar, the player builds its column from the two components, without its own stack", .needsTheSources)
    func besideTheColumnThePlayerStandsItsOwn() throws {
        let library = try source("Sources/Views/LibraryView.swift")
        #expect(library.contains(".environment(\\.playerToolsAtSide, tabBarPlacement.isSide)"))
        #expect(library.contains(".environment(\\.sideColumnPlacement,\n                                 tabBarPlacement.isSide ? sideColumnPlacement(strip: sideStripWidth) : nil)"))
        // Both columns stand by the one placement.
        #expect(library.components(separatedBy: ".placedInSideColumn(").count - 1 == 1)
        let player = try source("Sources/Views/PlayerView.swift")
        #expect(player.components(separatedBy: ".placedInSideColumn(").count - 1 == 1)
        #expect(player.contains("SideCapsule {\n                Group {\n                    glyphTools\n                    SleepTimerMenu(viewModel: viewModel, columnCell: true)"))
        #expect(player.contains("SideRound {\n                AirPlayButton("))
        #expect(!player.contains("ToolbarItemGroup"), "the system's bar is back in the player")
        let overlay = try source("Sources/Views/FullPlayerOverlay.swift")
        #expect(!overlay.contains("NavigationStack"), "the player stands in a stack of its own again")
        #expect(overlay.contains(".padding(columnPlacement?.edge ?? [], columnPlacement?.strip ?? 0)"),
                "the dismiss zones take the column's taps")
    }

    /// The buttons of the second row beside the column are `PlayerRowTests`'.
    @Test("under the rows stand the source line and AirPlay; beside the column AirPlay is gone, and without a source the line is absent")
    func theFootLine() {
        #expect(PlayerParts.foot(toolsAtSide: false, hasSource: true) == [.source, .airPlay])
        #expect(PlayerParts.foot(toolsAtSide: false, hasSource: false) == [.airPlay])
        #expect(PlayerParts.foot(toolsAtSide: true, hasSource: true) == [.source])
        #expect(PlayerParts.foot(toolsAtSide: true, hasSource: false).isEmpty, "an empty line takes its spacing from the cover")
    }

    @Test("the ground keeps the cover's colour in the dark, is lifted in the light and turns black a little higher there, and fades with the pull")
    @MainActor
    func theGroundFillsAndTheContentKeepsClear() {
        let cover = Color(red: 0.2, green: 0.1, blue: 0.1)
        func shown(dark: Bool) -> [Double] { PlayerView.components(UIColor(PlayerView.groundColour(cover, dark: dark))) }
        let own = PlayerView.components(UIColor(cover))
        #expect(shown(dark: true) == own, "the dark appearance changed the cover's colour")
        #expect(shown(dark: false) == PlayerView.components(UIColor(PlayerView.lifted(cover))))
        #expect(shown(dark: false) != own, "the light appearance does not lift the colour")
        #expect(PlayerView.groundBlack(dark: true) == 1 && PlayerView.groundBlack(dark: false) == 0.9,
                "the light ground does not turn black a little higher")
        #expect(PlayerView.groundFade(dragProgress: 0) == PlayerView.groundOpacity)
        #expect(PlayerView.groundFade(dragProgress: 1) == 0 && PlayerView.groundFade(dragProgress: 1.5) == 0)
        #expect(PlayerView.groundFade(dragProgress: 0.5) < PlayerView.groundOpacity)
    }

    @Test("at the top of the column a round button closes the player through the one function", .needsTheSources)
    func theColumnClosesThePlayer() throws {
        let player = try source("Sources/Views/PlayerView.swift")
        #expect(player.contains("VStack(spacing: SideColumnStyle.gap) {\n            SideRoundButton(systemImage: \"xmark\", label: \"Close\") { closePlayer() }"))
        let overlay = try source("Sources/Views/FullPlayerOverlay.swift")
        #expect(overlay.contains(".environment(\\.closePlayer, KeyedAction(key: \"player.overlay\") { _ in slideOutAndDismiss() })"))
    }

    @Test("the settings close beside the column through the same button, without a column through Done", .needsTheSources)
    func theSettingsCloseFromTheColumn() throws {
        let settings = try source("Sources/Views/SettingsView.swift")
        #expect(settings.contains("VStack {\n                        SideRoundButton(systemImage: \"xmark\", label: \"Close\") { dismiss() }"))
        #expect(settings.contains("if !sectionsAtSide {\n                ToolbarItem(placement: .confirmationAction) {\n                    Button(\"Done\") { dismiss() }"))
    }

    /// Five controls of 44 points and the four gaps of the transport row,
    /// laid out in a column of the given width.
    @MainActor
    private func rowWidth(in column: CGFloat, tight: Bool) -> CGFloat {
        let row = HStack(spacing: 0) {
            ForEach(0..<5, id: \.self) { index in
                if index > 0 { PlayerView.transportGap(tight: tight) }
                Color.clear.frame(width: 44, height: 44)
            }
        }
        return UIHostingController(rootView: row).sizeThatFits(in: CGSize(width: column, height: 200)).width
    }

    @Test("the transport row yields in its spacing and never widens the column")
    @MainActor
    func theTransportRowGivesWayInItsGaps() {
        #expect(abs(rowWidth(in: 600, tight: false) - (220 + 4 * 24)) < 1, "the gaps are not 24 where there is room")
        #expect(rowWidth(in: 280, tight: false) <= 281, "fixed gaps widen a narrow column")
        #expect(abs(rowWidth(in: 600, tight: true) - (220 + 4 * 12)) < 1, "the gaps do not shrink at the accessibility sizes")
    }
}
#endif
