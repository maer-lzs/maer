// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import CoreGraphics
import SwiftUI
import Testing

/// A view as it is really drawn, read pixel by pixel: how opaque each pixel
/// is, from 0 to 1, with row 0 at the top.
struct DrawnPixels {
    let width: Int
    let height: Int
    private let alphas: [UInt8]

    @MainActor
    init(_ view: some View, scale: CGFloat = 2) throws {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        let image = try #require(renderer.cgImage, "the view was not drawn")
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpaceCreateDeviceRGB()
        let drawn = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        try #require(drawn, "no context to read the picture in")
        self.width = width
        self.height = height
        alphas = (0..<width * height).map { bytes[$0 * 4 + 3] }
    }

    func alpha(x: Int, y: Int) -> Double { Double(alphas[y * width + x]) / 255 }

    /// How many pixels of a column carry any drawing.
    func drawnRows(x: Int) -> Int { (0..<height).filter { alpha(x: x, y: $0) > 0.1 }.count }
}
#endif
