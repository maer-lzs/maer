// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
import Foundation
import Testing
@testable import Maer

/// A song that cannot be reached is left out, whenever that shows, and a
/// short notice says so. Playback stops only without a network, after three
/// songs in a row, or when nothing follows.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles, .timeLimit(.minutes(3)))
struct LostSongTests {
    @Test("the rule: on behind the first and the second lost song in a row, not behind the third, and never without a network")
    func theRule() {
        func goesOn(_ index: Int, _ lost: Set<Int>, online: Bool = true, cause: NoticeCause = .server) -> Bool {
            FailedLoad.goesPastASong(at: index, lost: lost, online: online, cause: cause)
        }
        #expect(goesOn(0, [0]))
        #expect(goesOn(4, [3, 4]))
        #expect(goesOn(4, [0, 1, 4]), "songs lost further back do not count")
        #expect(!goesOn(4, [2, 3, 4]))
        #expect(!goesOn(0, [0], online: false))
        #expect(!goesOn(0, [0], cause: .network))
    }

    @Test("the notice about a song left out takes the place of a stopping error, and falls after its short time")
    func theNoticeTakesTheErrorsPlace() {
        let stopped = NoticeRule.State(shown: .cannotPlay("x"), held: .cannotPlay("x"))
        let said = NoticeRule.next(stopped, .show(.songSkipped))
        #expect(said == NoticeRule.State(shown: .songSkipped, held: nil), "it shows \(said)")
        #expect(NoticeRule.next(said, .titleChanged) == said, "the next title takes the notice away")
        #expect(NoticeRule.next(said, .expired(.songSkipped)) == NoticeRule.State(), "it stays")
    }

    @Test("a song left out is said as that while the next one plays; a stop keeps the sentence of a stop")
    func theNoticeSaysWhatHappened() {
        #expect(PlaybackNotice.songSkipped.label == String(localized: "A song could not be reached and was skipped."))
        #expect(PlaybackNotice.trackFailed.label == String(localized: "Playback error: track unavailable"))
    }

    /// An album of songs of a minute, all on the device.
    private static func album(_ host: TitleHost, songs: Int = 4, online: Bool = true) async throws -> PlayerViewModel {
        let model = PlayerViewModel(provider: host, localTracks: { _ in [:] }, isOnline: { online }, stats: OwnStats.make())
        model.answerInOwnSettings()
        model.takesTheSession = {}
        model.foreignClaim = { (nil, nil) }
        await model.load(item: LibraryItemDetail(
            id: "sub:album:\(UUID().uuidString)",
            media: LibraryItemMedia(metadata: nil, duration: Double(songs) * 60, chapters: nil, tracks: (0..<songs).map {
                ABSAudioTrack(index: $0, startOffset: Double($0) * 60, duration: 60, contentUrl: "song-\($0)", metadata: nil)
            }),
            userMediaProgress: nil))
        try #require(model.isMusicItem && model._testQueuedTracks() == Array(0..<songs), "the precondition: the album is queued")
        model.player?.volume = 0
        return model
    }

    nonisolated enum Shows: CaseIterable, Sendable {
        /// The song that is to play now does not load.
        case atItsTurn
        /// It showed while the song before played.
        case ahead
        /// It breaks off in the middle, and its one attempt again too.
        case inTheMiddle
    }

    @Test("a song of an album that cannot be reached is left out, whenever that shows: the next one plays and a notice says so", arguments: Shows.allCases)
    func aLostSongOfAnAlbumIsLeftOut(_ shows: Shows) async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let model = try await Self.album(host)
        defer { model.stop() }
        model.play()
        try #require(model.isPlaying, "the precondition: the album plays")
        let next: Int
        switch shows {
        case .atItsTurn:
            model._testLoadFails(at: 0)
            next = 1
        case .ahead:
            model._testLoadFails(at: 1)
            try #require(model._testQueuedTracks() == [0], "the precondition: the queue ends before the lost song")
            model._testStopAtHeld()
            next = 2
        case .inTheMiddle:
            model._testFailPlaying()
            try #require(model.isPlaying && model.sourceHint == nil, "the precondition: the first break has its attempt again")
            model._testFailPlaying()
            next = 1
        }
        #expect(model.isPlaying, "playback stops at the lost song")
        #expect(model.placeTrackIndex == next && model._testQueuedTracks() == Array(next..<4),
                "it stands at song \(model.placeTrackIndex), queued are \(model._testQueuedTracks())")
        #expect(model.sourceHint?.kind == .songSkipped, "the notice says \(String(describing: model.sourceHint?.kind))")
    }

    @Test("a song the queue ran past before its failure was heard is named as well", .needsAudio)
    func aSongPassedInSilenceIsNamed() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let model = try await Self.album(host)
        defer { model.stop() }
        model.player?.advanceToNextItem()
        await eventually("the queue stands in the second song", within: .seconds(15)) {
            await model.clockCalled(at: .zero).value
            return model.placeTrackIndex == 1
        }
        model._testLoadFails(at: 0)
        #expect(model.sourceHint?.kind == .songSkipped, "the notice says \(String(describing: model.sourceHint?.kind))")
        #expect(model.placeTrackIndex == 1 && model._testQueuedTracks() == [1, 2, 3], "the queue moved: \(model._testQueuedTracks())")
    }

    @Test("a stop after three songs in a row and a stop without a network say that, each with what helps")
    func aStopSaysWhy() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let model = try await Self.album(host, songs: 5)
        defer { model.stop() }
        model.play()
        for song in 0..<3 { model._testLoadFails(at: song) }
        #expect(model.sourceHint?.label == String(localized: "Three songs could not be reached. Tap play to try again."))
        let offline = try await Self.album(host, online: false)
        defer { offline.stop() }
        offline.play()
        offline._testLoadFails(at: 0)
        #expect(offline.sourceHint?.label == String(localized: "No connection. Tap play once you are online again."))
    }

    @Test("the third lost song in a row stops the album and says so, and the next play tries on from there")
    func threeInARowStop() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let model = try await Self.album(host, songs: 5)
        defer { model.stop() }
        model.play()
        for song in 0..<3 { model._testLoadFails(at: song) }
        #expect(model.placeTrackIndex == 2, "it stands at song \(model.placeTrackIndex)")
        #expect(!model.isPlaying && model.sourceHint?.kind == .loadFailed, "nothing says why it stops: \(String(describing: model.sourceHint?.kind))")
        model.play()
        model._testLoadFails(at: 2)
        #expect(model.isPlaying && model.placeTrackIndex == 3, "after a new play it stands at song \(model.placeTrackIndex)")
    }

    @Test("an album that stops at the third lost song, none of them heard, keeps no place of now")
    func lostSongsLeaveNoPlace() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let model = try await Self.album(host, songs: 5)
        defer { model.stop() }
        let id = try #require(model.item?.id)
        model.play()
        for song in 0..<3 { model._testLoadFails(at: song) }
        try #require(!model.isPlaying && model.placeTrackIndex == 2, "the precondition: it stops at the third song")
        #expect(ListeningStore.backup(id) == nil, "the device keeps a place nobody heard: \(String(describing: ListeningStore.backup(id)))")
    }

    @Test("without a network no song is left out: the album stops and names the network")
    func withoutANetworkItStops() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let model = try await Self.album(host, online: false)
        defer { model.stop() }
        model.play()
        model._testLoadFails(at: 0)
        #expect(!model.isPlaying && model.placeTrackIndex == 0, "it stands at song \(model.placeTrackIndex)")
        #expect(model.sourceHint == .loadFailed(.network), "the notice says \(String(describing: model.sourceHint))")
    }

    @Test("the last song of an album that nothing follows stops with its sentence")
    func theLastSongStops() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let model = try await Self.album(host, songs: 1)
        defer { model.stop() }
        model.play()
        model._testLoadFails(at: 0)
        #expect(!model.isPlaying && model.sourceHint?.kind == .loadFailed, "the notice says \(String(describing: model.sourceHint?.kind))")
    }

    @Test("a song that breaks off a second time without a network names the network")
    func theSecondBreakWithoutANetwork() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let line = Line()
        let model = PlayerViewModel(provider: host, localTracks: { _ in [:] }, isOnline: { line.isUp }, stats: OwnStats.make())
        model.takesTheSession = {}
        await model.load(item: Self.detail(songs: 2))
        defer { model.stop() }
        model.play()
        line.isUp = false
        model._testFailPlaying()
        try #require(model.isPlaying, "the precondition: the first break has its attempt again")
        model._testFailPlaying()
        #expect(!model.isPlaying && model.placeTrackIndex == 0, "it stands at song \(model.placeTrackIndex)")
        #expect(model.sourceHint == .loadFailed(.network), "the notice says \(String(describing: model.sourceHint))")
    }

    // MARK: An album that cannot begin with its first song

    /// The network of a case.
    @MainActor
    private final class Line { var isUp = true }

    private static func detail(songs: Int) -> LibraryItemDetail {
        LibraryItemDetail(
            id: "sub:album:\(UUID().uuidString)",
            media: LibraryItemMedia(metadata: nil, duration: Double(songs) * 60, chapters: nil, tracks: (0..<songs).map {
                ABSAudioTrack(index: $0, startOffset: Double($0) * 60, duration: 60, contentUrl: "song-\($0)", metadata: nil)
            }),
            userMediaProgress: nil)
    }

    /// An album of five whose first songs have no address, loaded and silent.
    private static func unbuilt(_ host: TitleHost, lost: Int, online: Bool = true) async throws -> PlayerViewModel {
        host.unnamed = Set((0..<lost).map { "song-\($0)" })
        let model = PlayerViewModel(provider: host, localTracks: { _ in [:] }, isOnline: { online }, stats: OwnStats.make())
        model.takesTheSession = {}
        model.foreignClaim = { (nil, nil) }
        await model.load(item: detail(songs: 5))
        try #require(model.needsLoadAgain, "the precondition: the load built no queue")
        return model
    }

    @Test("an album whose first songs have no address begins with the next one that has, once it is to play", arguments: [1, 2])
    func anAlbumBeginsBehindItsLostSongs(_ lost: Int) async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let model = try await Self.unbuilt(host, lost: lost)
        defer { model.stop() }
        await model.playWithServerCheck(caller: "witness")
        #expect(model.isPlaying && model.placeTrackIndex == lost, "it stands at song \(model.placeTrackIndex), playing \(model.isPlaying)")
        #expect(model._testQueuedTracks() == Array(lost..<5), "queued are \(model._testQueuedTracks())")
        #expect(model.sourceHint?.kind == .songSkipped, "the notice says \(String(describing: model.sourceHint?.kind))")
    }

    @Test("an album whose first three songs have no address does not begin, and says so")
    func anAlbumStopsAtTheThirdLostSong() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let model = try await Self.unbuilt(host, lost: 3)
        defer { model.stop() }
        await model.playWithServerCheck(caller: "witness")
        #expect(!model.isPlaying && model.needsLoadAgain, "the album plays")
        #expect(model.sourceHint?.kind == .cannotPlay, "the notice says \(String(describing: model.sourceHint?.kind))")
    }

    @Test("without a network an album does not look for a song to begin with, and names the network")
    func anAlbumWithoutANetworkDoesNotBegin() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let model = try await Self.unbuilt(host, lost: 1, online: false)
        defer { model.stop() }
        await model.playWithServerCheck(caller: "witness")
        #expect(!model.isPlaying && model.needsLoadAgain, "the album plays")
        #expect(model.sourceHint == .loadFailed(.network), "the notice says \(String(describing: model.sourceHint))")
    }

    @Test("an album opened by a tap or by Up Next begins behind its first song without an address, and no later title takes its place",
          arguments: [false, true])
    func anOpenedAlbumBeginsBehindItsLostSong(byUpNext: Bool) async throws {
        let list = try List(3, lost: [:])
        defer { list.end() }
        let album = list.songs[1]
        list.host.parts[album] = 3
        list.host.unnamed = ["\(album)/0"]
        await Reachability.$assumed.withValue(true) {
            if byUpNext {
                list.coordinator.orders.playLast(album)
                list.coordinator.orders.playLast(list.songs[2])
                await list.coordinator.open(item: TitleHost.item(list.songs[0]))
                list.coordinator.viewModel?.onBookFinished?(list.songs[0])
            } else {
                await list.coordinator.open(item: TitleHost.item(album))
            }
            await eventually("the album plays its second song") {
                list.stands == 1 && list.coordinator.viewModel?.isPlaying == true && list.coordinator.viewModel?.placeTrackIndex == 1
            }
        }
        #expect(list.stands == 1, "title \(list.stands ?? -1) stands in the player")
    }

    // MARK: Songs of a list, each a title of its own

    nonisolated enum Lost: CaseIterable, Sendable {
        /// Its file is not there.
        case gone
        /// Its source names no address for it.
        case unnamed
        /// Its source refuses the song itself.
        case refused
    }

    @MainActor
    private final class List {
        let host: TitleHost
        let coordinator: PlayerCoordinator
        let notices: PlaybackNotices
        private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lost-songs-\(UUID().uuidString)")
        let songs: [String]
        init(_ count: Int, lost: [Int: Lost]) throws {
            songs = (0..<count).map { "sub:song:\($0)-\(UUID().uuidString)" }
            host = try TitleHost()
            for (index, kind) in lost {
                switch kind {
                case .gone: host.gone.insert(songs[index])
                case .unnamed: host.unnamed.insert(songs[index])
                case .refused: host.refuses.insert(songs[index])
                }
            }
            notices = PlaybackNotices(ablage: Ablage(directory: folder))
            coordinator = host.coordinator(notices: notices)
            coordinator.isOnline = { true }
        }
        func plays() async {
            await Reachability.$assumed.withValue(true) {
                await coordinator.playInOrder(items: songs.map { TitleHost.item($0) })
            }
        }
        /// The song that stands in the player, by its place in the list.
        var stands: Int? { coordinator.activeItem.flatMap { songs.firstIndex(of: $0.id) } }
        func end() {
            coordinator.viewModel?.stop()
            host.remove()
            try? FileManager.default.removeItem(at: folder) // bearable, because the system clears its temporary folder
        }
    }

    @Test("a list whose first song cannot be reached begins with the second", arguments: Lost.allCases)
    func theFirstSongOfAList(_ lost: Lost) async throws {
        let list = try List(3, lost: [0: lost])
        defer { list.end() }
        await list.plays()
        await eventually("the second song stands in the player") { list.stands == 1 && list.coordinator.viewModel?.isPlaying == true }
        #expect(list.stands == 1, "song \(list.stands ?? -1) stands in the player")
        #expect(list.coordinator.context.ids == [list.songs[2]], "the rest of the list is \(list.coordinator.context.ids.count) songs")
        let said = list.notices.log.map(\.kind)
        #expect(said.contains(lost == .refused ? .openFailed : .songSkipped), "said was \(said)")
    }

    @Test("a song in the middle of a list that cannot be reached is left out", arguments: [Lost.gone, .unnamed])
    func aSongInTheMiddleOfAList(_ lost: Lost) async throws {
        let list = try List(3, lost: [1: lost])
        defer { list.end() }
        await list.plays()
        try #require(list.stands == 0, "the precondition: the first song stands in the player")
        await Reachability.$assumed.withValue(true) {
            list.coordinator.viewModel?.onBookFinished?(list.songs[0])
            await eventually("the third song stands in the player") { list.stands == 2 && list.coordinator.viewModel?.isPlaying == true }
        }
        #expect(list.stands == 2, "song \(list.stands ?? -1) stands in the player")
    }

    @Test("the third lost song in a row ends the walk through a list: it stands there and says so")
    func threeInARowEndTheWalk() async throws {
        let list = try List(5, lost: [0: .gone, 1: .gone, 2: .gone])
        defer { list.end() }
        await Reachability.$assumed.withValue(true) {
            await list.plays()
            await eventually("the third song stands there with its sentence") {
                list.stands == 2 && list.notices.held?.kind == .loadFailed && list.coordinator.viewModel?.isPlaying == false
            }
        }
        #expect(list.stands == 2, "song \(list.stands ?? -1) stands in the player")
        #expect(list.notices.held?.label == String(localized: "Three songs could not be reached. Tap play to try again."),
                "each song is a title of its own, and nothing says that there were three")
    }

    @Test("the third lost song in a row ends the walk through Up Next too, and the song behind it waits", arguments: [Lost.gone, .unnamed])
    func threeInARowEndTheWalkThroughUpNext(_ lost: Lost) async throws {
        let list = try List(5, lost: [1: lost, 2: lost, 3: lost])
        defer { list.end() }
        list.songs.dropFirst().forEach { list.coordinator.orders.playLast($0) }
        await Reachability.$assumed.withValue(true) {
            await list.coordinator.open(item: TitleHost.item(list.songs[0]))
            list.coordinator.viewModel?.onBookFinished?(list.songs[0])
            await eventually("the third lost song stands there with its sentence, or the walk went past it") {
                list.host.asked.contains(list.songs[4])
                    || (list.stands == 3 && list.notices.held != nil && !list.coordinator.isChangingTitle
                        && list.coordinator.viewModel?.isPlaying == false)
            }
            for _ in 0..<20 { await Task.yield() }
        }
        #expect(list.stands == 3, "song \(list.stands ?? -1) stands in the player")
        #expect(!list.host.asked.contains(list.songs[4]), "the walk went on behind the third lost song")
        #expect(list.coordinator.orders.ids == Array(list.songs.dropFirst()), "Up Next lost \(4 - list.coordinator.orders.ids.count) songs")
    }

    nonisolated enum Before: CaseIterable, Sendable { case theTitleEnds, theSongIsLost }

    @Test("songs of Up Next their server does not open are passed and stay in the list, behind a title that ended and behind a lost song", .ownStores,
          arguments: Before.allCases)
    func aRefusedOrderStays(_ before: Before) async throws {
        let list = try List(5, lost: before == .theSongIsLost ? [1: .gone, 2: .refused, 3: .refused] : [1: .refused, 2: .refused])
        defer { list.end() }
        let refused = before == .theSongIsLost ? [1, 2, 3] : [1, 2]
        let next = refused.count + 1
        list.songs[1...next].forEach { list.coordinator.orders.playLast($0) }
        await Reachability.$assumed.withValue(true) {
            await list.coordinator.open(item: TitleHost.item(list.songs[0]))
            list.coordinator.viewModel?.onBookFinished?(list.songs[0])
            await eventually("the song behind them stands in the player") { list.stands == next && !list.coordinator.isChangingTitle }
        }
        #expect(list.stands == next, "song \(list.stands ?? -1) stands in the player")
        #expect(refused.allSatisfy { list.coordinator.orders.ids.contains(list.songs[$0]) }, "Up Next lost songs: \(list.coordinator.orders.ids.count) are left")
        #expect(list.host.asked.filter { $0 == list.songs[2] }.count == 1, "a song that did not open was asked again at once")
    }

    @Test("a title its catalog no longer has leaves Up Next as before, and a refused song of a playing list leaves that list", .ownStores)
    func whatIsGoneLeaves() async throws {
        let list = try List(3, lost: [1: .refused])
        defer { list.end() }
        let dead = FreeCatalog.archivePrefix + "gone-\(UUID().uuidString)"
        list.host.refuses.insert(dead)
        DeadCatalogItems.note(.dead, for: dead)
        try #require(FreeCatalog.isCatalogId(dead) && DeadCatalogItems.isDead(dead), "the precondition: the catalog said that it is gone")
        await list.plays()
        try #require(list.stands == 0, "the precondition: the first song stands in the player")
        list.coordinator.orders.playLast(dead)
        await Reachability.$assumed.withValue(true) {
            list.coordinator.viewModel?.onBookFinished?(list.songs[0])
            await eventually("the third song stands in the player") { list.stands == 2 && !list.coordinator.isChangingTitle }
        }
        #expect(!list.coordinator.orders.ids.contains(dead), "a title that is gone for good stays in Up Next")
        #expect(!list.coordinator.context.ids.contains(list.songs[1]))
    }

    @Test("without a network the list stays at its song")
    func aListWithoutANetworkStays() async throws {
        let list = try List(3, lost: [0: .gone])
        defer { list.end() }
        list.coordinator.isOnline = { false }
        await list.plays()
        await eventually("the song says that it did not load") { list.notices.held?.kind == .loadFailed }
        #expect(list.stands == 0, "song \(list.stands ?? -1) stands in the player")
    }
}
#endif
