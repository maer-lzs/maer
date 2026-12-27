// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import SwiftUI
import Testing
import UIKit
@testable import Maer

/// The button that sorts a surface, drawn under a tint of its own: only an
/// order or a filter that differs from the usual one wears it.
@MainActor
struct SectionSortControlDrawnTests {
    static let size = CGSize(width: 260, height: 160)
    /// The symbol stands at the right edge, the words left of it.
    static let symbol = 232..<260
    static let words = 0..<228

    private static func drawn(_ label: String?, style: UIUserInterfaceStyle) async throws -> DrawnSurface.Pixels {
        let view = VStack(spacing: 0) {
            Spacer(minLength: 0)
            SectionSortControl(activeLabel: label) { Button("Title") {} }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.bottom, 40)
        }
        .tint(Color(red: 1, green: 0, blue: 0))
        .ignoresSafeArea()
        return try await DrawnSurface.inWindow(view, size: size, style: style) { window in
            await eventually("the button is drawn") {
                (try? DrawnSurface.pixels(window)).map { contrast($0, symbol) > 60 } ?? false
            }
            return try DrawnSurface.pixels(window)
        }
    }

    private static func values(_ drawn: DrawnSurface.Pixels, _ columns: Range<Int>) -> [DrawnSurface.Pixels.Colour] {
        columns.flatMap { x in (0..<drawn.height).map { drawn[x, $0] } }
    }

    private static func contrast(_ drawn: DrawnSurface.Pixels, _ columns: Range<Int>) -> Int {
        let bright = values(drawn, columns).map { ($0.red + $0.green + $0.blue) / 3 }
        return (bright.max() ?? 0) - (bright.min() ?? 0)
    }

    private static func spread(_ drawn: DrawnSurface.Pixels, _ columns: Range<Int>) -> Int {
        values(drawn, columns).map(\.spread).max() ?? 0
    }

    @Test("the button that sorts is black or white while nothing differs", arguments: [UIUserInterfaceStyle.light, .dark])
    func atRestItIsNotColoured(style: UIUserInterfaceStyle) async throws {
        let drawn = try await Self.drawn(nil, style: style)
        #expect(Self.spread(drawn, Self.symbol) < 40, "the button wears the colour around it")
    }

    @Test("an order that differs colours the symbol, its words stay grey", arguments: [UIUserInterfaceStyle.light, .dark])
    func anActiveOneIsColoured(style: UIUserInterfaceStyle) async throws {
        let drawn = try await Self.drawn("Title", style: style)
        #expect(Self.contrast(drawn, Self.words) > 40, "the precondition: the words are drawn")
        #expect(Self.spread(drawn, Self.symbol) > 120, "nothing says that the order differs")
        #expect(Self.spread(drawn, Self.words) < 40, "the words wear the colour")
    }
}
#endif
