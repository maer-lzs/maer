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
    /// Only a fetch with access speaks for the account's feed: a preview or
    /// a shared link may fetch another face of it. A block tag notes the
    /// mark; a feed read whole without the tag clears it; a feed that did
    /// not read says nothing. Before, every fetch noted the mark and none
    /// cleared it.
    static func after(blocked: Bool, withAccess: Bool, read: Bool) -> FeedBlockMark {
        guard withAccess else { return .keep }
        if blocked { return .note }
        return read ? .clear : .keep
    }
}
