// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import CoreGraphics
import Testing
@testable import Maer

/// The notice pill on the smallest iPhone: 375 points wide, about 335 of them
/// for the pill.
@MainActor
struct NoticePillLinesTests {
    private static func height(_ sentence: String, width: CGFloat = 335) throws -> CGFloat {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let notices = PlaybackNotices(expirySeconds: 60, ablage: Ablage(directory: folder.url))
        notices.show(.openFailed(sentence, .server), title: nil)
        try #require(notices.shown != nil, "the precondition: the notice is shown")
        return DrawnSurface.size(ResumeMessageBanner(notices: notices), width: width).height
    }

    @Test("a sentence too long for one line stands on two, a short one on one, and none on three")
    func theLines() throws {
        let one = try Self.height("Not reachable")
        let two = try Self.height("Three songs could not be reached. Tap play to try again.")
        #expect(two > one + 12, "the sentence stands on one line and is cut: \(two) beside \(one)")
        let endless = try Self.height(String(repeating: "A sentence without an end. ", count: 20))
        #expect(endless <= two + 1, "the pill grows with its sentence: \(endless) beside \(two)")
    }

    /// The upright layout measured on the app image has 43 points below the
    /// controls: one line stands there, two stand above the controls.
    @Test("in the full player a pill of two lines goes where it has room")
    func thePlaceOfTwoLines() throws {
        let controls = CGRect(x: 16, y: 360, width: 370, height: 429)
        func top(_ height: CGFloat) -> CGFloat? {
            PlayerDismissZones.noticeSlot(controlsFrame: controls, container: CGSize(width: 402, height: 874),
                                          topInset: 62, bottomInset: 34, pillHeight: height)?.minY
        }
        let one = try Self.height("Not reachable")
        #expect(top(one) == 797)
        #expect(top(56) == 62)
    }
}
#endif
