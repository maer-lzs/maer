// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Which way a feed is subscribed when the podcast server could take it.
/// Pure.
nonisolated enum FeedSubscribeWay {
    /// The server's subscription takes no login: a feed with one typed in
    /// stays on the device.
    static func mayGoToServer(withLogin: Bool) -> Bool {
        !withLogin
    }

    static func goesToServer(reason: PodcastSubscriptions.HomeReason?, subscribesOnServer: Bool,
                             privateFeedsOn: Bool) -> Bool { true }
    @MainActor
    static func goesToServer(_ feedURL: String) -> Bool { true }
}
