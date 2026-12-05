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

    /// The word of a chosen tab on its pill: the tint, moved where it does
    /// not read 4.5:1 on the pill (`SurfaceTint.pillWord`). Start keeps the
    /// primary colour, which reads on its grey pill.
    var tabWord: Color {
        switch self {
        case .home: return .primary
        case .audiobooks: return Color(uiColor: Self.dynamic(self, system: .systemOrange, onPill: true))
        case .podcasts: return Color(uiColor: Self.dynamic(self, system: .systemPurple, onPill: true))
        case .music: return Color(uiColor: Self.dynamic(self, system: .systemRed, onPill: true))
        case .radio: return Color(uiColor: Self.dynamic(self, system: .systemCyan, onPill: true))
        }
    }

    private func toned(_ system: UIColor) -> Color {
        Color(uiColor: Self.dynamic(self, system: system, onPill: false))
    }

    /// Built outside the main actor: SwiftUI resolves a dynamic colour on
    /// its render thread, and a closure isolated to the main actor traps there.
    /// On the pill the colour is the word's, against the tone's pill over
    /// the bar's ground: white in the light appearance, black in the dark.
    private nonisolated static func dynamic(_ type: MediaType, system: UIColor, onPill: Bool) -> UIColor {
        UIColor { traits in
            let dark = traits.userInterfaceStyle == .dark
            let own = SurfaceTint.tone(type, dark: dark)
            guard onPill else {
                guard let own else { return system }
                return UIColor(red: own[0], green: own[1], blue: own[2], alpha: 1)
            }
            let tone = own ?? components(system.resolvedColor(with: traits))
            let word = SurfaceTint.pillWord(tone, grounds: SurfaceTint.pillGrounds(dark: dark))
            return UIColor(red: word[0], green: word[1], blue: word[2], alpha: 1)
        }
    }

    private nonisolated static func components(_ colour: UIColor) -> [Double] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        colour.getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b].map(Double.init)
    }
}

extension SurfaceTint {
    /// The colour of a surface: its type colour, else the neutral colour
    /// the caller names (the app's accent, the widget's primary).
    static func color(_ surface: Surface, neutral: Color, colourfulStart: Bool = false,
                      heading: HeadingVariant = .neutral) -> Color {
        type(of: surface, colourfulStart: colourfulStart, heading: heading)?.tint ?? neutral
    }

    /// The opaque base under the chosen pill (`pillBase`), per appearance;
    /// built outside the main actor like every dynamic colour here.
    static var pillBaseColor: Color { Color(uiColor: pillBaseUIColor()) }

    private nonisolated static func pillBaseUIColor() -> UIColor {
        UIColor { traits in
            let base = pillBase(dark: traits.userInterfaceStyle == .dark)
            return UIColor(red: base[0], green: base[1], blue: base[2], alpha: 1)
        }
    }

    /// The colour of a chosen tab's word on its pill, by the same rule of
    /// which surface carries which colour.
    static func wordColor(_ surface: Surface, neutral: Color) -> Color {
        type(of: surface)?.tabWord ?? neutral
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
