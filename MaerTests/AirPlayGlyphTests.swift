// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVKit
import SwiftUI
import Testing
import UIKit
@testable import Maer

/// The AirPlay mark of the mini player wears the bar's own foreground, as
/// the pause beside it does: SwiftUI draws it, so the glass under the bar
/// adapts it; the system's route picker lies over it unseen and takes the
/// tap. It keeps no colour of its own for a route in use: the accent of an
/// active route is nearly lost on dark glass.
@MainActor
struct AirPlayGlyphTests {
    private static let size = CGSize(width: 44, height: 48)

    @Test("the picker lies over the whole mark and draws nothing, with and without a route in use")
    func thePickerIsUnseen() async throws {
        let mark = MiniPlayerBar.airPlayMark(glyph: .title2, height: Self.size.height)
        try await DrawnSurface.inWindow(mark, size: Self.size) { window in
            await eventually("the picker stands in the window") {
                window.layoutIfNeeded()
                return !DrawnSurface.views(AVRoutePickerView.self, in: window).isEmpty
            }
            let picker = try #require(DrawnSurface.views(AVRoutePickerView.self, in: window).first)
            #expect(picker.tintColor.cgColor.alpha == 0, "the picker draws the mark in a colour of its own")
            #expect(picker.activeTintColor?.cgColor.alpha == 0, "a route in use shows in a colour of its own")
            // The system may lay it out a little taller than the mark.
            #expect(picker.bounds.width >= Self.size.width && picker.bounds.height >= Self.size.height, "the tap misses the picker: \(picker.bounds.size)")
        }
    }

    @Test("the mark is drawn in the primary colour of the appearance", arguments: [UIUserInterfaceStyle.light, .dark])
    func theMarkWearsTheForeground(style: UIUserInterfaceStyle) async throws {
        // The window is as small as the mark: the safe area of the screen
        // would push the mark out of it.
        let mark = MiniPlayerBar.airPlayMark(glyph: .title2, height: Self.size.height).ignoresSafeArea()
        try await DrawnSurface.inWindow(mark, size: Self.size, style: style) { window in
            // A window shows its first picture a moment after it stands.
            await eventually("the mark is drawn") {
                (try? DrawnSurface.pixels(window).all.map(\.brightest)).map { Set($0).count > 1 } ?? false
            }
            let drawn = try DrawnSurface.pixels(window).all
            let ink = drawn.map(\.brightest)
            if style == .dark {
                #expect((ink.max() ?? 0) > 225, "no white mark in the dark appearance")
            } else {
                #expect((ink.min() ?? 255) < 30, "no black mark in the light appearance")
            }
            let widest = drawn.map(\.spread).max() ?? 255
            #expect(widest < 12, "the mark has a colour of its own")
        }
    }
}
#endif
