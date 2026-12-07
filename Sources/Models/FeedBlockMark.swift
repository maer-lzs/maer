// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What a fetch of a feed does with the feed's block mark
/// (`PodcastFeedBlock`, `PodcastSubscriptions.noteFeedBlocked`). Pure.
nonisolated enum FeedBlockMark: Equatable {
    case note
    case clear
    case keep

    /// `blocked`: the head carries the block tag; `withAccess`: the fetch
    /// sent the feed's access (not a preview, not a shared link); `read`:
    /// the feed was read whole.
    static func after(blocked: Bool, withAccess: Bool, read: Bool) -> FeedBlockMark {
        blocked ? .note : .keep
    }
}
