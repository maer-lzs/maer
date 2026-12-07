// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import SwiftUI
import UIKit
@testable import Maer

/// The hint tone: the system's orange darkened in its own tone until text in
/// it reads 4.5:1 on every light ground a hint stands on; the system's
/// orange in the dark.
@MainActor
struct HintToneTests {
    private static func contrast(_ a: [Double], _ b: [Double]) -> Double {
        let la = TextContrast.luminance(red: a[0], green: a[1], blue: a[2])
        let lb = TextContrast.luminance(red: b[0], green: b[1], blue: b[2])
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    private static func components(_ colour: UIColor) -> [Double] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        colour.getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b].map(Double.init)
    }

    @Test("point 1: light, the tone reads 4.5:1 on the cell and on the grey ground, keeps the orange's tone and is no darker than it must be; dark, none")
    func theToneReads() throws {
        let tone = try #require(HintTone.tone(dark: false), "the light appearance has its own tone")
        for ground in HintTone.lightGrounds {
            #expect(Self.contrast(tone, ground) >= TextContrast.readable, "on \(ground): \(Self.contrast(tone, ground))")
        }
        let factor = tone[0] / HintTone.systemLight[0]
        #expect(abs(tone[1] - HintTone.systemLight[1] * factor) < 0.001 && tone[2] == 0, "the tone is the orange's, one factor")
        let lighter = tone.map { min(1, $0 * 1.01) }
        #expect(HintTone.lightGrounds.contains { Self.contrast(lighter, $0) < TextContrast.readable },
                "a hundredth lighter still reads: the tone is darker than it must be")
        #expect(HintTone.tone(dark: true) == nil, "the dark appearance keeps the system's orange")
    }

    @Test("point 2: the one colour resolves to the tone in the light and to the system's orange in the dark")
    func theColourResolves() throws {
        let tone = try #require(HintTone.tone(dark: false))
        let colour = UIColor(HintTone.color)
        let light = Self.components(colour.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)))
        let dark = Self.components(colour.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)))
        let system = Self.components(UIColor.systemOrange.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)))
        #expect(zip(light, tone).allSatisfy { abs($0 - $1) < 0.01 }, "light: \(light) against \(tone)")
        #expect(zip(dark, system).allSatisfy { abs($0 - $1) < 0.01 }, "dark: \(dark) against \(system)")
    }

    /// The view drawn on its ground; answers the pixel of the text that
    /// stands farthest from the ground, and the ground.
    private static func farthestPixel(of view: some View, ground: [Double], dark: Bool) throws -> [Double] {
        let groundColour = Color(red: ground[0], green: ground[1], blue: ground[2])
        let renderer = ImageRenderer(content: view
            .padding(8)
            .frame(width: 320, alignment: .leading)
            .background(groundColour)
            .environment(\.colorScheme, dark ? .dark : .light))
        renderer.scale = 3
        let image = try #require(renderer.cgImage)
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = try #require(CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: width * 4, space: space,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var best = ground
        var bestContrast = 1.0
        for index in stride(from: 0, to: bytes.count, by: 4) {
            let pixel = [Double(bytes[index]) / 255, Double(bytes[index + 1]) / 255, Double(bytes[index + 2]) / 255]
            let value = contrast(pixel, ground)
            if value > bestContrast { bestContrast = value; best = pixel }
        }
        return best
    }

    @Test("point 3 and 5: drawn in the light, the hint line and the guard note read 4.5:1 on their grounds; in the dark they are the system's orange")
    func theDrawnLinesRead() throws {
        let lines: [(String, AnyView)] = [
            ("hint line", AnyView(HintLine(systemImage: "exclamationmark.triangle") { Text(verbatim: "Probe of a hint") })),
            ("guard note", AnyView(SyncHistoryView.guardNoteLine("Probe of a guard note"))),
        ]
        for (name, view) in lines {
            for ground in HintTone.lightGrounds {
                let pixel = try Self.farthestPixel(of: view, ground: ground, dark: false)
                #expect(Self.contrast(pixel, ground) >= TextContrast.readable,
                        "\(name) on \(ground): \(Self.contrast(pixel, ground))")
            }
            let darkGround = [28.0 / 255, 28.0 / 255, 30.0 / 255]
            let pixel = try Self.farthestPixel(of: view, ground: darkGround, dark: true)
            let system = Self.components(UIColor.systemOrange.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)))
            #expect(zip(pixel, system).allSatisfy { abs($0 - $1) < 0.03 }, "\(name) in the dark: \(pixel) against \(system)")
        }
    }
}
#endif
