// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Combine
@testable import Maer

/// A music server song plays from the queue whether or not this run has
/// listed it, a heard song starts again from 0, the full player never spins
/// over nothing, and the player's music tools know both servers.
struct QueueTrackEndTests {
    /// Comments out, whitespace runs squeezed to one space: the fences look
    /// for CALLS, and a formatter's line break must not tear them.
    private static func source(_ relative: String) throws -> String {
        try FetchAnswerTests.squeezedSource(relative)
    }

    // MARK: - The queue

    @Test("Queue: a music server title plays on its own as soon as its server is set up")
    func aServerSongResolvesOnDemand() {
        for id in ["jf:song:9", "sub:song:9", "jf:album:4", "sub:album:4"] {
            let resolved = SyncCarried.resolve(itemId: id, carried: nil, known: nil, sourceConfigured: true).item
            #expect(resolved?.id == id, "\(id) with its server set up is playable from its id")
            #expect(resolved?.media == nil, "a stub: the player fetches the detail on open")
        }
        // The snapshot names it until the detail is there.
        let carried = CarriedItem(id: "jf:song:9", title: "Heroes", subtitle: "Bowie", duration: 372)
        let named = SyncCarried.resolve(itemId: "jf:song:9", carried: carried, known: nil, sourceConfigured: true).item
        #expect(named?.title == "Heroes" && named?.author == "Bowie")
        // Without its server it stays unavailable, with its reason.
        #expect(SyncCarried.resolve(itemId: "jf:song:9", carried: nil, known: nil, sourceConfigured: false).reason
                == .sourceNotConfigured(source: "jf:"))
        // What is NOT a music server's stays as it was.
        #expect(SyncCarried.resolve(itemId: "li_abc", carried: nil, known: nil, sourceConfigured: true).reason == .notInLibrary)
        #expect(SyncCarried.resolve(itemId: "rss:feed:ep", carried: nil, known: nil, sourceConfigured: true).reason == .showNotFollowed)
        #expect(SyncCarried.resolve(itemId: "local:/x.mp3", carried: nil, known: nil, sourceConfigured: true).reason == .fileNotOnDevice)
    }

    @Test("Queue: the one question resolvesOnDemand, catalog always, music server only when set up")
    func theOnDemandQuestion() {
        #expect(SyncCarried.resolvesOnDemand("lv:12", sourceConfigured: false))
        #expect(SyncCarried.resolvesOnDemand("jf:song:1", sourceConfigured: true))
        #expect(SyncCarried.resolvesOnDemand("sub:song:1", sourceConfigured: true))
        #expect(!SyncCarried.resolvesOnDemand("jf:song:1", sourceConfigured: false))
        #expect(!SyncCarried.resolvesOnDemand("li_abc", sourceConfigured: true))
        #expect(!SyncCarried.resolvesOnDemand("abspod:ep", sourceConfigured: true))
        #expect(!SyncCarried.resolvesOnDemand("radio:rb:x", sourceConfigured: true))
    }

    @Test("Queue: advancing finds a Jellyfin title that this run never listed")
    func theAdvanceFindsAnUnlistedSong() {
        // The advance's own rule with the seam's answer as `resolves`, the
        // way `PlayerCoordinator.advanceInputs` wires it; nothing is known locally.
        let resolves: (String) -> Bool = {
            SyncCarried.resolve(itemId: $0, carried: nil, known: nil, sourceConfigured: true).item != nil
        }
        #expect(QueueContinuation.nextPlayable(ids: ["local:/gone.mp3", "jf:song:7", "sub:song:8"],
                                               isPlayable: { _ in true }, resolves: resolves) == "jf:song:7",
                "was nil: `ADVANCE ends: orders=3 context=0, none playable`")
    }

    // MARK: - The end of a title

    @Test("Track end: if the server's word is missing, the local mark decides, and a heard title starts at 0")
    func aHeardSongStartsAgain() {
        // The measured case: a Jellyfin song of 272 s, heard to its end,
        // the detail without progress. It opened at 272 and ended at once.
        let heard: [Double] = [272, 1_780_000_000_000, 272]
        #expect(PlayerCoordinator.isFinishedAtOpen(serverFinished: nil, localMark: heard, duration: 272))
        #expect(PlayerCoordinator.resolvesToRestart(
            explicitRestart: false, autoplay: true,
            isFinished: PlayerCoordinator.isFinishedAtOpen(serverFinished: nil, localMark: heard, duration: 272)))
        // Played by the sentinel, and by today's duration for an old mark.
        #expect(PlayerCoordinator.isFinishedAtOpen(serverFinished: nil,
                                                   localMark: [ProgressMark.playedSentinel, 1], duration: 0))
        #expect(PlayerCoordinator.isFinishedAtOpen(serverFinished: nil, localMark: [271.5, 1], duration: 272))
        // In the middle, or no mark: resume, not restart.
        #expect(!PlayerCoordinator.isFinishedAtOpen(serverFinished: nil, localMark: [120, 1, 272], duration: 272))
        #expect(!PlayerCoordinator.isFinishedAtOpen(serverFinished: nil, localMark: nil, duration: 272))
        // The server's word wins where it has one, both ways.
        #expect(!PlayerCoordinator.isFinishedAtOpen(serverFinished: false, localMark: heard, duration: 272))
        #expect(PlayerCoordinator.isFinishedAtOpen(serverFinished: true, localMark: nil, duration: 272))
        // A silent restore still never restarts.
        #expect(!PlayerCoordinator.resolvesToRestart(explicitRestart: false, autoplay: false, isFinished: true))
    }

    @Test("Track end: a title the device holds as heard opens at its start, though its server says nothing", .needsAudio, .ownStores)
    @MainActor
    func theStartAsksTheRule() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let id = "heard-\(UUID().uuidString)", begun = "begun-\(UUID().uuidString)"
        let now = Date().timeIntervalSince1970 * 1000
        ListeningStore.store(id, entry: [60, now, 60], in: AppStorageKeys.store)
        ListeningStore.store(begun, entry: [20, now, 60], in: AppStorageKeys.store)
        let coordinator = host.coordinator()
        defer { coordinator.viewModel?.stop() }
        var restarted: [String] = []
        coordinator.onItemRestarted = { restarted.append($0) }
        await Reachability.$assumed.withValue(true) {
            await coordinator.open(item: TitleHost.item(id))
            await eventually("the heard title starts again") { restarted == [id] }
            await coordinator.open(item: TitleHost.item(begun))
        }
        #expect(restarted == [id], "the heard title did not start again, or the begun one did: \(restarted)")
    }

    // MARK: - The full player

    @Test("Full player: a loading circle only when something is loading; without a subject it is nothing")
    func theScreenNeverSpinsOverNothing() {
        #expect(PlayerScreenContent.of(hasSession: true, isLoading: true, loadError: "x") == .player)
        #expect(PlayerScreenContent.of(hasSession: false, isLoading: true, loadError: nil) == .loading)
        #expect(PlayerScreenContent.of(hasSession: false, isLoading: false, loadError: "Offline.") == .error("Offline."))
        #expect(PlayerScreenContent.of(hasSession: false, isLoading: false, loadError: nil) == .nothing,
                "the state after `STANDBY cleared live`: it spun forever")
    }

    @Test("Full player: a title change shows no loading circle between two titles, the old title stays until the new one", .ownStores)
    @MainActor
    func aTitleChangeShowsNoSpinnerBetweenTitles() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let first = "first-\(UUID().uuidString)", second = "second-\(UUID().uuidString)"
        let coordinator = host.coordinator()
        defer { coordinator.viewModel?.stop() }
        await Reachability.$assumed.withValue(true) {
            host.holds = [first, second]
            let opening = Task { await coordinator.open(item: TitleHost.item(first), autoplay: false) }
            await eventually("the first title is asked for") { host.asked.contains(first) }
            #expect(coordinator.screenContent(holdsShown: false) == .loading, "a first open without a title before it spins")
            host.release(first)
            await opening.value
            #expect(coordinator.screenContent(holdsShown: true) == .player)
            let change = Task { await coordinator.open(item: TitleHost.item(second), autoplay: false) }
            await eventually("the second title is asked for") { host.asked.contains(second) }
            #expect(coordinator.viewModel == nil, "the precondition: the change dropped the old session")
            #expect(coordinator.screenContent(holdsShown: true) == .held, "the player drops to a spinner between two titles")
            host.release(second)
            await change.value
            #expect(coordinator.screenContent(holdsShown: true) == .player && coordinator.activeItem?.id == second)
        }
        #expect(PlayerScreenContent.of(hasSession: false, isLoading: false, loadError: "x", holdsShown: true) == .error("x"),
                "a failed load hides its error behind the old title")
    }

    /// The pill above the mini bar used to read a value nobody published:
    /// measured, a hint that came without a change of `isPlaying` showed only
    /// on an unrelated redraw. Every notice of the model goes into the one
    /// channel, which the pill observes itself, in both places.
    @Test("Status notice: every notice of the model arrives in the channel, which publishes it")
    @MainActor
    func theChannelCarriesTheHint() throws {
        let id = "rss:hint-carry:\(UUID().uuidString)"
        let media = LibraryItemMedia(metadata: nil, duration: 100, chapters: nil, tracks: nil)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("notices-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let notices = PlaybackNotices(ablage: Ablage(directory: folder))
        let coordinator = CoordinatorRig.make(provider: MockProvider(), notices: notices)
        coordinator._seedActivePlayerForUITest(item: LibraryItem(id: id, media: media, addedAt: nil),
                                               detail: LibraryItemDetail(id: id, media: media, userMediaProgress: nil),
                                               chapters: [], currentChapterIndex: 0, isFallback: false)
        let model = try #require(coordinator.viewModel)
        var published = 0
        let token = notices.objectWillChange.sink { _ in published += 1 }
        defer { token.cancel() }
        let playing = model.isPlaying
        model.showSourceHint(.serverAdopted)
        #expect(model.isPlaying == playing, "the precondition: the hint came without a change of isPlaying")
        #expect(published > 0, "the channel says the hint arrived")
        #expect(notices.shown == .serverAdopted, "the channel carries the hint: \(String(describing: notices.shown))")
    }

    /// The line that says it is held by `PlayerViewWiresFenceTests`.
    @Test("Opening by an identifier that does not resolve plays nothing and leaves the running title", .ownStores)
    @MainActor
    func anUnresolvedOpenLeavesALine() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let running = "running-\(UUID().uuidString)"
        let coordinator = host.coordinator()
        defer { coordinator.viewModel?.stop() }
        await Reachability.$assumed.withValue(true) {
            await coordinator.open(item: TitleHost.item(running), autoplay: false)
            let model = coordinator.viewModel
            await coordinator.open(itemId: "rss:nobody-\(UUID().uuidString):gone")
            #expect(coordinator.activeItem?.id == running && coordinator.viewModel === model, "a tap that resolved nothing took the player")
        }
        #expect(host.asked == [running], "something was opened: \(host.asked)")
    }

    /// An open that a newer one overtook ends while the newer one still
    /// loads: read as nothing, the player would close under it.
    @Test("Full player: only the current open ends the loading", .ownStores)
    @MainActor
    func thePlayerClosesOnNothing() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let overtaken = "overtaken-\(UUID().uuidString)", newer = "newer-\(UUID().uuidString)"
        host.holds = [overtaken, newer]
        let coordinator = host.coordinator()
        defer { coordinator.viewModel?.stop() }
        await Reachability.$assumed.withValue(true) {
            let first = Task { await coordinator.open(item: TitleHost.item(overtaken), autoplay: false) }
            await eventually("the first title is asked for") { host.asked.contains(overtaken) }
            let second = Task { await coordinator.open(item: TitleHost.item(newer), autoplay: false) }
            await eventually("the newer title is asked for") { host.asked.contains(newer) }
            host.release(overtaken)
            await first.value
            #expect(coordinator.screenContent == .loading, "the overtaken open ended the loading of the newer one")
            host.release(newer)
            await second.value
            #expect(coordinator.screenContent == .player && coordinator.activeItem?.id == newer)
        }
    }

    @Test("Full player: Mark as heard empties the session only when nothing follows", .ownStores)
    @MainActor
    func markingHandsOverWhenSomethingFollows() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let heard = "heard-\(UUID().uuidString)", next = "next-\(UUID().uuidString)"
        defer { for id in [heard, next] { ListeningStore.clearBackup(id) } }
        let coordinator = host.coordinator()
        defer { coordinator.viewModel?.stop() }
        await Reachability.$assumed.withValue(true) {
            await coordinator.open(item: TitleHost.item(heard), autoplay: false)
            // The heard title stands in the lists itself: it must not follow itself.
            coordinator.orders.playLast(heard)
            coordinator.orders.playLast(next)
            coordinator.markPlayedAndAdvance(itemId: heard)
            #expect(coordinator.viewModel != nil, "the player empties though a title follows")
            await eventually("the next title is open") {
                coordinator.activeItem?.id == next && coordinator.viewModel != nil && !coordinator.isChangingTitle
            }
            #expect(!coordinator.orders.contains(heard), "the heard title stays in Up Next")
            coordinator.orders.remove(next)
            coordinator.markPlayedAndAdvance(itemId: next)
            #expect(coordinator.viewModel == nil && coordinator.activeItem == nil, "the player keeps a title nothing follows")
            #expect(coordinator.screenContent == .nothing)
        }
    }

    // MARK: - Music of both servers

    @Test("Music: the tools of the player know both servers, a Jellyfin audiobook is not music")
    func serverMusicIsBothServers() {
        for id in ["sub:song:1", "sub:album:1", "jf:song:1", "jf:album:1", "jf:playlist:1"] {
            #expect(MusicSourceRule.isServerMusic(id), "\(id)")
        }
        for id in ["jf:book:b1", "li_abc", "lv:12", "rss:f:g", "local:/a.mp3", "radio:rb:x"] {
            #expect(!MusicSourceRule.isServerMusic(id), "\(id)")
        }
    }

}
#endif
