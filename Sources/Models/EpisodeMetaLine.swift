// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The line under an episode's title, the same in its row and on its page:
/// "2 days ago · 45 min", "2 days ago · 12 min left", "2 days ago · Played",
/// or "2 days ago · Text only" for an episode with nothing to play.
nonisolated enum EpisodeMetaLine {
    /// `length` is the shown length of an unplayed episode, empty when
    /// unknown. `marksExplicit` leads with the explicit letter (the page
    /// shows the letter in its own badges and passes false).
    static func text(date: String, state: EpisodePlayState, length: String,
                     marksExplicit: Bool, isTextOnly: Bool) -> String {
        var parts: [String] = []
        if marksExplicit { parts.append(PodcastExplicit.letter) }
        if !date.isEmpty { parts.append(date) }
        if isTextOnly {
            parts.append(String(localized: "Text only"))
            return parts.joined(separator: " · ")
        }
        switch state {
        case .played:
            parts.append(String(localized: "Played"))
        case .inProgress(_, let remaining):
            parts.append(DurationText.remaining(seconds: remaining))
        case .unplayed:
            if !length.isEmpty { parts.append(length) }
        }
        return parts.joined(separator: " · ")
    }
}
