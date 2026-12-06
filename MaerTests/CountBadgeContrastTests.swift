// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import SwiftUI
import UIKit
@testable import Maer

/// The number on a show tile was white bold on the system red: measured
/// on a rendered copy 3.55 to 1 light and 3.41 to 1 dark, under 4.5 to 1
/// for small text. The fill is now one darker red, the same in both
/// appearances. The witness renders the badge and reads its ground.
@MainActor
struct CountBadgeContrastTests {
    /// The colour of the badge's ground, rendered in one appearance: a
    /// point inside the round end, left of the digits.
    private func ground(_ scheme: ColorScheme) throws -> [Double] {
        let diameter: CGFloat = 40
        let renderer = ImageRenderer(content: CountBadge(count: 7, diameter: diameter).environment(\.colorScheme, scheme))
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let x = Int(diameter * 0.15), y = Int(diameter * 0.5)
        context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return pixel.prefix(3).map { Double($0) / 255 }
    }

    @Test("white on the badge reaches 4.5 to 1, rendered, light and dark")
    func theDigitReadsInBothAppearances() throws {
        for scheme in [ColorScheme.light, .dark] {
            let rgb = try ground(scheme)
            let ratio = TextContrast.againstWhite(red: rgb[0], green: rgb[1], blue: rgb[2])
            #expect(ratio >= 4.5, "\(scheme): \(ratio) on \(rgb)")
        }
    }

    @Test("the ground is D70015 in both appearances")
    func theGroundIsTheChosenRed() throws {
        for scheme in [ColorScheme.light, .dark] {
            let rgb = try ground(scheme).map { Int(($0 * 255).rounded()) }
            #expect(abs(rgb[0] - 0xD7) <= 2 && abs(rgb[1] - 0x00) <= 2 && abs(rgb[2] - 0x15) <= 2, "\(scheme): \(rgb)")
        }
    }
}
#endif
