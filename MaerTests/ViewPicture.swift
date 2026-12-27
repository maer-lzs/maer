// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import SwiftUI
import Testing
@testable import Maer

/// A view of the app as it is drawn, one pixel per point, so a test can ask
/// what stands where instead of how the view is written.
@MainActor
struct ViewPicture {
    struct Pixel: Equatable {
        let red: Int, green: Int, blue: Int
        /// How far two colours lie apart in their most different channel.
        func distance(to other: Pixel) -> Int {
            max(abs(red - other.red), abs(green - other.green), abs(blue - other.blue))
        }
    }

    let width: Int
    let height: Int
    private let bytes: [UInt8]

    init(_ view: some View, width: CGFloat? = nil, height: CGFloat? = nil,
         sourceLocation: SourceLocation = #_sourceLocation) throws {
        let renderer = ImageRenderer(content: view.frame(width: width, height: height))
        renderer.scale = 1
        let image = try #require(renderer.cgImage, "the view drew nothing", sourceLocation: sourceLocation)
        let columns = image.width, rows = image.height
        var drawn = [UInt8](repeating: 0, count: columns * rows * 4)
        let made = drawn.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: columns, height: rows, bitsPerComponent: 8,
                                          bytesPerRow: columns * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: columns, height: rows))
            return true
        }
        try #require(made, "the picture has no pixels to read", sourceLocation: sourceLocation)
        self.width = columns
        self.height = rows
        bytes = drawn
    }

    /// The pixel `x` from the left and `y` from the top.
    subscript(x: Int, y: Int) -> Pixel {
        let start = (y * width + x) * 4
        return Pixel(red: Int(bytes[start]), green: Int(bytes[start + 1]), blue: Int(bytes[start + 2]))
    }

    /// The smallest box around every pixel that `matches`; nil when none does.
    func box(where matches: (Pixel) -> Bool) -> CGRect? {
        var box: CGRect?
        for y in 0..<height {
            for x in 0..<width where matches(self[x, y]) {
                let here = CGRect(x: x, y: y, width: 1, height: 1)
                box = box.map { $0.union(here) } ?? here
            }
        }
        return box
    }

    /// Whether something is drawn in `area`: its pixels are not all one colour.
    func isDrawn(in area: CGRect) -> Bool {
        let first = self[Int(area.minX), Int(area.minY)]
        for y in Int(area.minY)..<Int(area.maxY) {
            for x in Int(area.minX)..<Int(area.maxX) where self[x, y].distance(to: first) > 24 { return true }
        }
        return false
    }

    /// Puts a cover of one colour where the app's views find it on their
    /// first draw, and answers its address, which no other test uses. A
    /// `letter` on it lets a person tell the covers of a kept picture apart.
    static func cover(_ color: UIColor, letter: String? = nil) async throws -> URL {
        let url = try #require(URL(string: "https://covers.example/\(UUID().uuidString).png"))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let side: CGFloat = letter == nil ? 64 : 400
        let data = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).pngData { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            (letter as NSString?)?.draw(at: CGPoint(x: side * 0.1, y: side * 0.02), withAttributes: [
                .font: UIFont.systemFont(ofSize: side * 0.4, weight: .heavy), .foregroundColor: UIColor.white,
            ])
        }
        try #require(ImageCache.shared.testPlaceInCache(data, for: url))
        _ = await ImageCache.shared.thumbnail(for: url)
        try #require(Artwork.cachedThumbnail(for: url) != nil, "the precondition: the cover is there for the first draw")
        return url
    }
}
#endif
