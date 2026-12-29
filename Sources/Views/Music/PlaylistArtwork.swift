// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// THE mosaic of a playlist, a podcast folder and a source: up to four
/// covers that fill the square (`PlaylistPresentation.mosaicRows`; the
/// server's single playlist cover is deliberately ignored for a uniform
/// look). A cover that is not there yet keeps its field in the tint, and
/// with no cover at all the `music.note.list` glyph (or the one handed in)
/// stands in the middle of the tint.
struct PlaylistArtwork: View {
    let playlistID: String
    /// The album cover URLs, in order; up to four are drawn.
    let coverURLs: [URL]
    /// The card row embeds the mosaic flush inside a larger rounded card:
    /// corner 0 there; standalone uses keep the default.
    var cornerRadius: CGFloat = 10
    /// The glyph of a mosaic without covers; a source of the Browse page
    /// names the one of its area.
    var glyph: String = "music.note.list"

    var body: some View {
        // Every cover is drawn square in its field's width; a field half as
        // high cuts it off below. Every card in a row is exactly the same size.
        GeometryReader { geo in
            let w = geo.size.width
            let rows = PlaylistPresentation.mosaicRows(coverURLs.count)
            if rows.isEmpty { tint }
            VStack(spacing: 0) {
                ForEach(rows, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(row, id: \.self) { index in
                            let side = w / CGFloat(row.count)
                            tile(coverURLs[index])
                                .frame(width: side, height: side)
                                .frame(height: w / CGFloat(rows.count), alignment: .top)
                                .clipped()
                        }
                    }
                }
            }
        }
        // The square tile geometry of the other card rows (MediaTile family).
        .aspectRatio(1, contentMode: .fit)
        // An empty playlist's glyph in the middle of the visible square, over
        // the frame.
        // The glyph is part of the picture, so it grows with the square like
        // the radio placeholder (`side * 0.3`), not with the text size.
        .overlay {
            if PlaylistPresentation.mosaicTileCount(coverURLs.count) == 0 {
                GeometryReader { geo in
                    Image(systemName: glyph)
                        .font(.system(size: geo.size.width * Self.glyphShare))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(width: geo.size.width, height: geo.size.height)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private func tile(_ url: URL) -> some View {
        CachedAsyncImage(url: url, useThumbnail: true) { image in
            image.resizable().aspectRatio(contentMode: .fill)
        } placeholder: {
            tint
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    /// The empty glyph's size as a share of the square's side; on the
    /// 211 pt card it keeps the 34 pt it had as a fixed size.
    static let glyphShare: CGFloat = 0.16

    private var tint: Color { Self.color(for: playlistID) }

    /// Deterministic per-playlist tint (stable FNV-1a byte hash → hue) for the
    /// placeholder and loading tiles. Like `RadioArtwork.color`.
    /// Pure and stateless ⇒ `nonisolated`, the same class as
    /// its radio sibling. Nothing calls it off-main today, but a pure helper
    /// that inherits MainActor is a Swift-6 error waiting for its first
    /// background caller.
    nonisolated static func color(for id: String) -> Color {
        Color(hue: StableHash.hue(for: id), saturation: 0.5, brightness: 0.55)
    }

    /// THE colour of a list, on its card and on its page alike: the one of
    /// its mosaic's first cover, and its own tint until that is there and
    /// without a cover.
    static func color(for id: String, covers loader: CoverColorLoader) -> Color {
        loader.hasAccent ? loader.accent : color(for: id)
    }
}
