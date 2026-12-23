// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Which way a feed is subscribed when the podcast server could take it.
nonisolated enum FeedSubscribeWay {
    /// Pure: on the server only while the person subscribes there, and only
    /// a feed the mirror would create there too
    /// (`PodcastSubscriptionSync.decide`): one with access in its address
    /// needs the switch for private feeds, one with a login never goes.
    static func goesToServer(reason: PodcastSubscriptions.HomeReason?, subscribesOnServer: Bool,
                             privateFeedsOn: Bool) -> Bool {
        subscribesOnServer
            && PodcastSubscriptionSync.decide(reason: reason, includePrivate: privateFeedsOn, refreshMissed: 0) == .create
    }

    /// The same for a feed now: the switches of the podcast page and why
    /// the feed would stay home.
    @MainActor
    static func goesToServer(_ feedURL: String) -> Bool {
        goesToServer(reason: PodcastSubscriptions.homeReason(feedURL),
                     subscribesOnServer: AppStorageKeys.absPodcastsEnabledValue
                         && AppStorageKeys.boolValue(AppStorageKeys.podcastSubscribeToServer),
                     privateFeedsOn: AppStorageKeys.absPrivateFeeds(server: AppStorageKeys.string(AppStorageKeys.absSignedInServer) ?? ""))
    }
}
