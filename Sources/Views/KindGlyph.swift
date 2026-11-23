// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// The kind mark of a tile in a MIXED row: which kind this tile is, so a
/// book, an episode, an album and a station side by side tell themselves
/// apart before their covers load. The symbol comes from the one table
/// (`MediaType.systemImage`, the tab bar's glyphs); an id reaches it
/// through `MediaFamily.kind`. Every tile puts it first in its stack of
/// marks at the top right (`stackedKind`).
struct KindGlyph: View {
    let kind: MediaType
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let diameter = CoverMarkSize.diameter(.tile, type)
        Image(systemName: kind.systemImage)
            .font(.system(size: diameter * 0.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: diameter, height: diameter)
            .glyphDisc()
            .allowsHitTesting(false)
            .accessibilityLabel(Text(verbatim: kind.label))
    }
}

private struct CoverGlyphKindKey: EnvironmentKey {
    static let defaultValue: MediaType? = nil
}

extension EnvironmentValues {
    /// The kind a tile puts first in its stack of marks.
    var coverGlyphKind: MediaType? {
        get { self[CoverGlyphKindKey.self] }
        set { self[CoverGlyphKindKey.self] = newValue }
    }
}

extension View {
    /// Marks a tile of a mixed row with its kind: the tile puts it first in
    /// its stack at the top right. nil (an id no family knows) marks nothing
    /// rather than guessing.
    func stackedKind(_ kind: MediaType?) -> some View {
        // On Start in colour, the tile takes its kind's colour as well.
        environment(\.coverGlyphKind, kind)
            .startElementTint(kind)
    }
}
