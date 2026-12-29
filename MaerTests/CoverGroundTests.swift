// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The ground of a detail page takes its cover's colour, and every line on
/// it reads (`CoverGroundRule`).
struct CoverGroundTests {
    /// The colours of covers from black to white, as `CoverColorLoader`
    /// hands them out: darkened.
    static let covers: [[Double]] = {
        let steps = [0, 0.25, 0.5, 0.75, 1]
        return steps.flatMap { r in steps.flatMap { g in steps.map { b in [r, g, b].map { $0 * CoverGroundRule.darkening } } } }
    }()

    static func luminance(_ c: [Double]) -> Double { TextContrast.luminance(red: c[0], green: c[1], blue: c[2]) }

    /// How strong the colour stands at a height of the page, 0 at the top.
    static func opacity(at height: Double, dark: Bool) -> Double {
        let stops = CoverGroundRule.stops(dark: dark)
        for (from, to) in zip(stops, stops.dropFirst()) where height <= to.location {
            return from.opacity + (to.opacity - from.opacity) * (height - from.location) / (to.location - from.location)
        }
        return 0
    }

    /// The contrast of the grey lines at a height, on the page as it is drawn.
    static func greyContrast(_ cover: [Double], at height: Double, dark: Bool) -> Double {
        func mix(_ a: [Double], over b: [Double], _ share: Double) -> [Double] { zip(a, b).map { $0 * share + $1 * (1 - share) } }
        let page = [Double](repeating: dark ? 0 : 1, count: 3), text = [Double](repeating: dark ? 1 : 0, count: 3)
        let ground = mix(CoverGroundRule.tone(cover, dark: dark), over: page, opacity(at: height, dark: dark))
        let (a, b) = (luminance(mix(text, over: ground, CoverGroundRule.secondaryOpacity)), luminance(ground))
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    @Test("the grey lines read at 4.5:1 on the ground of every cover, light and dark, from under the top bar down", arguments: [false, true])
    func theGreyLinesRead(dark: Bool) {
        for height in [0.15, 0.2, 0.3, 0.5, 0.8] {
            let weakest = Self.covers.map { ($0, Self.greyContrast($0, at: height, dark: dark)) }.min { $0.1 < $1.1 }
            #expect(weakest?.1 ?? 0 >= TextContrast.readable, "at \(height): \(String(describing: weakest))")
        }
    }

    @Test("in the light the ground has the picture's own colour, a dark one mixed with white only as far as text needs")
    func theLightToneIsThePicturesOwn() {
        let teal = CoverGroundRule.tone([0.2, 0.7, 0.7].map { $0 * 0.7 }, dark: false)
        #expect(zip(teal, [0.2, 0.7, 0.7]).allSatisfy { abs($0 - $1) < 0.001 }, "\(teal)")
        let night = CoverGroundRule.tone([0.02, 0.03, 0.2], dark: false)
        #expect(abs(Self.luminance(night) - CoverGroundRule.leastLuminance) < 0.001, "\(night)")
        #expect(night[2] > night[0] + 0.1, "the blue is gone: \(night)")
    }

    @Test("a white, a grey and a black logo have no colour of their own, a coloured one has")
    func aColourlessLogo() {
        for logo in [[0.7, 0.7, 0.7], [0.35, 0.34, 0.33], [0.01, 0.0, 0.0], []] {
            #expect(!CoverGroundRule.hasColour(logo), "\(logo)")
        }
        #expect(CoverGroundRule.hasColour([0.1, 0.3, 0.2]) && CoverGroundRule.hasColour([0.6, 0.45, 0.1]))
    }

    @Test("a list has the colour of its mosaic's first cover, and its own tint until that is there")
    @MainActor
    func aListTakesItsFirstCover() {
        let loader = CoverColorLoader()
        #expect(PlaylistArtwork.color(for: "list", covers: loader) == PlaylistArtwork.color(for: "list"))
    }
}
#endif
