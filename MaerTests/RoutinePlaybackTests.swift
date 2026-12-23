// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Combine
@testable import Maer

/// A routine at its start: each rule becomes what it picks, judged with the
/// shared state and the auto-download's half minute, and no rule reaches
/// the queue or the context.
@MainActor
@Suite(.ownStores)
struct RoutinePlaybackTests {
    private static let feedURL = "https://feeds.example/routine.xml"
    private static var key: String { PodcastIdentity.feedKey(feedURL) }

    /// Episodes 1 to `count`, ten minutes each, `silent` without audio.
    private static func show(_ count: Int, silent: Set<Int> = []) -> PodcastShow {
        PodcastShow(id: "feed:\(key)", title: "Morgen", author: nil, artworkURL: nil,
                    description: nil, feedURL: feedURL,
                    episodes: (1...count).map {
                        PodcastEpisode(guid: "rss:\(key):\($0)", title: "Folge \($0)",
                                       audioURL: silent.contains($0) ? "" : "https://feeds.example/\($0).mp3",
                                       pubDate: Double($0) * 1000, duration: 600)
                    })
    }

    private static func id(_ number: Int) -> String { "rss:\(key):\(number)" }

    private static func item(_ id: String) -> LibraryItem { LibraryItem(id: id, media: nil, addedAt: nil) }

    private static func picks(_ rule: RoutineRule, in show: PodcastShow? = show(5), online: Bool = true,
                              downloaded: Set<String> = [],
                              state: (LibraryItem) -> EpisodePlayState = { _ in .unplayed }) -> [String] {
        RoutinePlayback.answer(rule, in: show, online: online, state: state,
                               isDownloaded: { downloaded.contains($0) }).items.map(\.id)
    }

    @Test("a list without rules starts as before: every entry the device resolves, in order, the first from the start")
    func aListWithoutRulesStartsAsBefore() {
        let start = RoutinePlayback.expand(["a", "gone", "b"], entry: { $0 == "gone" ? nil : Self.item($0) },
                                           picks: { _ in Issue.record("no rule here"); return [] })
        #expect(start.items.map(\.id) == ["a", "b"])
        #expect(start.fromRule.isEmpty)
    }

    @Test("a rule becomes its episodes at its place, each episode plays once, and only an episode of a rule in first place resumes")
    func aRuleBecomesItsEpisodesInPlace() throws {
        let newest = try #require(RoutineRule(id: "rule:newest:aaaa"))
        let next = try #require(RoutineRule(id: "rule:next:2:bbbb"))
        let picked: (RoutineRule) -> [LibraryItem] = { rule in
            rule == newest ? [Self.item("n1")] : [Self.item("x"), Self.item("b2")]
        }
        let start = RoutinePlayback.expand([newest.id, "x", next.id], entry: { Self.item($0) }, picks: picked)
        #expect(start.items.map(\.id) == ["n1", "x", "b2"], "x plays once, where the list first names it")
        #expect(start.fromRule == ["n1", "b2"], "x is the list's own title, its rule pick came later")
        #expect(!PlayerCoordinator.restartsFirst(start.items, resuming: start.fromRule))

        let silentFirst = RoutinePlayback.expand([newest.id, "x"], entry: { Self.item($0) }, picks: { _ in [] })
        #expect(silentFirst.items.map(\.id) == ["x"])
        #expect(silentFirst.fromRule.isEmpty, "a rule that picks nothing leaves the first place to the title")
        #expect(PlayerCoordinator.restartsFirst(silentFirst.items, resuming: silentFirst.fromRule))
    }

    @Test("the same list, locally unheard and heard as shared: the routine takes the next one by the shared judgement")
    func theSharedJudgementDecides() throws {
        let next = try #require(RoutineRule(kind: .next(count: 1), feedKey: Self.key))
        let local: (LibraryItem) -> EpisodePlayState = { _ in .unplayed }
        let shared: (LibraryItem) -> EpisodePlayState = { $0.id == Self.id(1) || $0.id == Self.id(2) ? .played : .unplayed }
        #expect(Self.picks(next, state: local) == [Self.id(1)])
        #expect(Self.picks(next, state: shared) == [Self.id(3)])

        // The live judgement is the shared one: a mark only in the
        // listening store, read through `podcastPlayState`, moves the rule.
        ListeningStore.store(Self.id(1), entry: [ProgressMark.playedSentinel, Date().timeIntervalSince1970])
        #expect(Self.picks(next, state: { podcastPlayState(for: $0) }) == [Self.id(2)])
    }

    @Test("begun means half a minute as with the auto-download: ten seconds are not the state, forty are, and a begun newest resumes")
    func begunIsTheAutoDownloadsHalfMinute() throws {
        let next = try #require(RoutineRule(kind: .next(count: 1), feedKey: Self.key))
        let tasted: (LibraryItem) -> EpisodePlayState = { $0.id == Self.id(3) ? .inProgress(fraction: 0.02, remaining: 590) : .unplayed }
        let begun: (LibraryItem) -> EpisodePlayState = { $0.id == Self.id(3) ? .inProgress(fraction: 0.07, remaining: 560) : .unplayed }
        #expect(Self.picks(next, state: tasted) == [Self.id(1)], "ten seconds of episode 3 are no place")
        #expect(Self.picks(next, state: begun) == [Self.id(3)], "forty seconds are")

        let newest = try #require(RoutineRule(kind: .newest, feedKey: Self.key))
        let newestBegun: (LibraryItem) -> EpisodePlayState = { $0.id == Self.id(5) ? .inProgress(fraction: 0.5, remaining: 300) : .unplayed }
        #expect(Self.picks(newest, state: newestBegun) == [Self.id(5)])
        let start = RoutinePlayback.expand([newest.id], entry: { _ in nil }) { rule in
            RoutinePlayback.answer(rule, in: Self.show(5), online: true, state: newestBegun, isDownloaded: { _ in false }).items
        }
        #expect(start.fromRule == [Self.id(5)], "so the start resumes it")
    }

    @Test("the first place starts from the beginning, unless it is among the resuming ones")
    func theFirstPlaceRestartsUnlessItResumes() {
        let items = [Self.item("a"), Self.item("b")]
        #expect(PlayerCoordinator.restartsFirst(items, resuming: []))
        #expect(!PlayerCoordinator.restartsFirst(items, resuming: ["a"]))
        #expect(PlayerCoordinator.restartsFirst(items, resuming: ["b"]), "a later place resuming says nothing about the first")
        #expect(PlayerCoordinator.restartsFirst([], resuming: ["a"]))
    }

    /// The card's shuffle draws from `ShufflePool`, twice from the same pool
    /// here: whichever comes first, a rule's begun episode resumes and the
    /// list's own title restarts.
    @Test("Shuffle on a routine: through the card's pool a begun episode of a rule resumes, also on the second draw")
    func shuffleOverTheCardsPoolResumesARulesEpisode() throws {
        let newest = try #require(RoutineRule(kind: .newest, feedKey: Self.key))
        let begun: (LibraryItem) -> EpisodePlayState = { $0.id == Self.id(5) ? .inProgress(fraction: 0.5, remaining: 300) : .unplayed }
        let start = RoutinePlayback.expand([newest.id, "x"], entry: { Self.item($0) }) { rule in
            RoutinePlayback.answer(rule, in: Self.show(5), online: true, state: begun, isDownloaded: { _ in false }).items
        }
        #expect(start.items.map(\.id) == [Self.id(5), "x"], "the precondition: the rule picks the begun episode")
        let pool: () -> ShufflePool = { .of(start.items, resuming: start.fromRule) }
        var seen: Set<String> = []
        var draws = 0
        repeat {
            let drawn = pool()
            let order = MediaShuffle.shuffled(drawn.items)
            let first = try #require(order.first)
            #expect(PlayerCoordinator.restartsFirst(order, resuming: drawn.resuming) == (first.id == "x"),
                    "draw \(draws + 1): \(first.id) first")
            seen.insert(first.id)
            draws += 1
        } while (seen.count < 2 || draws < 2) && draws < 200
        #expect(draws >= 2)
        #expect(seen == [Self.id(5), "x"], "both places came first at least once: \(seen)")
    }

    @Test("a show the device does not know, and an episode without sound, picks no rule; without a network only what is loaded")
    func unknownShowsSilentEpisodesAndOffline() throws {
        let newest = try #require(RoutineRule(kind: .newest, feedKey: Self.key))
        #expect(Self.picks(newest, in: nil).isEmpty)
        #expect(Self.picks(newest, in: Self.show(5, silent: [5])) == [Self.id(4)], "the newest with audio")
        #expect(Self.picks(newest, online: false).isEmpty)
        #expect(Self.picks(newest, online: false, downloaded: [Self.id(5)]) == [Self.id(5)])
        #expect(RoutinePlayback.show(feedKey: "no-such-show") == nil)
    }

    @Test("no rule reaches the orders or the context, a list keeps them on")
    func noRuleReachesTheQueueOrTheContext() {
        let rule = "rule:newest:aaaa"
        #expect(PlayQueue.canEnqueue(rule), "a list keeps its rules")
        #expect(!PlayQueue.canHold(rule))
        #expect(!PlayQueue.canHold("radio:rb:x"))
        #expect(PlayQueue.canHold("rss:a:1"))

        let queue = PlayQueue(persists: false, equivalents: { [$0] })
        queue.playNext(rule)
        queue.playLast(rule)
        #expect(queue.isEmpty)
        let context = PlaybackContext()
        context.replace(ids: ["rss:a:1", rule, "rss:a:2"], source: "Morgens")
        #expect(context.ids == ["rss:a:1", "rss:a:2"])
        #expect(context.expand("rss:a:2", into: [rule, "rss:a:3"]))
        #expect(context.ids == ["rss:a:1", "rss:a:3"])
    }

    @Test("the image of a rule carries the title and picture of the show, no sentence, and no picture with access")
    func aRuleTravelsWithTitleAndPublicPictureOnly() throws {
        let id = try #require(RoutineRule(kind: .next(count: 2), feedKey: Self.key)).id
        var show = Self.show(1)
        show.artworkURL = "https://cdn.example/cover.jpg"
        let plain = try #require(RoutinePlayback.snapshot(id, show: show, premium: false))
        #expect(plain.title == "Morgen")
        #expect(plain.subtitle == nil, "the rule in words is said by the reading device")
        #expect(plain.coverURL == "https://cdn.example/cover.jpg")
        #expect(plain.source == "rule:")
        #expect(RoutinePlayback.snapshot(id, show: show, premium: true)?.coverURL == nil, "a premium feed's picture stays home")
        show.artworkURL = "https://cdn.example/cover.jpg?token=abc"
        #expect(RoutinePlayback.snapshot(id, show: show, premium: false)?.coverURL == nil, "a picture with a secret stays home")
        for access in ["https://user:pw@cdn.example/cover.jpg", "https://user@cdn.example/cover.jpg"] {
            show.artworkURL = access
            #expect(RoutinePlayback.snapshot(id, show: show, premium: false)?.coverURL == nil, "access before the host stays home: \(access)")
        }
        #expect(!PodcastFeedAddress.carriesAccess("https://cdn.example/cover.jpg?size=600"))
        #expect(!PodcastFeedAddress.carriesAccess("https://cdn.example/user@2x.jpg"), "an @ in the path is no user")
        show.title = id
        #expect(RoutinePlayback.snapshot(id, show: show, premium: false) == nil, "no title, no snapshot")
        #expect(AppSession.shared.carried(forId: "rule:newest:no-such-show") == nil)
        #expect(AppSession.shared.coverURL(forItemId: "rule:newest:no-such-show") == nil)
    }

    /// Each source the answer reads moves it: the listening state, the
    /// downloads, the network, the show's episodes after a fetch.
    @Test("each source of the answer moves the row: listening state, downloads, network, new episodes")
    func everySourceMovesTheLine() throws {
        let newest = try #require(RoutineRule(kind: .newest, feedKey: Self.key))
        let answer: (PodcastShow, Bool, (LibraryItem) -> EpisodePlayState, Set<String>) -> [String] = { show, online, state, local in
            RoutinePlayback.answer(newest, in: show, online: online, state: state,
                                   isDownloaded: { local.contains($0) }).items.map(\.id)
        }
        let unheard: (LibraryItem) -> EpisodePlayState = { _ in .unplayed }
        #expect(answer(Self.show(5), true, unheard, []) == [Self.id(5)])
        #expect(answer(Self.show(6), true, unheard, []) == [Self.id(6)], "a fetch brought episode 6")
        #expect(answer(Self.show(5), true, { $0.id == Self.id(5) ? .played : .unplayed }, []).isEmpty, "heard elsewhere")
        #expect(answer(Self.show(5), false, unheard, []).isEmpty, "offline")
        #expect(answer(Self.show(5), false, unheard, [Self.id(5)]) == [Self.id(5)], "downloaded")
        guard case .showUnknown = RoutinePlayback.answer(newest, in: nil, online: true, state: unheard, isDownloaded: { _ in false }) else {
            Issue.record("an unknown show answers as unknown"); return
        }
    }

    /// The page observes one object (`MusicDoorFenceTests`); each source the
    /// answer reads tells it.
    @Test("each source of the answer moves the one object the page of a list observes")
    func thePageObservesEverySource() {
        // Each source reaches the one object the page observes.
        final class Counter { var changes = 0 }
        let counter = Counter()
        let watching = RoutineAnswerSources.shared.objectWillChange.sink { counter.changes += 1 }
        ListeningRevision.shared.bump("routine witness")
        #expect(counter.changes == 1, "the listening state")
        DownloadManager.shared.stock.objectWillChange.send()
        #expect(counter.changes == 2, "the downloads")
        NetworkMonitor.shared.objectWillChange.send()
        #expect(counter.changes == 3, "the network")
        withExtendedLifetime(watching) {}
    }

    @Test("the rule in words is stated by the reading device, from the kind in the id")
    func theDeviceSaysTheRule() throws {
        #expect(RoutineWords.rule(.newest) == String(localized: "Newest episode"))
        #expect(RoutineWords.rule(.next(count: 1)) == String(localized: "Next episode"))
        #expect(RoutineWords.rule(.next(count: 3)) == String(localized: "Next \(3) episodes"))
        #expect(RoutineWords.answer(.absent(.nothingNext)) == String(localized: "No unheard episode from where you stand"))
        #expect(RoutineWords.answer(.showUnknown) == String(localized: "Unknown on this device: follow the show so the routine finds it"))
        let show = Self.show(2)
        let picked = show.episodes.map { podcastLibraryItem(show: show, episode: $0) }
        #expect(RoutineWords.answer(.play(picked)) == [picked[0].title, picked[1].title].formatted(.list(type: .and)))
        #expect(picked[0].title == "Folge 1", "the precondition: an episode names itself")
    }

    // MARK: - Adding

    /// A list of its own over a database of its own.
    private static func freshStore() -> MaerPlaylists {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("routines-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return MaerPlaylists(database: MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path))
    }

    @Test("a list takes one rule per show, also among several, and the sentence names the list")
    func aListTakesOneRulePerShow() {
        let store = Self.freshStore()
        let list = store.create(name: "Morgens")
        #expect(store.add(itemId: "rule:newest:aaaa", to: list.id) == .added)
        #expect(store.add(itemId: "rule:next:aaaa", to: list.id) == .showHasRule)
        #expect(store.add(itemId: "rule:newest:aaaa", to: list.id) == .showHasRule)
        #expect(store.add(itemId: "rule:next:2:bbbb", to: list.id) == .added)
        #expect(store.add(itemIds: ["jam:1886432", "rule:next:3:bbbb"], to: list.id) == .showHasRule)
        #expect(store.playlists.first { $0.id == list.id }?.itemIds
                == ["rule:newest:aaaa", "rule:next:2:bbbb", "jam:1886432"])
        #expect(PlaylistPresenter.text(for: .showHasRule, listName: "Morgens")?.contains("Morgens") == true)
        store.delete(playlistId: list.id)
    }

    @Test("a rule goes only into a list of the device and stays an id")
    func aRuleGoesOnlyToTheDevice() {
        let id = "rule:next:2:aaaa"
        #expect(MusicSourceRule.owner(id) == nil)
        #expect(PlaylistDestination.servers(active: [.jellyfin, .subsonic], owners: [MusicSourceRule.owner(id)]).isEmpty)
        #expect(PlaylistDestination.places(servers: []) == [.device])
        #expect(PlaylistDestination.expansion(for: id, serverKind: nil) == .asIs)
    }

    @Test("after adding, the offer asks only for a followed show without auto-download")
    func theOfferAsksOnlyWhenOff() {
        let show = Self.show(1)
        let followed: (String) -> PodcastShow? = { $0 == Self.key ? show : nil }
        let rule = "rule:newest:\(Self.key)"
        #expect(RoutinePlayback.autoDownloadOffer(for: [rule], followedShow: followed, isEnabled: { _ in false })?.id == show.id)
        #expect(RoutinePlayback.autoDownloadOffer(for: [rule], followedShow: followed, isEnabled: { _ in true }) == nil)
        #expect(RoutinePlayback.autoDownloadOffer(for: ["rule:newest:zzzz"], followedShow: followed, isEnabled: { _ in false }) == nil,
                "a show not followed here is offered nothing")
        #expect(RoutinePlayback.autoDownloadOffer(for: [Self.id(1)], followedShow: followed, isEnabled: { _ in false }) == nil,
                "an episode is no rule")
    }

    // MARK: - Where a routine stands

    @Test("a list with a rule is a routine, also with a rule this build does not read")
    func aListWithARuleIsARoutine() {
        func list(_ ids: [String]) -> MaerPlaylists.Playlist {
            MaerPlaylists.Playlist(id: "l", name: "L", updatedAt: 0, itemIds: ids)
        }
        #expect(list(["rss:x:1", "rule:newest:aaaa"]).isRoutine)
        #expect(list(["rule:next:9:aaaa"]).isRoutine, "a form this build does not read")
        #expect(!list(["rss:x:1", "jam:1"]).isRoutine)
        #expect(!list([]).isRoutine)
    }

    /// The music tab and the car read the lists whose home is music, Start
    /// those of its own (`MusicDoorFenceTests`, `PlaylistSurfaceFenceTests`).
    @Test("a routine stands on Start whatever it holds")
    func routinesStandOnStartOnly() {
        let kinds: [MediaType?] = [.music, .podcasts, .audiobooks, .radio, nil]
        for kind in kinds { #expect(PlaylistHome.of(kinds: [kind], isRoutine: true) == .start, "\(String(describing: kind))") }
        #expect(PlaylistHome.of(kinds: kinds, isRoutine: true) == .start)
        #expect(PlaylistHome.of(kinds: [], isRoutine: true) == .start)
    }

    // MARK: - The shortcut

    @Test("the shortcut offers only routines, by their name, and a list without a rule drops out")
    func theShortcutOffersOnlyRoutines() {
        let lists = [
            MaerPlaylists.Playlist(id: "a", name: "Morgens", updatedAt: 0, itemIds: ["rule:newest:aaaa", "jam:1"]),
            MaerPlaylists.Playlist(id: "b", name: "Lieder", updatedAt: 0, itemIds: ["jam:1"]),
            MaerPlaylists.Playlist(id: "c", name: "Abends", updatedAt: 0, itemIds: ["rule:next:9:aaaa"]),
        ]
        let offered = RoutineQuery.routines(from: lists)
        #expect(offered.map(\.id) == ["a", "c"])
        #expect(offered.map(\.name) == ["Morgens", "Abends"])
        #expect(RoutineQuery.routines(from: [MaerPlaylists.Playlist(id: "a", name: "Morgens", updatedAt: 0, itemIds: ["jam:1"])]).isEmpty,
                "a list that lost its rule is no longer offered")
    }

    /// A request that comes before the lists are read waits and says
    /// nothing; when the list arrives it starts. Only a read store that
    /// lacks the list says so.
    @Test("a request before the lists are read waits quietly and starts afterwards, after reading an unknown one is missing")
    func aRequestBeforeTheListsWaits() {
        let morning = MaerPlaylists.Playlist(id: "a", name: "Morgens", updatedAt: 0, itemIds: ["rule:newest:aaaa"])
        #expect(RoutinePlayback.request("a", in: [], complete: false) == .wait)
        #expect(RoutinePlayback.request("a", in: [morning], complete: false) == .start(morning))
        #expect(RoutinePlayback.request("a", in: [morning], complete: true) == .start(morning))
        #expect(RoutinePlayback.request("x", in: [morning], complete: true) == .missing)
    }

    /// A waiting routine request has an end: a later request takes its
    /// place, and leaving the foreground ends it, each with its line.
    @Test("a waiting request of a routine ends at a later request and when it is told to")
    func aWaitingRoutineRequestHasAnEnd() {
        typealias Row = (routine: String?, pending: Bool, item: String?, want: ResumeRequest.Order)
        let rows: [Row] = [
            ("r", false, nil, .routine("r")),
            ("r", true, nil, .resume(endsRoutine: true)),
            ("r", false, "t", .resume(endsRoutine: true)),
            (nil, true, nil, .resume(endsRoutine: false)),
            (nil, false, "t", .resume(endsRoutine: false)),
            (nil, false, nil, .nothing),
        ]
        for row in rows {
            #expect(ResumeRequest.order(routineId: row.routine, pending: row.pending, itemId: row.item) == row.want, "\(row)")
        }
        #expect(ResumeRequest.standing(routineId: nil, pending: false, itemId: nil) == nil)
        #expect(ResumeRequest.standing(routineId: "r", pending: true, itemId: "t") == "routine r, title, continue")
        // Set and ended without a wait between, so the app's root never sees it.
        ResumeRequest.pendingRoutineId = "r"
        ResumeRequest.endRoutineWait("witness")
        #expect(ResumeRequest.pendingRoutineId == nil)
    }

    @Test("the shortcuts learn the routines only when one comes, goes or changes its name")
    func theShortcutsLearnOnlyAChangedSetOfRoutines() {
        let store = Self.freshStore()
        var told = 0
        store.routinesChanged = { told += 1 }
        let list = store.create(name: "Morgens")
        _ = store.add(itemId: "jam:1886432", to: list.id)
        #expect(told == 0, "a list without a rule is no routine")
        _ = store.add(itemId: "rule:newest:aaaa", to: list.id)
        #expect(told == 1)
        _ = store.add(itemId: "jam:1886433", to: list.id)
        store.remove(itemId: "jam:1886432", from: list.id)
        _ = store.add(itemId: "rule:next:bbbb", to: list.id)
        #expect(told == 1, "writes that leave the routines as they are tell nothing")
        store.rename(playlistId: list.id, to: "Frueh")
        #expect(told == 2)
        let other = store.create(name: "Lieder")
        store.rename(playlistId: other.id, to: "Musik")
        #expect(told == 2, "a list that is no routine is not offered")
        store.delete(playlistId: list.id)
        #expect(told == 3)
        store.delete(playlistId: other.id)
        #expect(told == 3)
    }

    @Test("a feed that does not answer in time leaves the answers of the others")
    func aSlowFeedKeepsTheOthers() async throws {
        let fast = try #require(URL(string: "https://feeds.example/fast.xml"))
        let slow = try #require(URL(string: "https://feeds.example/slow.xml"))
        let gate = AsyncStream<Void>.makeStream()
        let show = Self.show(1)
        let answers = await RoutinePlayback.answers(of: ["fast": fast, "slow": slow], fetch: { url in
            guard url == slow else { return show }
            for await _ in gate.stream {}
            return show
        }, bounded: { await SourceBudget.value(default: [:], budget: 0.2, $0) })
        gate.continuation.finish()
        #expect(answers.keys.sorted() == ["fast"], "one slow feed threw away what the others answered: \(answers.keys.sorted())")
    }

    /// A list of one catalogue title, which plays from itself.
    private static func oneTitle(_ store: MaerPlaylists) throws -> (list: MaerPlaylists.Playlist, id: String) {
        let id = "jam:\(Int.random(in: 1_000_000...9_999_999))"
        let list = store.create(name: "Abends")
        _ = store.add(itemId: id, to: list.id)
        return (try #require(store.playlist(id: list.id)), id)
    }

    @Test("a title opened while a list's start waits keeps the player")
    func anOpenDuringTheWaitWins() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let coordinator = host.coordinator(), store = MaerPlaylists(database: OwnDatabase.make())
        defer { coordinator.viewModel?.stop() }
        let (list, id) = try Self.oneTitle(store), other = "other-\(UUID().uuidString)"
        await Reachability.$assumed.withValue(true) {
            let handed = await RoutinePlayback.start(list, in: store, on: coordinator, ready: { _ in
                await coordinator.open(item: TitleHost.item(other), autoplay: false)
                return (true, [:])
            })
            #expect(handed, "an overtaken start reads as a list without a title")
        }
        #expect(coordinator.activeItem?.id == other, "the list took the player from the title chosen after it")
        #expect(!host.asked.contains(id))
    }

    @Test("two taps on a list start it once, by the later tap")
    func twoTapsStartOnce() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let coordinator = host.coordinator(), store = MaerPlaylists(database: OwnDatabase.make())
        defer { coordinator.viewModel?.stop() }
        let (list, id) = try Self.oneTitle(store)
        // A start asks for its title more than once by itself.
        let single = try TitleHost()
        defer { single.remove() }
        let alone = single.coordinator()
        defer { alone.viewModel?.stop() }
        await Reachability.$assumed.withValue(true) {
            _ = await RoutinePlayback.start(list, in: store, on: alone, ready: { _ in (true, [:]) })
        }
        let once = single.asked.filter { $0 == id }.count
        try #require(once > 0, "the precondition: one start asks for the title")
        await Reachability.$assumed.withValue(true) {
            _ = await RoutinePlayback.start(list, in: store, on: coordinator, ready: { _ in
                _ = await RoutinePlayback.start(list, in: store, on: coordinator, ready: { _ in (true, [:]) })
                return (true, [:])
            })
        }
        #expect(coordinator.activeItem?.id == id, "the precondition: the list plays")
        #expect(host.asked.filter { $0 == id }.count == once, "the title was opened more than once: \(host.asked.count), one start: \(once)")
    }

    @Test("a shuffle whose songs come late does not take the player from what was asked after it, by an open or another shuffle",
          arguments: [true, false])
    func aLateShuffleGivesWay(byAnOpen: Bool) async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let coordinator = host.coordinator()
        defer { coordinator.viewModel?.stop() }
        let late = "late-\(UUID().uuidString)", other = "other-\(UUID().uuidString)"
        await Reachability.$assumed.withValue(true) {
            await ShufflePlayButton.start(pool: {
                if byAnOpen {
                    await coordinator.open(item: TitleHost.item(other), autoplay: false)
                } else {
                    await ShufflePlayButton.start(pool: { .songs([TitleHost.item(other)]) }, isOnline: true, coordinator: coordinator)
                }
                return .songs([TitleHost.item(late)])
            }, isOnline: true, coordinator: coordinator)
        }
        #expect(coordinator.activeItem?.id == other, "the late shuffle took the player")
        #expect(!host.asked.contains(late))
    }

    @Test("a pause while a shuffle's songs are asked wins over the shuffle")
    func aPauseDuringTheWaitWins() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let coordinator = host.coordinator()
        defer { coordinator.viewModel?.stop() }
        let first = "first-\(UUID().uuidString)", late = "late-\(UUID().uuidString)"
        await Reachability.$assumed.withValue(true) {
            await coordinator.open(item: TitleHost.item(first), autoplay: false)
            await ShufflePlayButton.start(pool: {
                coordinator.viewModel?.pause()
                return .songs([TitleHost.item(late)])
            }, isOnline: true, coordinator: coordinator)
        }
        #expect(coordinator.activeItem?.id == first, "the music starts again seconds after the pause")
        #expect(!host.asked.contains(late))
    }

    /// The tap counts when it comes, not when the book of the chapter or the
    /// address of the title is known.
    @Test("a shuffle after a tap on a chapter whose book is still asked for is the later wish and plays")
    func aShuffleAfterAChapterTapWins() async throws {
        let host = try TitleHost(chapters: [ABSChapter(id: 0, start: 0, end: 30, title: "A"), ABSChapter(id: 1, start: 30, end: 60, title: "B")])
        defer { host.remove() }
        let coordinator = host.coordinator()
        defer { coordinator.viewModel?.stop() }
        let book = "book-\(UUID().uuidString)", drawn = "drawn-\(UUID().uuidString)"
        let entry = ItemNamespace.chapterEntryId(bookId: book, startMs: 30_000)
        let bookGate = AsyncStream<Void>.makeStream()
        var bookAsked = false
        coordinator.resolveBook = { id in
            bookAsked = true
            for await _ in bookGate.stream {}
            return TitleHost.item(id)
        }
        await Reachability.$assumed.withValue(true) {
            let tap = Task { await coordinator.open(item: TitleHost.item(entry), autoplay: false) }
            await eventually("the book of the chapter is asked for") { bookAsked }
            await ShufflePlayButton.start(pool: {
                bookGate.continuation.finish()
                await tap.value
                return .songs([TitleHost.item(drawn)])
            }, isOnline: true, coordinator: coordinator)
        }
        #expect(coordinator.activeItem?.id == drawn, "the shuffle, the later wish, was dropped without a word")
        #expect(!host.asked.contains(book), "the book of the earlier tap was opened over it")
    }

    @Test("a title that follows by itself while a shuffle's songs are asked does not cancel the shuffle")
    func theAdvanceDoesNotCancelAShuffle() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let coordinator = host.coordinator()
        defer { coordinator.viewModel?.stop() }
        let ids = ["first", "follows", "drawn"].map { "\($0)-\(UUID().uuidString)" }
        await Reachability.$assumed.withValue(true) {
            await coordinator.open(item: TitleHost.item(ids[0]), autoplay: false)
            coordinator.orders.playLast(ids[1])
            await ShufflePlayButton.start(pool: {
                coordinator.viewModel?.onBookFinished?(ids[0])
                await eventually("the next title follows") { coordinator.activeItem?.id == ids[1] && !coordinator.isChangingTitle }
                return .songs([TitleHost.item(ids[2])])
            }, isOnline: true, coordinator: coordinator)
        }
        #expect(coordinator.activeItem?.id == ids[2], "the shuffle a person asked for is dropped")
    }
}
#endif
