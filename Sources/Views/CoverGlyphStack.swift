// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// The number on a show tile: a capsule as high as the discs beside it.
/// White bold on one darker red, the same in both appearances: on the
/// system red it reached about 3.5 to 1, under 4.5 to 1 for small text;
/// D70015 reaches 5.4 to 1.
struct CountBadge: View {
    let count: Int
    let diameter: CGFloat
    static let fill = Color(red: 0xD7 / 255, green: 0x00 / 255, blue: 0x15 / 255)

    var body: some View {
        Text("\(count)")
            .font(.system(size: diameter * 0.55, weight: .bold)).foregroundStyle(.white)
            .padding(.horizontal, diameter * 0.3)
            .frame(minWidth: diameter, minHeight: diameter, maxHeight: diameter)
            .background(Capsule().fill(Self.fill))
    }
}

/// The tone of every mark and pill on a cover or card: the fill of the
/// card's Details pill over a dark disc. One place, so a change of tone is
/// these lines. The shade is 0.55 so a white mark on a white cover keeps
/// about 3.1 to 1 (computed); a lighter shade falls under 3 to 1.
enum GlyphTone {
    static let fill = Color.white.opacity(0.22)
    static let shade = Color.black.opacity(0.55)
    /// The one colour of a mark that says something went wrong: a failed
    /// download and a feed that refused access.
    static let alert = Color.orange
}

extension View {
    /// THE disc of a mark or a corner control on a cover: the dark shade,
    /// the tone over it.
    func glyphDisc() -> some View {
        background {
            ZStack {
                Circle().fill(GlyphTone.shade)
                Circle().fill(GlyphTone.fill)
            }
        }
    }

    /// The same tone as a capsule: the pills and corner buttons of a card.
    func glyphCapsule() -> some View {
        background {
            ZStack {
                Capsule().fill(GlyphTone.shade)
                Capsule().fill(GlyphTone.fill)
            }
        }
    }
}

/// THE stack of state marks at the top right of a cover: the marks the
/// tile carries, one under the other in the order of `CoverGlyphs`, as
/// many as fit above the bottom right control. A mark that does not fit
/// is still said to VoiceOver. Each mark keeps its own view and its own
/// inset, so a single mark stands where it stood alone. The marks grow
/// with the text up to the first accessibility size and no further:
/// measured at AX3, a 150 pt tile held only one grown mark above its play
/// control.
struct CoverGlyphStack<Glyph: View>: View {
    let present: [CoverGlyph]
    /// The side of the cover, nil until measured (hides nothing).
    let coverSide: CGFloat?
    /// The side of the control at the bottom right, as the tile draws it.
    let cornerSide: CGFloat
    /// What VoiceOver hears for a mark that does not fit.
    let label: (CoverGlyph) -> Text
    @ViewBuilder let glyph: (CoverGlyph) -> Glyph

    /// The largest text size the marks grow with.
    static var largestSize: DynamicTypeSize { .accessibility1 }

    var body: some View {
        Marks(present: present, coverSide: coverSide, cornerSide: cornerSide, label: label, glyph: glyph)
            .dynamicTypeSize(...Self.largestSize)
    }

    /// The marks under the capped text size, so the height of one mark is
    /// measured at the size they are drawn in.
    private struct Marks: View {
        let present: [CoverGlyph]
        let coverSide: CGFloat?
        let cornerSide: CGFloat
        let label: (CoverGlyph) -> Text
        let glyph: (CoverGlyph) -> Glyph
        @Environment(\.dynamicTypeSize) private var type

        var body: some View {
            // The height one mark takes in the stack: the rule's side with
            // its inset on both sides.
            let glyphSide = CoverMarkSize.diameter(.tile, type) + 2 * CoverMarkSize.inset(.tile)
            let room = CoverGlyphs.room(coverSide: coverSide.map(Double.init), glyphSide: glyphSide,
                                        cornerSide: cornerSide)
            let split = CoverGlyphs.stack(present, room: room)
            VStack(alignment: .trailing, spacing: 0) {
                ForEach(split.shown, id: \.self) { glyph($0) }
            }
            // Marks are states, not controls: a tap on one reaches the tile.
            .allowsHitTesting(false)
            .overlay {
                if let first = split.hidden.first {
                    Color.clear
                        .accessibilityElement()
                        .accessibilityLabel(split.hidden.dropFirst().reduce(label(first)) { $0 + Text(verbatim: ", ") + label($1) })
                }
            }
        }
    }
}

/// THE marks of every tile: the stack with the standard view of each mark,
/// from the states the tile hands over (kind, lock, availability, finished,
/// favourite, count). Which marks stand comes from `CoverGlyphs.marks`; a
/// mark is present only when it has something to say. No tile builds its
/// own stack.
struct StandardCoverMarks: View {
    var kind: MediaType? = nil
    var lock: FeedLock? = nil
    var availability: CoverAvailability? = nil
    var finished = false
    var favourite = false
    var count: Int? = nil
    let coverSide: CGFloat?
    var cornerSide: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var type
    private var diameter: CGFloat { CoverMarkSize.diameter(.tile, type) }

    private var marks: [CoverGlyph] {
        CoverGlyphs.marks(hasKind: kind != nil, locked: (lock ?? .none) != .none, availability: availability,
                          finished: finished, favourite: favourite, hasCount: count != nil)
    }

    var body: some View {
        CoverGlyphStack(present: marks, coverSide: coverSide, cornerSide: cornerSide, label: label) { mark in
            glyph(mark).padding(CoverMarkSize.inset(.tile))
        }
    }

    /// One mark, without its inset: the stack gives every mark the same.
    @ViewBuilder
    private func glyph(_ mark: CoverGlyph) -> some View {
            switch mark {
            case .kind: if let kind { KindGlyph(kind: kind) }
            case .lock: if let lock { PremiumLockBadge(lock: lock) }
            case .availability: availabilityMark
            case .finished: disc("checkmark").accessibilityLabel(Text("Finished"))
            case .favourite: disc("star.fill").accessibilityLabel(Text("Favorite"))
            case .count:
                if let count {
                    CountBadge(count: count, diameter: diameter)
                        .accessibilityIdentifier("show-tile-count")
                }
            }
    }

    private func label(_ mark: CoverGlyph) -> Text {
        switch mark {
        case .kind: Text(verbatim: kind?.label ?? "")
        case .lock: lock == .refused ? Text("Access refused") : Text("Premium Feed")
        case .availability:
            switch availability {
            case .failed: Text("Download failed")
            case .downloaded: Text("Downloaded")
            default: Text("Not available offline")
            }
        case .finished: Text("Finished")
        case .favourite: Text("Favorite")
        case .count: Text(verbatim: "\(count ?? 0)")
        }
    }

    @ViewBuilder
    private var availabilityMark: some View {
        switch availability {
        case .failed:
            // A failure keeps its signal colour, like a refused feed.
            Image(systemName: "exclamationmark")
                .font(.system(size: diameter * 0.45, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: diameter, height: diameter)
                .background(Circle().fill(GlyphTone.alert))
                .accessibilityLabel(Text("Download failed"))
        case .downloaded: DownloadedMark(size: .tile).accessibilityIdentifier("download-done")
        case .offline: OfflineUnavailableBadge()
        case nil: EmptyView()
        }
    }

    /// A white symbol on the disc of the tone, as large as the offline disc.
    private func disc(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: diameter * 0.45, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: diameter, height: diameter)
            .glyphDisc()
    }
}
