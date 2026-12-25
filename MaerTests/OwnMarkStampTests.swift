// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The clock of this device is behind: a mark the person sets goes past
/// every stand this device has seen of the title, or the older one wins.
@MainActor
@Suite(.serialized, .ownStores)
struct OwnMarkStampTests {
    private let id = "rss:own-mark:\(UUID().uuidString)"
    private static let length: Double = 3_600
    /// A stand of another device, whose clock runs an hour ahead of this one.
    private static var ahead: Double { Date().timeIntervalSince1970 * 1000 + 3_600_000 }

    private func title(_ id: String) -> LibraryItem {
        LibraryItem(id: id, media: LibraryItemMedia(metadata: nil, duration: Self.length, chapters: nil, tracks: nil), addedAt: nil)
    }

    @Test("heard and not heard, from a list: the mark wins against the stand it answers", arguments: [true, false])
    func aMarkFromAList(played: Bool) {
        AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)
        let before = [played ? 1_200 : Self.length, Self.ahead, Self.length]
        ListeningStore.store(id, entry: before, epoch: nil)
        let pot = StandCarrierTests.RecordingCarrier()
        pot.held[id] = before
        let written = PodcastProgressStore.shared.setPlayed(title(id), played)
        #expect(written[1] > before[1], "the mark is dated before the stand it answers")
        PodcastCloudSync(carrier: pot, defaults: AppStorageKeys.store).reconcile()
        let place = played ? Self.length : 0
        #expect(ListeningStore.mark(id)?.position == place && pot.held[id]?.first == place)
    }

    @Test("the mark goes past the server's place of the same episode and past the stand under its other id")
    func theOtherIdOfTheEpisode() {
        let abs = "abspod:own-mark:\(UUID().uuidString)"
        let server = Self.ahead + 5_000
        ABSPodcastProvider.shared.testBridge(rss: id, abs: abs, progress: BookProgress(fraction: 0.5, isFinished: false, lastUpdate: server, currentTime: 1_800))
        defer { ABSPodcastProvider.shared.testBridge(rss: id, abs: abs, progress: nil) }
        ListeningStore.store(abs, entry: [1_800, server + 5_000, Self.length], epoch: nil)
        PodcastProgressStore.shared.setPlayed(title(id), true)
        #expect(podcastPlayState(for: title(id)) == .played, "the row shows the older place")
    }

    @Test("with a clock that is right the mark is of now")
    func theClockIsRight() {
        ListeningStore.store(id, entry: [1_200, 1_000, Self.length], epoch: nil)
        let now = Date().timeIntervalSince1970 * 1000
        let written = PodcastProgressStore.shared.setPlayed(title(id), true)
        #expect(written[1] >= now && written[1] < now + 60_000)
    }

    @Test("a stand taken away here goes to the pot past the one it answers")
    func takenAwayHere() {
        AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)
        let pot = StandCarrierTests.RecordingCarrier()
        let ahead = Self.ahead
        pot.held[id] = [1_200, ahead, Self.length]
        PodcastCloudSync(carrier: pot, defaults: AppStorageKeys.store).reconcile(changedId: id)
        #expect(pot.held[id]?.first == 0 && (pot.held[id]?[1] ?? 0) > ahead)
    }

    @Test("the listen log: taken back after a hearing dated ahead, the episode is gone from it")
    func theListenLog() {
        let ahead = Self.ahead
        let finished = [Self.length, ahead, Self.length]
        PodcastListenLog.shared.noteIfPlayed(guid: id, duration: Self.length, episodeTitle: "Episode", showTitle: "Show", feedURL: "", written: finished)
        #expect(PodcastListenLog.shared.entries[id]?.isPlayed == true, "the precondition: the log has the hearing")
        ListeningStore.store(id, entry: finished, epoch: nil)
        podcastSetPlayed(title(id), false, syncCloud: false)
        #expect(PodcastListenLog.shared.entries[id]?.isPlayed == false)
    }
}
#endif
