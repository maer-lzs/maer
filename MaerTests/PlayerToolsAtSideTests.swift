// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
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

    @Test("the tools appear once: in the row or in the column, the timer likewise", .needsTheSources)
    func theToolsStandOnce() throws {
        let player = try source("Sources/Views/PlayerView.swift")
        // Without the column the tools stand in "…", with it in the column; the
        // source block is a line of its own above AirPlay, never a cell.
        #expect(player.contains("if toolsAtSide {\n                    if tools.contains(.source) { catalogSourceControl }\n                } else {\n                    if tools.contains(.source) { catalogSourceControl }\n                    airPlayControl"))
        #expect(player.contains("if !toolsAtSide {\n                moreMenu"), "the menu stands beside the column's tools")
        #expect(!player.contains("extrasItems"))
        // Without anything in it the row is absent, not an empty stack.
        #expect(player.contains("if !toolsAtSide || tools.contains(.source) {\n            VStack(spacing: 18) {"))
        #expect(player.components(separatedBy: "if !toolsAtSide {\n                SleepTimerMenu(").count - 1 == 1)
        // For music the queue is a button of the row, and with the tools at
        // the side it stands only in the column, never twice.
        #expect(player.contains("} else if !toolsAtSide {\n                    queueControl"), "the queue stands in the row and the column")
        #expect(player.components(separatedBy: "queueControl").count - 1 == 4,
                "the queue appears more often than in the row, the menu, the column and its declaration")
        // The tools carry no type size of their own; the row and the cell give it.
        #expect(!player.contains("}\n        .font(.footnote)\n        .accessibilityIdentifier(\"player-"))
    }

    @Test("the player splits at the fold the library names, and never opens by itself", .needsTheSources)
    func thePlayerDividesAtTheFoldAndNeverOpensItself() throws {
        let library = try source("Sources/Views/LibraryView.swift")
        // One fold for the pages, the player, the playback bar and the settings.
        #expect(library.components(separatedBy: ".environment(\\.foldLine, foldLine)").count - 1 == 4)
        #expect(library.components(separatedBy: "FoldLine(").count - 1 == 1)
        let player = try source("Sources/Views/PlayerView.swift")
        #expect(player.contains("if sideBySide, foldLine.fold != nil {\n                    FoldColumns { column in"))
        // Only a tap opens the player, on the playback bar or on the pill
        // of a conflict: no posture change, no binding, one writer.
        let opens = ProjectFileIntegrityTests.sourceTexts(in: ["Sources"]).reduce(0) {
            $0 + SyncContractFenceTests.stripped($1.1).components(separatedBy: "isShowingFullPlayer = true").count - 1
        }
        #expect(opens == 1)
        #expect(library.contains("private func openFullPlayer() {\n        withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) {\n            isShowingFullPlayer = true"))
        #expect(library.contains("onOpenPlayer: openFullPlayer,") && library.contains("onDecision: openFullPlayer)"),
                "a way to the player beside the bar and the conflict's pill")
        #expect(!library.contains("$isShowingFullPlayer") && !library.contains("isShowingFullPlayer.toggle"))
    }

    @Test("the background reaches every corner, the content stays in the free area", .needsTheSources)
    func theGroundFillsAndTheContentKeepsClear() throws {
        let player = try source("Sources/Views/PlayerView.swift")
        #expect(player.components(separatedBy: ".opacity(SheetCorners.opacity(dragProgress: dragProgress))\n                .ignoresSafeArea()").count - 1 == 1)
        #expect(player.contains(".opacity(max(0.0, Self.groundOpacity - Double(dragProgress) * Self.groundOpacity))\n                .ignoresSafeArea()"))
        // The sheet and its open corners fill with the one ground.
        #expect(player.components(separatedBy: "Self.ground(groundColor, blackAt: Self.groundBlack(dark: colorScheme == .dark))").count - 1 == 2)
        #expect(PlayerView.groundBlack(dark: true) == 1 && PlayerView.groundBlack(dark: false) == 0.9,
                "the light ground does not turn black a little higher")
        #expect(player.contains("private var groundColor: Color { colorScheme == .dark ? colorLoader.accent : Self.lifted(colorLoader.accent) }"),
                "the dark appearance does not keep the cover's own colour, or the light one is not lifted")
        #expect(player.contains(".padding(columnPlacement?.edge ?? [], columnPlacement?.strip ?? 0)"))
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

    @Test("the transport row yields in its spacing and never widens the column", .needsTheSources)
    func theTransportRowGivesWayInItsGaps() throws {
        let player = try source("Sources/Views/PlayerView.swift")
        #expect(player.contains("let gap = Spacer(minLength: 12).frame(maxWidth: maxGap)\n        return HStack(spacing: 0) {"))
        // Four gaps between the five controls.
        #expect(player.components(separatedBy: "\n            gap\n").count - 1 == 4)
        #expect(!player.contains("HStack(spacing: isAccessibilitySize ? 12 : 24)"),
                "fixed gaps widen a narrow column")
    }
}
#endif
