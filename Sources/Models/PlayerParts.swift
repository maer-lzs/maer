// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

/// Which parts stand in the line under the full player's rows. With the tabs
/// at the side AirPlay stands in the player's own column, so it stands in one
/// place, never in both.
nonisolated enum PlayerParts {
    enum FootPart: CaseIterable, Sendable {
        case source, airPlay
    }

    /// The source line is text and stays here in both forms. Without any
    /// part the line is absent.
    static func foot(toolsAtSide: Bool, hasSource: Bool) -> Set<FootPart> {
        if toolsAtSide { return hasSource ? [.source] : [] }
        return hasSource ? [.source, .airPlay] : [.airPlay]
    }
}
