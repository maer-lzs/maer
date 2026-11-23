// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// Per-media-type accent color (UI layer. The MediaType model itself stays
/// Foundation-only). One central source so every surface that colors by type
/// (tab selectors today; now-playing markers later) reads from the same place
///. Colors follow the dominant conventions users already know:
/// Audible = orange, Apple Podcasts = purple, Apple Music = red. Home is the
/// cross-type aggregation tab, so it stays neutral (adapts black/white per
/// scheme). Radio is reserved for the future tab.
///
/// System colors are used deliberately. They carry Apple's light/dark
/// adaptation, so the tint stays legible in both schemes without hand-tuning.
extension MediaType {
    var tint: Color {
        switch self {
        case .home: return .primary        // neutral: cross-type aggregation
        case .audiobooks: return .orange
        case .podcasts: return .purple
        case .music: return .red
        case .radio: return .cyan          // radio's type color (blue/cyan)
        }
    }
}

extension SurfaceTint {
    /// The colour of a surface: its type colour, else the neutral colour
    /// the caller names (the app's accent, the widget's primary).
    static func color(_ surface: Surface, neutral: Color, colourfulStart: Bool = false,
                      heading: HeadingVariant = .neutral) -> Color {
        type(of: surface, colourfulStart: colourfulStart, heading: heading)?.tint ?? neutral
    }
}

extension EnvironmentValues {
    /// Start in colour, for the view of the type colours (a switch in the
    /// debug build); elsewhere false, so a shared tile keeps its tab's colour.
    @Entry var colourfulStart: Bool = false
    /// The colour of what plays, which the always dark player takes
    /// instead of its white; nil keeps it white.
    @Entry var playingTint: Color? = nil
}

extension View {
    /// An element of Start in the colour of its medium, when Start is in
    /// colour; otherwise unchanged.
    func startElementTint(_ kind: MediaType?) -> some View {
        modifier(StartElementTint(kind: kind))
    }
}

private struct StartElementTint: ViewModifier {
    let kind: MediaType?
    @Environment(\.colourfulStart) private var colourfulStart

    func body(content: Content) -> some View {
        if colourfulStart, let type = SurfaceTint.type(of: .startElement(kind), colourfulStart: true) {
            content.tint(type.tint)
        } else {
            content
        }
    }
}
