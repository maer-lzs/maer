// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Which colour a surface carries, as a media type whose colour it takes
/// (`MediaType.tint`), or nil for the neutral accent. One rule for the
/// app and the widget. The colours are the type colours; this rule only
/// says where they stand.
nonisolated enum SurfaceTint {
    enum Surface: Equatable {
        case tab(MediaType)
        case search
        case settings
        /// The player and the mini player, by what plays.
        case player(playing: MediaType?)
        /// One element of Start, by its medium.
        case startElement(MediaType?)
        case widgetRow(MediaType?)
        case widgetHeading(first: MediaType?)
    }

    /// The widget's heading: neutral, or the colour of its first entry.
    enum HeadingVariant: String, CaseIterable, Sendable {
        case neutral, firstEntry
    }

    static func type(of surface: Surface, colourfulStart: Bool = false,
                     heading: HeadingVariant = .neutral) -> MediaType? {
        switch surface {
        case .tab(let tab): return medium(tab)
        case .search, .settings: return nil
        case .player(let playing): return medium(playing)
        case .startElement(let kind): return colourfulStart ? medium(kind) : nil
        case .widgetRow(let kind): return medium(kind)
        case .widgetHeading(let first): return heading == .firstEntry ? medium(first) : nil
        }
    }

    /// Start aggregates every medium and carries none of its own.
    private static func medium(_ type: MediaType?) -> MediaType? {
        type == .home ? nil : type
    }

    static func tone(_ type: MediaType, dark: Bool, violet: Bool = false) -> [Double]? { nil }

    /// What the always dark player does with the colour of what plays, for
    /// the view of the type colours: keep its white, take the tone lifted
    /// against its ground, or take the tone as it is.
    enum PlayerVariant: String, CaseIterable, Sendable {
        case white, toneOnGround, plain
    }

    static func playerTone(_ tone: [Double]?, ground: [Double], variant: PlayerVariant) -> [Double]? { nil }
}
