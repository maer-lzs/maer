// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Dark glass over light content: the glass alone let light covers through
/// so far that white words on it fell to 2.47:1 at the worst point (the
/// inactive tabs, the mini player's title). A dark layer between the glass
/// and its words, in the dark appearance only, carries them to 4.5:1.
struct GlassScrimTests {
    /// The worst ground measured under the inactive tabs in the dark
    /// appearance over light content, 2.47:1 (glass measurement of 15.11.2026).
    static let worstGround = 1.05 / 2.47 - 0.05

    /// The ground's luminance after a black layer of `alpha` over it, mixed
    /// in the encoded values as the screen mixes them.
    static func darkened(_ luminance: Double, by alpha: Double) -> Double {
        func encode(_ l: Double) -> Double { l <= 0.0031308 ? l * 12.92 : 1.055 * pow(l, 1 / 2.4) - 0.055 }
        func decode(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return decode(encode(luminance) * (1 - alpha))
    }

    @Test("the dark appearance lays a scrim that carries white words to 4.5:1 over the worst ground measured; the light one none")
    func theDarkGlassCarriesAScrim() {
        #expect(GlassScrim.opacity(dark: false) == 0)
        #expect(GlassScrim.opacity(dark: true) == GlassScrim.darkOpacity)
        let ground = Self.darkened(Self.worstGround, by: GlassScrim.darkOpacity)
        #expect((1.05) / (ground + 0.05) >= TextContrast.readable)
    }

    @Test("both forms of the real glass lay the scrim between the glass and what it carries", .needsTheSources)
    func theGlassLaysTheScrim() throws {
        let glass = try FetchAnswerTests.squeezedSource("Sources/Views/AdaptiveGlassBackground.swift")
        let scrim = "content .background(shape.fill(Color.black.opacity(GlassScrim.opacity(dark: isDark)))) .compositingGroup() .glassEffect(.regular, in: shape)"
        #expect(glass.components(separatedBy: scrim).count - 1 == 2)
    }

    @Test("the inventory row of the glass names the scrim", .needsTheSources)
    func theInventoryNamesTheScrim() throws {
        let rows = try String(contentsOf: SourceTree.root.appendingPathComponent("docs/components.md"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        let row = try #require(rows.first { $0.hasPrefix("| `AdaptiveGlassBackground`") })
        #expect(row.contains("`GlassScrim`"))
    }
}
#endif
