// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Every whole number the app makes from a number of a server, a file or
/// another device asks `WholeNumber`; one it cannot count is none, and the
/// place says what stands instead.
struct WholeNumberRestTests {
    @Test("a log line says -1 for a number it cannot count, and cuts a decimal as before")
    func aLogLineSaysMinusOne() {
        #expect(WholeNumber.logged(1e30) == -1)
        #expect(WholeNumber.logged(.infinity) == -1)
        #expect(WholeNumber.logged(.nan) == -1)
        #expect(WholeNumber.logged(12.7) == 12)
    }

    @Test("the skip intervals come through their door: only the offered choices, else the standard", .ownStores)
    func theSkipIntervalComesThroughTheDoor() {
        for odd in [1e30, 7.0, -30.0, Double.infinity] {
            AppStorageKeys.set(odd, for: AppStorageKeys.skipInterval)
            AppStorageKeys.set(odd, for: AppStorageKeys.musicSkipInterval)
            #expect(AppStorageKeys.skipIntervalValue == 30, "\(odd)")
            #expect(AppStorageKeys.musicSkipIntervalValue == 10, "\(odd)")
        }
        AppStorageKeys.set(60.0, for: AppStorageKeys.skipInterval)
        AppStorageKeys.set(5.0, for: AppStorageKeys.musicSkipInterval)
        #expect(AppStorageKeys.skipIntervalValue == 60, "an offered choice stays")
        #expect(AppStorageKeys.musicSkipIntervalValue == 5)
    }

    @Test("an integer from the sync or the stored settings is whole or dropped, never cut silently", .ownStores)
    func aCarriedIntegerIsWholeOrNone() {
        #expect(MaerSyncChoiceWire.untagged(["i": NSNumber(value: 1e30)]) == nil, "dropped, not cut")
        #expect(MaerSyncChoiceWire.untagged(["i": NSNumber(value: 42)]) == .int(42))
        #expect(MaerSyncChoiceWire.untagged(["i": NSNumber(value: 1_733_300_000_000 as Int64)]) == .int(1_733_300_000_000),
                "a time in ms stays exact")
        let key = "wholeNumberRest"
        AppStorageKeys.set(1e30, for: key)
        #expect(AppStorageKeys.int(key) == nil)
        AppStorageKeys.set(12, for: key)
        #expect(AppStorageKeys.int(key) == 12)
        #expect(WholeNumber.of(NSNumber(value: Double.nan)) == nil)
        #expect(WholeNumber.of(NSNumber(value: Int64.max)) == Int(Int64.max), "an integer stays exact")
    }

    // The witnesses below call the places with numbers that stopped the app
    // before; they stand in the green commit, since in the red one each
    // would stop the run instead of failing.

    @Test("every place that shows a number from outside gives its fallback, none stops")
    @MainActor
    func everyServerValueSurvives() throws {
        for huge in [1e30, -1e30, Double.infinity, Double.nan] {
            #expect(ClockText.position(huge) == "0:00", "\(huge)")
            #expect(PlaylistPresentation.knownSeconds(huge) == nil, "\(huge)")
            #expect(ClockText.position(huge) == "0:00", "\(huge)")
            #expect(DriveModeView.elapsedText(huge) == DriveModeView.elapsedText(0), "\(huge)")
            #expect(DriveModeView.remainingText(time: 0, duration: huge) == DriveModeView.remainingText(time: 0, duration: 0), "\(huge)")
            #expect(ProgressDiagnosis.whole(huge) == "?", "\(huge)")
        }
        #expect(ChapterEntryRules.ms(1e300) == -1)
        #expect(MusicAlbumView.duration(1e30) == "")
        #expect(MusicAlbumView.duration(185) == "3:05", "an ordinary length as before")
        let states = PocketCastsAPI.episodeStates(from: Data(#"{"episodes":[{"uuid":"e1","playingStatus":1e30}]}"#.utf8))
        #expect(states == nil, "a status the device cannot count makes the answer unreadable, as a missing one does")
        let suite = "wholeNumberRest-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["k-odd": [1e30, 0, 0, 1e30], "k-ok": [2.0, 1, 2, 404]], forKey: AppStorageKeys.podcastFeedRefusals)
        let refusals = FeedRefusal.all(defaults: defaults)
        #expect(refusals["k-odd"] == nil, "a record the device cannot count is skipped")
        #expect(refusals["k-ok"]?.count == 2 && refusals["k-ok"]?.status == 404)
    }

    @Test("nothing goes out to a server without a whole number")
    func nothingGoesOutWithoutAWholeNumber() {
        #expect(throws: (any Error).self) { try JellyfinClient.userDataBody(seconds: 1e30, isFinished: false) }
        #expect((try? JellyfinClient.userDataBody(seconds: 12, isFinished: false)) != nil, "an ordinary position is written")
        #expect(!BookmarkQueue.sameSecond(1e30, 1e30), "two times the device cannot count name no bookmark")
        #expect(BookmarkQueue.sameSecond(12.3, 12.9), "whole seconds as before")
    }

    @Test("a date far beyond, and a time in ms beyond Int, give a number or none, never a stop")
    func aYearFarBeyond() {
        let now = Date(timeIntervalSince1970: 1_764_800_000)
        let far = HostCourtesyRule.seconds(fromRetryAfter: "Wed, 21 Oct 99999 07:28:00 GMT", now: now)
        #expect(far == nil || (far ?? 0) > 0, "\(String(describing: far))")
        #expect(HostCourtesyRule.seconds(fromRetryAfter: "120", now: now) == 120)
        #expect(WholeNumber.logged(1e30 * 1000) == -1, "a pubDate in ms beyond Int in the log line")
    }
}
#endif
