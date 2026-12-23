// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
@testable import Maer

/// The statistics name what they count, never show a key,
/// keep the duration on the right, and leave out what was barely heard.
struct StatsNamesTests {
    /// The cases live in `Fixtures/Shared/abos/show-names.json`, read by
    /// Swift and Kotlin alike: a show outside the subscriptions finds its
    /// name among the heard, a subscribed one its own, an unknown id none.
    nonisolated static let names = SharedCases.cases("show-names")

    @Test("shared cases: show-names carries three cases")
    func nameCasesLoaded() {
        #expect(Self.names.count == 3)
    }

    @Test("shared cases: showTitle answers each case as the file says", arguments: names)
    func showTitle(_ c: SharedCase) throws {
        let input = try c.value("input")
        let showId = try #require(input["showId"]?.string
                                  ?? input["showIdFromFeed"]?.string.map { "rss:\(PodcastIdentity.feedKey($0))" })
        let shows = try #require(input["shows"]?.array).map { show in
            PodcastShow(id: "feed:\(PodcastIdentity.feedKey(show["idFromFeed"]?.string ?? ""))",
                        title: show["title"]?.string ?? "", author: nil, artworkURL: nil,
                        description: nil, feedURL: show["feedURL"]?.string ?? "", episodes: [])
        }
        let heard = try #require(input["heard"]?.array).map {
            (feedURL: $0["feedURL"]?.string ?? "", title: $0["title"]?.string ?? "")
        }
        #expect(PodcastIdentity.showTitle(for: showId, in: shows, heard: heard) == c["expect"]?.string, "\(c.slug)")
    }

    @Test("a station that dropped out of Listen Again keeps its name from Most Played")
    func aStationOutOfListenAgainKeepsItsName() {
        let name = "stats-names-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let station = RadioStation(id: "radio:rb:960e", name: "Deutschlandfunk", streamURL: "https://s/dlf")
        RadioStore.recordPlay(station, defaults: defaults)
        #expect(RadioStore.station(forId: station.id, defaults: defaults) == nil,
                "Wieder hoeren kennt ihn nicht, das ist der gemessene Fall")
        #expect(RadioStore.stationName(forId: station.id, defaults: defaults) == "Deutschlandfunk")
        #expect(RadioStore.stationName(forId: "radio:rb:none", defaults: defaults) == nil)
    }

    @Test("under a minute nothing appears in most heard and takes no place")
    @MainActor func nothingUnderAMinute() throws {
        #expect(StatsView.shortest == 60)
        // The limit leaves room, so only the floor can keep the 59 out.
        let shows = ListeningByClass.top(["a": 59, "b": 60, "c": 0, "d": 500], limit: 3,
                                         atLeast: Double(StatsView.shortest))
        #expect(shows.map(\.id) == ["d", "b"])
        // A database of its own: the default is the app's shared one, where
        // other suites leave items (measured: "loadfail-…" from FailedLoadTests).
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("stats-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let stats = ListeningStatsStore(carrier: KeyValueStatsCarrier(store: InMemoryCloudStore()),
                                        database: MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path),
                                        history: ListeningStatsSyncTests.RecordingHistory())
        for (id, seconds) in [("radio:rb:a", 20), ("radio:rb:b", 3600), ("radio:rb:c", 60)] {
            stats.addSeconds(seconds, itemId: id)
        }
        #expect(stats.topItems(limit: 3, atLeast: StatsView.shortest, matching: ListeningClasses.isLive)
            .map(\.id) == ["radio:rb:b", "radio:rb:c"],
                "der Sender mit 0 Min. steht nicht da und verdraengt keinen")
    }

    @Test("the page lists shows and stations of a minute and more, each with a name and never with its id")
    @MainActor func thePageWiresTheRules() throws {
        let stats = OwnStats.make()
        for (id, seconds) in [("rss:known:1", 40), ("rss:known:2", 30), ("rss:short:1", 59), ("rss:nameless:1", 900),
                              ("radio:rb:kept", 3_600), ("radio:rb:gone", 60), ("radio:rb:short", 59), ("abs-book", 5_000)] {
            stats.addSeconds(seconds, itemId: id)
        }
        var asked: [String: [String]] = [:]
        let shows = StatsView.topShows(of: stats) { showId, episodeIds in
            asked[showId] = episodeIds.sorted()
            return showId == "rss:known" ? "Sendung" : nil
        }
        // A show without a name is no row, so one unknown show cannot sum
        // what nobody can tell apart; its episodes were asked for the name.
        #expect(shows.map(\.title) == ["Sendung"])
        #expect(shows.map(\.seconds) == [70], "the show does not sum its episodes")
        #expect(asked["rss:known"] == ["rss:known:1", "rss:known:2"], "the episodes do not reach the name")
        #expect(asked["rss:nameless"] == ["rss:nameless:1"])
        #expect(asked["rss:short"] == nil, "a show under a minute was asked for its name")

        #expect(StatsView.topStations(of: stats).map(\.id) == ["radio:rb:kept", "radio:rb:gone"])
        let own = OwnDefaults()
        defer { own.remove() }
        RadioStore.recordPlay(RadioStation(id: "radio:rb:kept", name: "Deutschlandfunk", streamURL: "https://s/dlf"),
                              defaults: own.defaults)
        #expect(StatsView.stationName("radio:rb:kept", in: own.defaults) == "Deutschlandfunk")
        #expect(StatsView.stationName("radio:rb:gone", in: own.defaults) == String(localized: "Unknown Station"))
    }

    @Test("a show's name comes from every stock: the shows owned, the listen log and the episodes heard while browsing")
    @MainActor func everyStockNamesAShow() {
        func feed(_ name: String) -> String { "https://feeds.example.org/\(name)" }
        func id(_ name: String) -> String { "rss:\(PodcastIdentity.feedKey(feed(name)))" }
        func show(_ name: String) -> PodcastShow {
            PodcastShow(id: "feed:\(PodcastIdentity.feedKey(feed(name)))", title: "Sendung \(name)", author: nil,
                        artworkURL: nil, description: nil, feedURL: feed(name),
                        episodes: [PodcastEpisode(guid: "\(id(name)):1", title: "Folge", audioURL: feed(name) + "/1.mp3",
                                                  pubDate: 0, duration: 600)])
        }
        let log = PodcastListenLog(database: OwnDatabase.make(), identity: { nil })
        log.noteIfPlayed(guid: "\(id("log")):1", duration: 600, episodeTitle: "Folge", showTitle: "Sendung log",
                         feedURL: feed("log"), written: [600, 1_700_000_000_000, 600])
        let own = OwnDefaults()
        defer { own.remove() }
        let browsed = BrowsedEpisodes()
        browsed.remember(show: show("browsed"))
        browsed.keepListened(guid: "\(id("browsed")):1", defaults: own.defaults)
        func name(_ stock: String) -> String? {
            PodcastShowSources.knownTitle(forShowId: id(stock), owned: [show("owned")], log: log,
                                          browsed: browsed, in: own.defaults)
        }
        #expect(name("owned") == "Sendung owned")
        #expect(name("log") == "Sendung log", "the listen log does not name its show")
        #expect(name("browsed") == "Sendung browsed", "an episode heard while browsing does not name its show")
        #expect(name("nobody") == nil)
    }

    /// The size a view takes within a width.
    @MainActor private static func size(_ view: some View, at type: DynamicTypeSize, width: CGFloat) -> CGSize {
        UIHostingController(rootView: view.environment(\.dynamicTypeSize, type))
            .sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
    }

    @Test("the duration stands beside the name in its whole width, and below it in the sizes for accessibility")
    @MainActor func theDurationKeepsItsPlace() {
        let duration = "123 Std. 45 Min."
        let row = StatsRankedRow(name: "Lied", duration: duration)
        func line(_ type: DynamicTypeSize) -> CGFloat {
            Self.size(Text(verbatim: "Lied").lineLimit(1), at: type, width: 2_000).height
        }
        #expect(Self.size(row, at: .large, width: 2_000).height < 1.5 * line(.large), "the duration left the line of the name")
        #expect(Self.size(row, at: .accessibility3, width: 2_000).height > 1.9 * line(.accessibility3),
                "the duration does not stand below the name")
        // A place narrower than the duration itself does not wrap it: the
        // row stays as high as one line.
        let time = Self.size(Text(verbatim: duration).monospacedDigit().fixedSize(), at: .large, width: 2_000).width
        #expect(Self.size(StatsRankedRow(name: "L", duration: duration), at: .large, width: time * 0.7).height
                < 1.5 * line(.large), "the duration wraps beside the name")
    }
}
#endif
