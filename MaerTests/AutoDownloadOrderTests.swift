// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// "In order" fetches from where the listener is, the settings sheet
/// writes only what changed, and a run says which direction it read.
struct AutoDownloadOrderTests {
    /// The cases live in `Fixtures/Shared/abos/auto-download-order.json`, read
    /// by Swift and Kotlin alike: the measured case (726 episodes, at 100),
    /// one episode out of the row is not the place, the anchor's gap, and
    /// the edges (no mark, a skipped episode, a download, all heard).
    nonisolated static let order = SharedCases.cases("auto-download-order")

    /// The episodes e1 to eN, pubDate = number, as the file names them.
    private static func episodes(_ value: JSONValue?) -> [PodcastAutoDownloadRules.Candidate] {
        (1...max(1, value?["count"]?.int ?? 1)).map { .init(guid: "e\($0)", pubDate: Double($0)) }
    }

    @Test("shared cases: auto-download-order carries thirteen cases")
    func orderCasesLoaded() {
        #expect(Self.order.count == 13)
    }

    @Test("shared cases: In order answers per case as the file says", arguments: order)
    func nextInOrder(_ c: SharedCase) throws {
        let input = try c.value("input")
        switch c.ask {
        case "nextInOrder":
            let played = Set(input["played"]?.strings ?? [])
            let started = Set(input["started"]?.strings ?? [])
            let local = Set(input["local"]?.strings ?? [])
            let picked = PodcastAutoDownloadRules.nextInOrder(
                Self.episodes(input["episodes"]), isPlayed: { played.contains($0) },
                isStarted: { started.contains($0) }, isDownloaded: { local.contains($0) },
                limit: try #require(input["limit"]?.int))
            #expect(picked == c["expect"]?.strings, "\(c.slug)")
            for forbidden in c["mustNotContain"]?.strings ?? [] {
                #expect(!picked.contains(forbidden), "\(c.slug): \(forbidden)")
            }
        case "anchorIndex":
            let marked = try #require(input["marked"]?.array).compactMap(\.bool)
            #expect(PodcastAutoDownloadRules.anchorIndex(marked: marked) == c["expect"]?.int, "\(c.slug)")
        default:
            Issue.record("\(c.slug): unknown ask \(c.ask)")
        }
    }

    @Test("started means half a minute, as in Continue Listening: ten seconds of an episode move no run in order, half a minute does")
    @MainActor
    func begunMeansHalfAMinute() async {
        #expect(PodcastAutoDownloadRules.startedAtLeast == 30)
        #expect(PodcastAutoDownloadRules.runGap == 3)
        #expect(!PodcastAutoDownloadRules.isStarted(.inProgress(fraction: 0.02, remaining: 590), duration: 600))
        #expect(PodcastAutoDownloadRules.isStarted(.inProgress(fraction: 0.05, remaining: 570), duration: 600))
        #expect(!PodcastAutoDownloadRules.isStarted(.played, duration: 600))
        // The episodes of the show are a minute long, `e[4]` is the oldest.
        for (heard, first) in [(10.0, 4), (30.0, 2)] {
            let s = AutoDownloadByHandTests.Show(keep: 1, direction: .inOrder)
            defer { s.end() }
            let disk = AutoDownloadByHandTests.Disk()
            await s.run(disk, state: {
                $0.id == s.e[2] ? .inProgress(fraction: heard / 60, remaining: 60 - heard) : .unplayed
            })
            #expect(disk.asked == [s.e[first]], "\(heard) s into the third: \(disk.asked)")
        }
    }

    @Test("the half minute is read at its one place", .needsTheSources)
    func theHalfMinuteHasOnePlace() {
        let spelled = SourceText.sourceTexts().filter { SourceText.stripped($0.text).contains("startedAtLeast") }.map(\.name)
        #expect(spelled == ["PodcastAutoDownloadRules.swift"], "\(spelled)")
    }

    @Test("a field of the sheet writes a change once and nothing for the value the store holds")
    @MainActor
    func theSheetWritesOnlyChanges() {
        var rates: [Float?] = []
        for (new, stored) in [(1.5, 1.5), (nil, nil), (1.5, nil), (nil, 1.5)] as [(Float?, Float?)] {
            PodcastShowSettingsSheet.writeChange(new, stored: stored) { rates.append($0) }
        }
        #expect(rates == [1.5, nil], "written: \(rates)")
        var switches: [Bool] = []
        PodcastShowSettingsSheet.writeChange(true, stored: true) { switches.append($0) }
        #expect(switches.isEmpty, "filling the sheet wrote")
        PodcastShowSettingsSheet.writeChange(false, stored: true) { switches.append($0) }
        #expect(switches == [false])
    }

    /// The count stays on this device, so no pick here travels.
    @Test("Sheet: a pick in a field is stored once, the stored value again writes nothing, and no value follows all shows again", .ownStores)
    @MainActor
    func aPickWritesOnlyAChange() {
        let showId = "feed:pick", field = PodcastGeneralField.keepDownloaded
        #expect(!field.choose(nil, showId: showId), "a show that follows all shows was written")
        _ = field.choose(field.general, showId: showId)
        #expect(field.stored(showId) == nil, "the value for all shows became the show's own")
        #expect(field.choose("10", showId: showId) && field.stored(showId) == "10")
        #expect(!field.choose("10", showId: showId), "the stored value was written again")
        #expect(field.choose(nil, showId: showId) && field.stored(showId) == nil, "the show does not follow all shows again")
    }

    @Test("Measurement: the run says per show its direction, count, cutoff, what it fetched and let go")
    @MainActor
    func theRunSaysWhatItRead() async {
        let s = AutoDownloadByHandTests.Show(keep: 2, direction: .inOrder)
        defer { s.end() }
        s.settings.defaults.set(1_000.0, forKey: "podcastAutoDownloadSince.\(s.show.id)")
        await s.run(AutoDownloadByHandTests.Disk())
        #expect(s.lines.said == ["AUTODOWNLOAD show=\(s.show.id) direction=inOrder keep=2 since=1000000 own=0 fetch=2 drop=0 oldest=4996000 newest=4997000"],
                "\(s.lines.said)")
    }

    @Test("the report's line names the state of the automation and where each value comes from")
    @MainActor
    func theReportNamesTheState() {
        let own = OwnDefaults()
        defer { own.remove() }
        let line = { PodcastAutoDownload.stateLine("feed:witness", defaults: own.defaults, format: { "t\(Int($0))" }) }
        #expect(line() == "Auto download on this device: off (for all shows), direction newest (for all shows), keep 3, newest since -")
        // The value of an older build reads as on plus its direction, and
        // the line says where the direction came from.
        own.defaults.set("inOrder", forKey: "podcastAutoDownloadMode.feed:witness")
        own.defaults.set(true, forKey: PodcastAutoDownload.flagKey("feed:witness"))
        own.defaults.set(5, forKey: PodcastAutoDownload.keepKey("feed:witness"))
        own.defaults.set(42.0, forKey: "podcastAutoDownloadSince.feed:witness")
        #expect(line() == "Auto download on this device: on (chosen), direction inOrder (from the older setting), keep 5, newest since t42")
        own.defaults.set("newest", forKey: PodcastAutoDownload.directionKey("feed:witness"))
        #expect(line().contains("direction newest (chosen)"), "\(line())")
    }

    /// A library server's shows of a witness's own.
    @MainActor
    private static func server() -> ABSPodcastProvider {
        ABSPodcastProvider(upNext: nil, known: ABSKnownEpisodes(database: nil),
                           heldUnfinished: HeldUnfinished(database: nil, kind: .absEpisodes))
    }

    /// Episodes 1 to 5 of one show, ten minutes each, pubDate = number.
    private static func showEpisodes(key: String) -> [PodcastEpisode] {
        (1...5).map { PodcastEpisode(guid: "rss:\(key):\($0)", title: "Folge \($0)",
                                     audioURL: "https://feeds.example/\($0).mp3",
                                     pubDate: Double($0), duration: 600) }
    }

    @Test("one show, two verdicts, two answers: locally unplayed, shared played, in both directions")
    func oneShowTwoJudgementsTwoAnswers() {
        let episodes = Self.showEpisodes(key: "k")
        let local: (PodcastEpisode) -> EpisodePlayState = { _ in .unplayed }
        let shared: (PodcastEpisode) -> EpisodePlayState = { $0.guid.hasSuffix(":1") || $0.guid.hasSuffix(":2") ? .played : .unplayed }
        let ids = { (numbers: [Int]) in numbers.map { "rss:k:\($0)" } }
        #expect(PodcastAutoDownloadRules.wanted(episodes, direction: .inOrder, since: 0, state: local) == ids([1, 2, 3, 4, 5]))
        #expect(PodcastAutoDownloadRules.wanted(episodes, direction: .inOrder, since: 0, state: shared) == ids([3, 4, 5]))
        #expect(PodcastAutoDownloadRules.wanted(episodes, direction: .newest, since: 0, state: local) == ids([5, 4, 3, 2, 1]))
        #expect(PodcastAutoDownloadRules.wanted(episodes, direction: .newest, since: 0, state: shared) == ids([5, 4, 3]))
        #expect(PodcastAutoDownloadRules.wanted(episodes, direction: .newest, since: 4, state: shared) == ids([5, 4]), "the cutoff still holds")
        #expect(PodcastAutoDownloadRules.protects(.inProgress(fraction: 0.01, remaining: 594)), "any begun state protects")
        #expect(!PodcastAutoDownloadRules.protects(.unplayed))
        #expect(!PodcastAutoDownloadRules.protects(.played))
    }

    /// The other way round: heard here, begun on the server later. The
    /// shared judgement takes the newer state, so the run fetches and keeps
    /// the episode the person is in, where the local one let it go.
    @Test("Opposite direction: locally played, started on the server and newer, the shared verdict takes the newer state")
    @MainActor
    func heardHereBegunOnTheServerLater() throws {
        let key = "witness\(UUID().uuidString.prefix(8))"
        let episodes = Self.showEpisodes(key: key)
        let third = episodes[2]
        let absId = "abspod:\(key):3"
        let now = Date().timeIntervalSince1970 * 1000
        let own = OwnDefaults()
        defer { own.remove() }
        let server = Self.server()
        ListeningStore.store(third.guid, entry: [ProgressMark.playedSentinel, now - 3_600_000], in: own.defaults)
        server.testBridge(rss: third.guid, abs: absId,
                          progress: BookProgress(fraction: 0.5, isFinished: false, lastUpdate: now, currentTime: 300))
        let item = podcastLibraryItem(show: PodcastShow(id: "feed:\(key)", title: "Morgen", author: nil, artworkURL: nil,
                                                        description: nil, feedURL: "https://feeds.example/\(key).xml",
                                                        episodes: episodes),
                                      episode: third)
        let localThird = PodcastProgressStore.shared.state(guid: third.guid, duration: third.duration, defaults: own.defaults)
        let sharedThird = podcastPlayState(for: item, server: server, defaults: own.defaults)
        #expect(localThird == .played, "the precondition: heard on this device")
        guard case .inProgress = sharedThird else {
            Issue.record("the shared judgement takes the newer server state, said \(sharedThird)")
            return
        }
        let local: (PodcastEpisode) -> EpisodePlayState = { $0.guid == third.guid ? localThird : .unplayed }
        let shared: (PodcastEpisode) -> EpisodePlayState = { $0.guid == third.guid ? sharedThird : .unplayed }
        #expect(PodcastAutoDownloadRules.wanted(episodes, direction: .inOrder, since: 0, state: local) == [episodes[3].guid, episodes[4].guid])
        #expect(PodcastAutoDownloadRules.wanted(episodes, direction: .inOrder, since: 0, state: shared) == [third.guid, episodes[3].guid, episodes[4].guid])
        #expect(PodcastAutoDownloadRules.protects(sharedThird), "the run keeps its own download of it")
        #expect(!PodcastAutoDownloadRules.protects(localThird))
    }

    /// Heard under the episode's server id only: the mark stands under its
    /// `abspod:` id, the feed episode has none. The shared judgement reads
    /// the newest mark across the bridge, so the run skips the episode.
    @Test("a mark only under the identifier of the version on the server: the shared verdict sees it, the run skips the episode")
    @MainActor
    func aMarkUnderTheServerIdCounts() throws {
        let key = "witness\(UUID().uuidString.prefix(8))"
        let episodes = Self.showEpisodes(key: key)
        let second = episodes[1]
        let absId = "abspod:\(key):2"
        let now = Date().timeIntervalSince1970 * 1000
        let own = OwnDefaults()
        defer { own.remove() }
        let server = Self.server()
        ListeningStore.store(absId, entry: [ProgressMark.playedSentinel, now], in: own.defaults)
        server.testBridge(rss: second.guid, abs: absId,
                          progress: BookProgress(fraction: 0, isFinished: false,
                                                 lastUpdate: now - 7_200_000, currentTime: 0))
        let item = podcastLibraryItem(show: PodcastShow(id: "feed:\(key)", title: "Morgen", author: nil, artworkURL: nil,
                                                        description: nil, feedURL: "https://feeds.example/\(key).xml",
                                                        episodes: episodes),
                                      episode: second)
        #expect(PodcastProgressStore.shared.state(guid: second.guid, duration: second.duration, defaults: own.defaults) == .unplayed,
                "the precondition: the feed episode holds no mark of its own")
        let sharedSecond = podcastPlayState(for: item, server: server, defaults: own.defaults)
        #expect(sharedSecond == .played, "the shared judgement reads the mark under the server id, said \(sharedSecond)")
        let shared: (PodcastEpisode) -> EpisodePlayState = { $0.guid == second.guid ? sharedSecond : .unplayed }
        #expect(PodcastAutoDownloadRules.wanted(episodes, direction: .newest, since: 0, state: shared)
                == [episodes[4].guid, episodes[3].guid, episodes[2].guid, episodes[0].guid])
    }

    /// That the judgement a run asks is the shared one, with the marks of a
    /// server, is held by `DecisionPlacesFenceTests`: the run asks the app's
    /// own server, which no case fills.
    @Test("the run asks its judgement once per episode, and a mark in the settings of the run moves it")
    @MainActor
    func theRunAsksTheSharedJudgementOnce() async {
        let s = AutoDownloadByHandTests.Show(keep: 1)
        defer { s.end() }
        var asked: [String] = []
        // Nothing owned and no Wi-Fi: no deletion and no fetch asks again.
        await s.run(AutoDownloadByHandTests.Disk(), wifi: false, state: { asked.append($0.id); return .unplayed })
        #expect(asked.sorted() == s.e.sorted(), "one judgement per episode: \(asked)")

        let live = AutoDownloadByHandTests.Show(keep: 1)
        defer { live.end() }
        ListeningStore.store(live.e[0], entry: [60, 1_000, 60], in: live.settings.defaults)
        let disk = AutoDownloadByHandTests.Disk()
        await live.run(disk, state: nil)
        #expect(disk.asked == [live.e[1]], "the newest is heard, and the run asked for \(disk.asked)")
    }

    @Test("a begun own episode and the one the player holds stay over the count, and nothing is fetched while they fill it")
    @MainActor
    func theRunKeepsWhatIsBegunOrHeld() async {
        let s = AutoDownloadByHandTests.Show(keep: 2)
        defer { s.end() }
        let disk = AutoDownloadByHandTests.Disk()
        disk.downloaded = [s.e[3], s.e[4]]
        s.own([s.e[3], s.e[4]])
        s.settings.defaults.set(s.e[4], forKey: AppStorageKeys.lastPlayedItemId)
        await s.run(disk, state: { $0.id == s.e[3] ? .inProgress(fraction: 0.05, remaining: 57) : .unplayed })
        #expect(disk.deleted.isEmpty, "went: \(disk.deleted)")
        #expect(disk.asked.isEmpty, "fetched: \(disk.asked)")
    }

    @Test("the episode that stands in the player keeps its file, also without a standby pointer: over the count and heard long ago")
    @MainActor
    func theTitleInThePlayerKeepsItsFile() async {
        let s = AutoDownloadByHandTests.Show(keep: 1)
        defer { s.end() }
        let disk = AutoDownloadByHandTests.Disk()
        disk.downloaded = [s.e[4]]
        s.own([s.e[4]])
        s.place.inPlayer = { [s.e[4]] }
        await s.run(disk)
        #expect(disk.deleted.isEmpty, "the file went under the player: \(disk.deleted)")

        let now: Double = 2_000_000_000
        let longAgo = now - PodcastAutoDownloadRules.keepAfterFinish
        ListeningStore.store(s.e[4], entry: [60, longAgo * 1000, 60], in: s.settings.defaults)
        PodcastAutoDownload.sweep(now: now, disk: disk, place: s.place)
        #expect(disk.deleted.isEmpty && s.owned.contains(s.e[4]), "the clean-up took the file under the player: \(disk.deleted)")
        s.place.inPlayer = { [] }
        PodcastAutoDownload.sweep(now: now, disk: disk, place: s.place)
        #expect(disk.deleted.contains(s.e[4]), "a title that left the player stays for good")
    }

    @Test("the clean-up goes by this device's own mark and its time: heard over a day ago goes, heard later or without a mark stays")
    @MainActor
    func theSweepReadsTheLocalMark() {
        let s = AutoDownloadByHandTests.Show(keep: 5)
        defer { s.end() }
        let disk = AutoDownloadByHandTests.Disk()
        disk.downloaded = Set(s.e)
        s.own([s.e[0], s.e[1], s.e[2]])
        let now: Double = 2_000_000_000
        let day = PodcastAutoDownloadRules.keepAfterFinish
        ListeningStore.store(s.e[0], entry: [60, (now - day) * 1000, 60], in: s.settings.defaults)
        ListeningStore.store(s.e[1], entry: [60, (now - day + 60) * 1000, 60], in: s.settings.defaults)
        ListeningStore.store(s.e[3], entry: [60, (now - day) * 1000, 60], in: s.settings.defaults)
        PodcastAutoDownload.sweep(now: now, disk: disk, place: s.place)
        #expect(disk.deleted == [s.e[0]], "went: \(disk.deleted)")
        #expect(s.owned == [s.e[1], s.e[2]])
    }
}
#endif
