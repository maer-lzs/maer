// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// What a subscription leaves behind when it goes.
@MainActor
@Suite(.ownStores, .timeLimit(.minutes(1)))
struct SubscriptionDoorsTests {
    private static let paid = "https://doors.example/feed?token=secret"

    @Test("a stored address of a paid feed that left goes at the next start")
    func noPaidAddressLiesInTheSettings() throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let defaults = AppStorageKeys.store
        let aside = CorruptStore.asideKey(AppStorageKeys.podcastPaidTwin)
        for key in [AppStorageKeys.podcastPaidTwin, aside] { defaults.set(["feed:free": Self.paid], forKey: key) }
        _ = PodcastSubscriptions(fileURL: folder.file("podcast_subscriptions.json"), database: folder.database(),
                                 defaults: defaults, isTheApp: false)
        #expect(defaults.object(forKey: AppStorageKeys.podcastPaidTwin) == nil)
        #expect(defaults.object(forKey: aside) == nil, "the copy set aside keeps the address")
    }
}
#endif
