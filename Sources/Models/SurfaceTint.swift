// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Which colour a surface carries.
nonisolated enum SurfaceTint {
    enum Surface: Equatable {
        case tab(MediaType)
        case search
        case settings
        case player(playing: MediaType?)
        case startElement(MediaType?)
        case widgetRow(MediaType?)
        case widgetHeading(first: MediaType?)
    }

    enum HeadingVariant: String, CaseIterable, Sendable {
        case neutral, firstEntry
    }

    static func type(of surface: Surface, colourfulStart: Bool = false,
                     heading: HeadingVariant = .neutral) -> MediaType? { nil }
}
