// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import CoreGraphics
@testable import Maer

/// The wide playback bar carries each medium's full controls, and the speed
/// and sleep menus exist once, for the full player and the bar alike.
struct PlaybackBarControlsTests {

    @Test("the wide bar per medium in groups and in today's order, play at the far right")
    func eachMediumGetsItsControls() {
        #expect(PlaybackBarControls.wide(isLive: false, isMusic: false)
                == [[.titleBack, .skipBack, .skipForward, .titleForward], [.speed, .sleepTimer, .airPlay], [.play]])
        #expect(PlaybackBarControls.wide(isLive: false, isMusic: true)
                == [[.titleBack, .titleForward], [.queue, .airPlay], [.play]])
        #expect(PlaybackBarControls.wide(isLive: true, isMusic: false) == [[.airPlay], [.play]])
        for groups in [PlaybackBarControls.wide(isLive: false, isMusic: false),
                       PlaybackBarControls.wide(isLive: false, isMusic: true),
                       PlaybackBarControls.wide(isLive: true, isMusic: false)] {
            #expect(groups.last == [.play], "play leaves the right edge or shares its group")
        }
    }

    @Test("above a fold the title ends before it, all buttons stand to the right of it")
    func overAFoldTheButtonsStandRightOfIt() {
        // Open Duo across: fold 455.5 to 495.5, a bar from 8 to 859.
        #expect(PlaybackBarControls.titleWidth(barMinX: 8, barWidth: 851, fold: 455.5...495.5, leadingPadding: 12)
                == 435.5)
        // No fold, or a fold outside the bar: no limit.
        #expect(PlaybackBarControls.titleWidth(barMinX: 8, barWidth: 851, fold: nil, leadingPadding: 12) == nil)
        #expect(PlaybackBarControls.titleWidth(barMinX: 500, barWidth: 300, fold: 455.5...495.5, leadingPadding: 12) == nil)
    }

    @Test("the groups of the wide bar stand apart by more than the buttons of one group")
    func theBarSetsTheGroupsApart() {
        // The buttons of a group stand edge to edge.
        #expect(PlaybackBarControls.groupGap >= 12)
        #expect(PlaybackBarControls.wide(isLive: false, isMusic: false).count > 1, "there is nothing to set apart")
    }

    @Test("wide from a window of 600 pt")
    func wideFromSixHundred() {
        // Open Duo upright: a 669 window, the bar 649 wide.
        #expect(PlaybackBarControls.isWide(barWidth: 649))
        #expect(PlaybackBarControls.isWide(barWidth: 580))
        // Folded (466) and the half of a split (334): narrow.
        #expect(!PlaybackBarControls.isWide(barWidth: 446))
        #expect(!PlaybackBarControls.isWide(barWidth: 314))
    }

    @Test("the handle closes on tapping as on dragging, a drag over the image only from the threshold")
    func theHandleClosesOnATap() {
        // A tap on the handle: a pull that did not move.
        #expect(PlayerDismiss.closes(translation: .zero, predictedHeight: 0, threshold: 180, onHandle: true))
        #expect(PlayerDismiss.closes(translation: CGSize(width: 3, height: 4), predictedHeight: 4,
                                     threshold: 180, onHandle: true))
        // The same touch elsewhere does nothing; a small pull on the handle neither.
        #expect(!PlayerDismiss.closes(translation: .zero, predictedHeight: 0, threshold: 180, onHandle: false))
        #expect(!PlayerDismiss.closes(translation: CGSize(width: 0, height: 40), predictedHeight: 60,
                                      threshold: 180, onHandle: true))
        // A pull past the threshold or flung beyond twice it closes anywhere.
        #expect(PlayerDismiss.closes(translation: CGSize(width: 0, height: 200), predictedHeight: 220,
                                     threshold: 180, onHandle: false))
        #expect(PlayerDismiss.closes(translation: CGSize(width: 0, height: 90), predictedHeight: 400,
                                     threshold: 180, onHandle: false))
    }

    @Test("the handle stands only without the side column, whose own button closes the player")
    func theHandleStandsOnlyWithoutTheColumn() {
        #expect(PlayerGrabHandle.shows(besideColumn: false))
        #expect(!PlayerGrabHandle.shows(besideColumn: true), "two ways to close stand side by side")
    }
}
#endif
