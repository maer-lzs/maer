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
/// In the dark appearance the system's tone; in the light appearance the
/// darker tone of `SurfaceTint.tone`, which carries white text and stands
/// as text on white with 4.5:1, where the system's light tones do not.
extension MediaType {
    var tint: Color {
        switch self {
        case .home: return .primary        // neutral: cross-type aggregation
        case .audiobooks: return toned(.systemOrange)
        case .podcasts: return toned(.systemPurple)
        case .music: return toned(.systemRed)
        case .radio: return toned(.systemCyan)   // radio's type color (blue/cyan)
        }
    }

    private func toned(_ system: UIColor) -> Color {
        Color(uiColor: Self.dynamic(self, system: system, violet: Self.previewsViolet))
    }

    /// Built outside the main actor: SwiftUI resolves a dynamic colour on
    /// its render thread, and a closure isolated to the main actor traps there.
    private nonisolated static func dynamic(_ type: MediaType, system: UIColor, violet: Bool) -> UIColor {
        UIColor { traits in
            guard let tone = SurfaceTint.tone(type, dark: traits.userInterfaceStyle == .dark, violet: violet) else {
                return system
            }
            return UIColor(red: tone[0], green: tone[1], blue: tone[2], alpha: 1)
        }
    }

    /// The violet of the view of the type colours for the podcasts, by the
    /// launch argument `-colourPreviewViolet`; debug builds only.
    private static var previewsViolet: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-colourPreviewViolet")
        #else
        false
        #endif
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
