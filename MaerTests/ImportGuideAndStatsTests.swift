// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Four faults of the import guides and the statistics. A guide's title
/// that is a word and not a brand is translated; Spotify, which gives
/// nothing to import, is no guide. The shows of the statistics count from
/// the same measured seconds as Total, so their sum never stands above it,
/// and a show nobody can name is no row.
struct ImportGuideAndStatsTests {
    // MARK: The guides

    /// The titles that are names of apps and stay as they are.
    static let brands: Set<String> = ["Apple Podcasts", "Overcast", "AntennaPod", "Pocket Casts"]

    @Test("a title that is a word comes from the catalog, translated; the others are brands", .needsTheSources)
    func titlesAreTranslated() throws {
        for guide in ImportGuide.allCases where guide != .otherOPML {
            #expect(Self.brands.contains(guide.title), "\(guide.title) is no brand and not translated")
        }
        // On an English host the key and its text read the same.
        try #require(String(localized: "Other apps (OPML)") != "Other apps (OPML)", "the host speaks English, the case measures nothing")
        #expect(ImportGuide.otherOPML.title == String(localized: "Other apps (OPML)"), "a title that is a word stands as written")
        let entries = try StringCatalogOrderTests.entries()
        let languages = entries["Other apps (OPML)"]?["localizations"] as? [String: Any] ?? [:]
        for language in ["de", "fr"] {
            let unit = (languages[language] as? [String: Any])?["stringUnit"] as? [String: Any]
            #expect(unit?["state"] as? String == "translated", "\(language)")
            #expect((unit?["value"] as? String ?? "Other apps (OPML)") != "Other apps (OPML)", "\(language)")
        }
    }

    @Test("Spotify is no guide: five sources, and its sentence left the catalog", .needsTheSources)
    func spotifyIsGone() throws {
        #expect(ImportGuide.allCases.map(\.rawValue) == ["applePodcasts", "overcast", "antennaPod", "pocketCasts", "otherOPML"])
        let entries = try StringCatalogOrderTests.entries()
        #expect(entries.keys.allSatisfy { !$0.hasPrefix("Spotify offers no export") })
    }

    // MARK: The statistics

    /// A day of listening as the player's tick writes it: each second to
    /// the day and to the title.
    static func listened(_ items: [String: Int]) -> ListeningStatsData {
        var data = ListeningStatsData()
        for (item, seconds) in items {
            data.secondsPerDay["2026-11-25", default: 0] += seconds
            data.secondsPerItem[item, default: 0] += seconds
        }
        return data
    }

    @Test("the shows count from the measured seconds: their sum stands at most at Total, a stored position alone counts nothing")
    func sumAtMostTotal() {
        var data = Self.listened(["rss:a:1": 3_600, "rss:a:2": 1_800, "abspod:b:9": 600, "sub:song:1": 900])
        // Another device's radio counts in Total and is no show.
        data.secondsPerDay["2026-11-24", default: 0] += 7_200
        let total = data.secondsPerDay.values.reduce(0, +)
        let shows = ListeningByClass.shows(seconds: data.secondsPerItem,
                                           showId: AppStorageKeys.podcastShowId(forEpisodeId:))
        #expect(shows == ["rss:a": 5_400, "abspod:b": 600])
        #expect(shows.values.reduce(0, +) <= Double(total))
        // The positions of the old way said 176 hours for a show heard
        // elsewhere; they are no listening here and count nothing.
        let positions: [String: [Double]] = ["rss:c:1": [633_600, 700_000]]
        #expect(ListeningByClass.shows(positions: positions, showId: AppStorageKeys.podcastShowId(forEpisodeId:))["rss:c"] == 633_600,
                "the old way, still the recommendations' seed")
        #expect(shows["rss:c"] == nil)
    }

    @Test("a show nobody can name is no row and takes no place among the five; one its episode names stands with that name")
    func unnamedIsNoRow() {
        let seconds: [String: Double] = ["rss:gone": 633_600, "rss:a": 7_200, "rss:b": 3_600, "abspod:c": 1_800,
                                         "rss:d": 900, "rss:e": 600, "rss:f": 120]
        let names = ["rss:a": "Alpha", "rss:b": "Beta", "rss:d": "Delta", "rss:e": "Echo", "rss:f": "Foxtrot"]
        let episodeNames = ["abspod:c": "Charlie"]
        let rows = ListeningByClass.namedTop(seconds, limit: 5, atLeast: 60) { id in
            names[id] ?? episodeNames[id]
        }
        #expect(rows.map(\.title) == ["Alpha", "Beta", "Charlie", "Delta", "Echo"])
        #expect(!rows.contains { $0.id == "rss:gone" })
        #expect(ListeningByClass.namedTop(["rss:a": 30], limit: 5, atLeast: 60) { _ in "Alpha" }.isEmpty,
                "below a minute stays out")
    }

    @Test("the rows of the statistics: the measured seconds per show, each named from its heard episodes, a barely heard one left out")
    func statsAskTheMeasure() {
        var asked: [String: [String]] = [:]
        let rows = ListeningByClass.topShows(seconds: ["rss:a:1": 3_600, "rss:a:2": 1_800, "abspod:b:9": 600, "rss:c:1": 59, "rss:d:1": 90,
                                                       "sub:song:1": 9_000],
                                             limit: 2, atLeast: 60) { show, episodes in
            asked[show] = episodes.sorted()
            return ["rss:a": "Alpha", "abspod:b": "Beta", "rss:c": "Barely", "rss:d": "Delta"][show]
        }
        #expect(rows.map(\.title) == ["Alpha", "Beta"] && rows.map(\.seconds) == [5_400, 600])
        #expect(asked["rss:a"] == ["rss:a:1", "rss:a:2"] && asked["rss:c"] == nil)
    }

    /// Over Mär Sync the seconds of every title travel, over iCloud only
    /// the stations'.
    @Test("the line below the shows names this device only where the seconds of the titles stay on it")
    func theFooterNamesTheDevice() {
        #expect(ListeningByClass.showsFooter(itemsTravel: true)
                == String(localized: "Measured while you listen in Mär, from when it began counting."))
        #expect(ListeningByClass.showsFooter(itemsTravel: false)
                == String(localized: "Measured while you listen in Mär on this device, from when it began counting."))
    }

    @Test("the line below the stations names all devices only while the devices sync")
    func theStationsFooterFollowsTheSwitch() {
        #expect(ListeningByClass.stationsFooter(stationsTravel: true)
                == String(localized: "Measured while playing, on all your devices."))
        #expect(ListeningByClass.stationsFooter(stationsTravel: false)
                == String(localized: "Measured while you listen in Mär on this device, from when it began counting."))
    }

    @Test("the store says whether the stations travel by the switch of the devices", .ownStores)
    func theSwitchDecidesForTheStations() {
        let stats = OwnStats.make()
        AppStorageKeys.set(false, for: AppStorageKeys.podcastICloudSync)
        #expect(!stats.stationsTravel)
        AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)
        #expect(stats.stationsTravel)
    }

    @Test("a position that is no finite number counts nothing for its show")
    func aPositionThatIsNoNumberCountsNothing() {
        let positions: [String: [Double]] = [
            "rss:show:1": [100, 1], "rss:show:2": [.nan, 1], "rss:show:3": [.infinity, 1],
        ]
        let shows = ListeningByClass.shows(positions: positions, showId: { _ in "show" })
        #expect(shows["show"] == 100)
    }

    @Test("a clock set back saves at once; thirty seconds still count")
    func aClockSetBackSavesAtOnce() {
        #expect(ListeningStatsStore.saveDue(now: 100, last: 200))
        #expect(!ListeningStatsStore.saveDue(now: 229, last: 200))
        #expect(ListeningStatsStore.saveDue(now: 230, last: 200))
    }

    /// The first seconds are written at once, those right after wait for the
    /// thirty seconds: a start over the same rows reads the first alone.
    @Test("adding seconds writes at most once in thirty seconds")
    @MainActor
    func addSecondsAsksTheRule() async {
        let database = OwnDatabase.make()
        let stats = ListeningStatsStore(carrier: OwnStats.StillCarrier(), database: database)
        stats.addSeconds(5, itemId: "rss:a:1")
        await stats.awaitPendingWrites()
        stats.addSeconds(3, itemId: "rss:a:1")
        await stats.awaitPendingWrites()
        #expect(stats.itemSeconds { _ in true } == ["rss:a:1": 8])
        let restarted = ListeningStatsStore(carrier: OwnStats.StillCarrier(), database: database)
        #expect(restarted.itemSeconds { _ in true } == ["rss:a:1": 5])
    }
}
#endif
