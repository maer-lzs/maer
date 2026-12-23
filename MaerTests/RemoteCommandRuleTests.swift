// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import MediaPlayer
import Foundation
@testable import Maer

/// AirPods double press on songs = next song: for songs only the
/// track commands are on, no jumps by seconds. A song from a free
/// catalog is a song, a catalog audiobook is not.
/// „Zurueck“ in the first seconds goes to the song before, also across the
/// boundary of an entry; books, podcasts and audiobooks as before; radio
/// nothing.
struct RemoteCommandRuleTests {
    @Test("The table per title: catalog song, catalog audiobook, music, book, podcast, radio")
    func theTable() {
        typealias E = RemoteCommandRule.Enabled
        let songs = E(skip: false, track: true), spoken = E(skip: true, track: true)
        let table: [(String?, RemoteCommandRule.Kind, E)] = [
            ("jam:12345", .songs, songs),                  // Jamendo, music by kind
            ("lva:some_item#3", .songs, songs),            // a song from archive.org
            ("lv:1234", .spoken, spoken),                  // LibriVox audiobook
            ("gut:5884", .spoken, spoken),                 // Gutenberg audiobook
            ("sub:song:9", .songs, songs),                 // music from the server
            ("local:book-1", .spoken, spoken),             // audiobook
            ("rss:feed:ep-1", .spoken, spoken),            // Podcast
            ("radio:station-1", .live, E(skip: false, track: false)),
            (nil, .spoken, spoken),                        // nothing loaded
        ]
        for (id, kind, enabled) in table {
            #expect(RemoteCommandRule.kind(forItem: id) == kind, "\(id ?? "nil")")
            #expect(RemoteCommandRule.enabled(for: kind) == enabled, "\(id ?? "nil")")
        }
        #expect(MediaFamily.allCases.count == 6, "a new family needs a row here")
    }

    /// Music plays the same however it was started: every id a music start
    /// hands the player (a whole album or list, a song alone as shuffle and
    /// top songs play them, from either server) is songs to the one rule,
    /// taken from the providers' own id builders, not typed here.
    @Test("every music start path, album, list and single song of both servers, is songs to the rule")
    func everyMusicStartIsSongs() throws {
        let song = try JSONDecoder().decode(SubsonicSong.self, from: Data(#"{"id":"s1","title":"Song"}"#.utf8))
        let ids = [
            SubsonicProvider.itemId(albumId: "a1"), SubsonicProvider.itemId(playlistId: "p1"),
            SubsonicProvider.songItem(from: song).id,
            JellyfinProvider.itemId(albumId: "a1"), JellyfinProvider.itemId(playlistId: "p1"),
            JellyfinProvider.itemId(songId: "s1"),
            CatalogSongID.make(album: "lva:some_item", index: 2),
        ]
        for id in ids {
            #expect(RemoteCommandRule.kind(forItem: id) == .songs, "\(id) is not songs")
        }
    }

    /// Songs of one run, so no stored state of another meets them.
    private static func songs(_ count: Int) -> [String] {
        let run = UUID().uuidString.prefix(8)
        return (1...count).map { "sub:song:\(run)-\($0)" }
    }

    /// The title key's hop to the next title reads the orders AND the
    /// context, by the end's own rule, and keeps the context when it hops
    /// along it: a shuffled list keeps its rest in the context, and a hop
    /// that read only the orders did nothing there.
    @Test("the hop to the next title takes the orders first, then the context, and keeps the context it hops along", .ownStores)
    @MainActor
    func theSkipReadsTheContext() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let songs = Self.songs(3), order = "hop-\(UUID().uuidString)"
        let coordinator = host.coordinator()
        defer { coordinator.viewModel?.stop() }
        await Reachability.$assumed.withValue(true) {
            await coordinator.open(item: TitleHost.item(songs[0]), autoplay: false)
            coordinator.context.replace(ids: Array(songs.dropFirst()), source: "Album", whole: songs)
            #expect(coordinator.viewModel?.handleTitleButton(forward: true) == true, "the press says it did nothing")
            await eventually("the second song is open") { coordinator.viewModel != nil && coordinator.activeItem?.id == songs[1] }
            #expect(coordinator.context.ids == [songs[2]] && coordinator.context.sourceTitle == "Album", "the hop dropped the rest of the list")
            coordinator.orders.playLast(order)
            #expect(coordinator.viewModel?.handleTitleButton(forward: true) == true)
            await eventually("the order is open") { coordinator.viewModel != nil && coordinator.activeItem?.id == order }
            #expect(coordinator.context.ids.isEmpty, "a hop into the orders keeps the context it left")
        }
    }

    @Test("with nothing left the hop says so and the song stays", .ownStores)
    @MainActor
    func theHopAtTheEnd() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let song = Self.songs(1)[0]
        let coordinator = host.coordinator()
        defer { coordinator.viewModel?.stop() }
        await Reachability.$assumed.withValue(true) { await coordinator.open(item: TitleHost.item(song), autoplay: false) }
        #expect(coordinator.viewModel?.handleTitleButton(forward: true) == false)
        #expect(coordinator.activeItem?.id == song)
    }

    @Test("Back: 1 s goes to the song before, 5 s to the start; a first song with a predecessor goes to the predecessor, the very first to the start")
    func theBackRule() {
        typealias B = RemoteCommandRule.Back
        #expect(RemoteCommandRule.back(withinTrack: 5, trackIndex: 2, hasSongBefore: true) == B.startOfTrack)
        #expect(RemoteCommandRule.back(withinTrack: 1, trackIndex: 2, hasSongBefore: false) == B.previousTrack)
        #expect(RemoteCommandRule.back(withinTrack: 1, trackIndex: 0, hasSongBefore: true) == B.songBefore,
                "erster Song im Album, davor lief ein anderer: ueber die Grenze zurueck")
        #expect(RemoteCommandRule.back(withinTrack: 1, trackIndex: 0, hasSongBefore: false) == B.startOfItem,
                "der allererste Song: an den Anfang")
        #expect(RemoteCommandRule.back(withinTrack: 5, trackIndex: 0, hasSongBefore: true) == B.startOfTrack)
        #expect(RemoteCommandRule.back(withinTrack: 3, trackIndex: 0, hasSongBefore: true) == B.songBefore,
                "genau drei Sekunden zaehlen noch als Anfang")
    }

    @Test("Only a song that yields to another title is remembered")
    func whatIsRemembered() {
        #expect(RemoteCommandRule.remembersForBack(leaving: "sub:song:1", starting: "sub:song:2"))
        #expect(RemoteCommandRule.remembersForBack(leaving: "jam:1", starting: "sub:song:2"))
        #expect(!RemoteCommandRule.remembersForBack(leaving: "rss:feed:ep-1", starting: "sub:song:2"))
        #expect(!RemoteCommandRule.remembersForBack(leaving: "sub:song:1", starting: "sub:song:1"))
        #expect(!RemoteCommandRule.remembersForBack(leaving: nil, starting: "sub:song:1"))
    }

    @Test("Next after Back: the table of who comes back")
    func whatReturnsWithNext() {
        let table: [(String?, Bool)] = [
            ("sub:song:9", true),          // music from the server
            ("jam:12345", true),           // catalog song
            ("lva:some_item#3", true),     // song from archive.org
            ("lv:1234", false),            // catalog audiobook
            ("local:book-1", false),       // audiobook
            ("rss:feed:ep-1", false),      // Podcast
            ("radio:station-1", false),    // Radio
            (nil, false),                  // nothing played
        ]
        for (id, returns) in table {
            #expect(RemoteCommandRule.returnsWithNext(leaving: id) == returns, "\(id ?? "nil")")
        }
    }

    /// Its id alone says a reading; the player marks the form at the start.
    @Test("an album of archive.org that played as music is a song before and comes again with Next", .ownStores)
    @MainActor
    func aMarkedAlbumTakesTheWayBack() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let album = "lva:netlabel-\(UUID().uuidString)"
        let next = Self.songs(1)[0]
        ListeningStore.store(album, entry: ProgressMark.entry(position: 5, duration: 60, nowMs: Date().timeIntervalSince1970 * 1000,
                                                              form: .album), epoch: nil)
        #expect(ListeningStore.startedForm(album) == .album, "the precondition: the album is marked as music")
        #expect(!MediaFamily.isMusicByForm(album), "the precondition: its id alone does not say music")
        let q = orders()
        q.returnForNext(leaving: album)
        #expect(q.ids == [album], "Next does not bring the album back")
        let coordinator = host.coordinator()
        defer { coordinator.viewModel?.stop() }
        coordinator.beginOwnSession(TitleHost.item(album), origin: .mirror)
        coordinator.beginOwnSession(TitleHost.item(next), origin: .mirror)
        #expect(coordinator.songsBefore.map(\.id) == [album], "Back does not know the album")
    }

    private func orders() -> PlayQueue {
        PlayQueue(persists: false, equivalents: { [$0] })
    }

    /// Next picks what the app picks: the first playable entry.
    private func next(_ q: PlayQueue) -> String? {
        QueueContinuation.nextPlayable(ids: q.ids, isPlayable: { _ in true }, resolves: { _ in true })
    }

    @Test("Next after Back: the left song sits once at the front, two steps stack in reverse")
    @MainActor
    func theLeftSongWaitsInFront() {
        let q = orders()
        q.playLast("sub:song:x")
        // C played, Back to B: C waits at the front.
        q.returnForNext(leaving: "sub:song:c")
        #expect(q.ids == ["sub:song:c", "sub:song:x"])
        #expect(next(q) == "sub:song:c", "Weiter spielt den verlassenen Song")
        // Back once more, from B to A: B before, C behind.
        q.returnForNext(leaving: "sub:song:b")
        #expect(q.ids == ["sub:song:b", "sub:song:c", "sub:song:x"])
        #expect(next(q) == "sub:song:b")
    }

    @Test("Next after Back: an already queued song sits exactly once at the front afterwards")
    @MainActor
    func neverTwice() {
        let q = orders()
        q.playLast("sub:song:x")
        q.playLast("sub:song:c")
        q.returnForNext(leaving: "sub:song:c")
        #expect(q.ids == ["sub:song:c", "sub:song:x"])
        q.returnForNext(leaving: "sub:song:c")
        #expect(q.ids.filter { $0 == "sub:song:c" }.count == 1)
    }

    @Test("Next after Back: books, podcasts, radio and nothing leave the orders as they are")
    @MainActor
    func spokenStaysOut() {
        let q = orders()
        q.playLast("sub:song:x")
        for left in ["local:book-1", "rss:feed:ep-1", "lv:1234", "radio:station-1"] as [String?] + [nil] {
            q.returnForNext(leaving: left)
        }
        #expect(q.ids == ["sub:song:x"])
    }

    /// The song before has a stored place in its middle, so an open that
    /// resumed it would show.
    @Test("Back in the first seconds opens the song before at its start, and Next brings the left song back", .ownStores)
    @MainActor
    func theBackWiring() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let songs = Self.songs(3)
        let coordinator = host.coordinator()
        defer { coordinator.viewModel?.stop() }
        var restarted: [String] = []
        coordinator.onItemRestarted = { restarted.append($0) }
        await Reachability.$assumed.withValue(true) {
            await coordinator.open(item: TitleHost.item(songs[0]), autoplay: false)
            await coordinator.open(item: TitleHost.item(songs[1]), autoplay: false)
            coordinator.context.replace(ids: [songs[2]], source: "Album", whole: songs)
            ListeningStore.store(songs[0], entry: [20, Date().timeIntervalSince1970 * 1000, 60], in: AppStorageKeys.store)
            #expect(restarted.isEmpty, "the precondition: no song started over yet")
            #expect(coordinator.viewModel?.handleTitleButton(forward: false) == true)
            await eventually("the song before is open") { coordinator.viewModel != nil && coordinator.activeItem?.id == songs[0] }
            await eventually("the left song waits in front") { coordinator.orders.ids.first == songs[1] }
            #expect(restarted == [songs[0]], "the song before resumed instead of starting over: \(restarted)")
            #expect((coordinator.viewModel?.currentTime ?? 99) < 2, "the song before stands at its stored place")
            #expect(coordinator.context.ids == [songs[2]], "the way back dropped the list")
            #expect(coordinator.songsBefore.isEmpty, "the way back remembers the song it left")
            #expect(coordinator.viewModel?.handleTitleButton(forward: true) == true)
            await eventually("the left song is back") { coordinator.viewModel != nil && coordinator.activeItem?.id == songs[1] }
        }
    }

    @Test("a book before a song is no way back: the first song goes to its own start", .ownStores)
    @MainActor
    func noWayBackIntoABook() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let song = Self.songs(1)[0]
        let coordinator = host.coordinator()
        defer { coordinator.viewModel?.stop() }
        await Reachability.$assumed.withValue(true) {
            await coordinator.open(item: TitleHost.item("rss:back-\(UUID().uuidString):ep"), autoplay: false)
            await coordinator.open(item: TitleHost.item(song), autoplay: false)
            #expect(coordinator.songsBefore.isEmpty)
            #expect(coordinator.viewModel?.hasSongBefore?() == false)
        }
        #expect(coordinator.activeItem?.id == song)
    }

    @Test("The title buttons of the app: songs take the title path, everything else flips chapters")
    func theAppStep() {
        #expect(RemoteCommandRule.appStep(for: .songs) == .title)
        #expect(RemoteCommandRule.appStep(for: .spoken) == .chapter)
        #expect(RemoteCommandRule.appStep(for: .live) == .chapter)
        #expect(RemoteCommandRule.appStep(for: RemoteCommandRule.kind(forItem: "sub:album:1")) == .title)
        #expect(RemoteCommandRule.appStep(for: RemoteCommandRule.kind(forItem: "rss:feed:ep-1")) == .chapter)
        #expect(RemoteCommandRule.appStep(for: RemoteCommandRule.kind(forItem: "local:book-1")) == .chapter)
    }

    @Test("The title buttons are named for what they do: title for songs, otherwise chapter")
    func theKeyLabels() {
        let title = RemoteCommandRule.keyLabels(for: .title), chapter = RemoteCommandRule.keyLabels(for: .chapter)
        #expect(title.back.key == "Previous track" && title.forward.key == "Next track")
        #expect(chapter.back.key == "Previous chapter" && chapter.forward.key == "Next chapter")
        var back = title.back, forward = title.forward
        back.locale = Locale(identifier: "de")
        forward.locale = Locale(identifier: "de")
        #expect(String(localized: back) == "Vorheriger Titel")
        #expect(String(localized: forward) == "Nächster Titel")
    }

    @Test("The three kinds and their commands")
    func theKinds() {
        typealias E = RemoteCommandRule.Enabled
        #expect(RemoteCommandRule.enabled(for: .songs) == E(skip: false, track: true))
        #expect(RemoteCommandRule.enabled(for: .spoken) == E(skip: true, track: true))
        #expect(RemoteCommandRule.enabled(for: .live) == E(skip: false, track: false))
    }

    /// The line each incoming command writes is held by
    /// `PlayerViewWiresFenceTests`.
    @Test("The system's commands are on and off by the rule of the loaded title",
          arguments: [("sub:song:9", RemoteCommandRule.Kind.songs), ("rss:feed:ep-1", .spoken), ("local:book-1", .spoken), ("radio:station-1", .live)])
    @MainActor
    func theWiring(id: String, kind: RemoteCommandRule.Kind) throws {
        let media = LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: nil)
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        coordinator._seedActivePlayerForUITest(item: LibraryItem(id: id, media: media, addedAt: nil),
                                               detail: LibraryItemDetail(id: id, media: media, userMediaProgress: nil),
                                               chapters: [], currentChapterIndex: 0, isFallback: false)
        let model = try #require(coordinator.viewModel)
        let center = MPRemoteCommandCenter.shared()
        let want = RemoteCommandRule.enabled(for: kind)
        for command in [center.skipForwardCommand, center.skipBackwardCommand] { command.isEnabled = !want.skip }
        for command in [center.nextTrackCommand, center.previousTrackCommand] { command.isEnabled = !want.track }
        model.updateNowPlayingInfo()
        #expect(center.skipForwardCommand.isEnabled == want.skip && center.skipBackwardCommand.isEnabled == want.skip, "\(id)")
        #expect(center.nextTrackCommand.isEnabled == want.track && center.previousTrackCommand.isEnabled == want.track, "\(id)")
    }

    @Test("the title button of the app steps the title for a song and the chapter for everything else", .ownStores)
    @MainActor
    func theAppStepAtThePlayer() async throws {
        let host = try TitleHost(chapters: [ABSChapter(id: 0, start: 0, end: 30, title: "One"), ABSChapter(id: 1, start: 30, end: 60, title: "Two")])
        defer { host.remove() }
        var hops = 0
        let song = try await host.player(Self.songs(1)[0])
        song.onQueueSkipRequested = { hops += 1; return true }
        song.stepTitle(forward: true)
        #expect(hops == 1, "a song's button turned a chapter")
        song.stop()
        let episode = try await host.player("rss:step-\(UUID().uuidString):ep")
        episode.onQueueSkipRequested = { hops += 1; return true }
        episode.stepTitle(forward: true)
        await eventually("the second chapter") { episode.currentTime >= 30 }
        #expect(hops == 1, "a chapter's button left the title")
        episode.stop()
    }
}
#endif
