// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// One switch, two names, and the fence says which site may read which.
///
/// The setting decides whether anything travels between a person's own
/// devices. Its key is called `podcastICloudSync` and cannot be renamed
/// (renaming resets everyone's setting), so the NAME says iCloud while the
/// MEANING has been "sync at all" since the service became a carrier. That
/// gap is not theoretical: it misled a careful reader into concluding from
/// the key's name that the playback claim depends on iCloud, which it does
/// not, and into writing that conclusion down as a measurement.
///
/// So: a carrier that really means Apple reads `podcastICloudSyncEnabled`.
/// Everything ABOVE a carrier reads `syncAcrossDevicesEnabled`, the same
/// value under the name of the question it answers. The stock may only
/// fall.
struct PodcastICloudSwitchFenceTests {
    /// The runners and the one diagnosis above the carriers. Each asks the
    /// door, and none of them may read the Apple name: their question is
    /// "does anything travel", not "is iCloud on".
    nonisolated static let aboveTheCarriers = [
        "PlaybackClaimSync.swift", "PodcastCloudSync.swift", "MaerPlaylistCloudSync.swift",
        "ListeningStats.swift", "UserChoiceCloudSync.swift", "RadioView.swift",
        "FeedAuthSync.swift",
    ]

    /// Non-comment lines that contain the token.
    nonisolated static func lines(naming token: String, in text: String) -> Int {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                return !trimmed.hasPrefix("//") && trimmed.contains(token)
            }.count
    }

    @Test("the door passes the same value on in every state of the switch, never touched means on", .ownStores,
          arguments: [nil, true, false] as [Bool?])
    func theDoorForwardsTheSameValue(_ chosen: Bool?) {
        AppStorageKeys.set(chosen, for: AppStorageKeys.podcastICloudSync)
        #expect(AppStorageKeys.podcastICloudSyncEnabled == (chosen ?? true))
        #expect(AppStorageKeys.syncAcrossDevicesEnabled == (chosen ?? true))
    }
}
#endif
