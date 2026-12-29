// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// 🔴 Hammering play under a bad network must never produce two audio
/// tracks. Every open() draws a generation, only the last one wins.
struct OpenGateTests {
    @Test("N fast taps on the SAME title ⇒ exactly ONE attempt")
    func repeatedTapsCoalesce() {
        var gate = OpenGate()
        let first = gate.begin(itemId: "A", restart: false)
        #expect(first == 1)
        // The four further taps within the time window of the hanging fetch
        // coalesce. No second start.
        for _ in 0..<4 { #expect(gate.begin(itemId: "A", restart: false) == nil) }
        #expect(gate.isCurrent(first ?? 0))
    }

    @Test("an explicit restart does NOT coalesce")
    func restartAlwaysCounts() {
        var gate = OpenGate()
        _ = gate.begin(itemId: "A", restart: false)
        #expect(gate.begin(itemId: "A", restart: true) != nil)
    }

    @Test("with different titles the LAST generation wins")
    func lastGenerationWins() {
        var gate = OpenGate()
        let a = gate.begin(itemId: "A", restart: false)!
        let b = gate.begin(itemId: "B", restart: false)!
        let c = gate.begin(itemId: "C", restart: false)!
        // The old returners recognise themselves as stale and clean up.
        #expect(!gate.isCurrent(a))
        #expect(!gate.isCurrent(b))
        #expect(gate.isCurrent(c))
    }

    @Test("a stale completion takes nothing away from the new generation")
    func staleFinishDoesNotClearTheNewer() {
        var gate = OpenGate()
        let a = gate.begin(itemId: "A", restart: false)!
        _ = gate.begin(itemId: "B", restart: false)
        gate.finish(a)                       // A returns late
        // B still keeps its coalescing protection.
        #expect(gate.begin(itemId: "B", restart: false) == nil)
    }

    /// The case measured on a cold start: the mirror opens the last title
    /// without playing, the widget's command asks to play the same title
    /// while that open runs. The coalesced call's wish stays with the
    /// running open; a new open starts without it.
    @Test("a wish to play is not lost on merging, a new opening starts without it")
    func aCoalescedPlayIsKept() {
        var gate = OpenGate()
        let silent = gate.begin(itemId: "A", restart: false, autoplay: false)!
        #expect(!gate.playWasAsked(silent), "the precondition: the running open does not play")
        #expect(gate.begin(itemId: "A", restart: false, autoplay: true) == nil, "the play coalesces")
        #expect(gate.playWasAsked(silent), "the coalesced play vanished")
        let next = gate.begin(itemId: "B", restart: false, autoplay: false)!
        #expect(!gate.playWasAsked(next), "a new open inherited an old wish")
        #expect(!gate.playWasAsked(silent), "a superseded open still plays")
        #expect(gate.begin(itemId: "B", restart: false, autoplay: false) == nil)
        #expect(!gate.playWasAsked(next), "a coalesced call without play asked to play")
    }

    @Test("a withdrawn open is no longer current, and the same title then draws anew")
    func aWithdrawnOpenLosesItsStanding() {
        var gate = OpenGate()
        let open = gate.begin(itemId: "A", restart: false, autoplay: true)!
        gate.withdraw()
        #expect(!gate.isCurrent(open), "the withdrawn open still counts as current")
        #expect(!gate.playWasAsked(open))
        #expect(gate.begin(itemId: "A", restart: false) != nil, "a new open of the same title coalesced into the withdrawn one")
    }

    @Test("a play asked while the title opens without playing is heard: the open that runs plays", .needsAudio, .ownStores, .ownWidgetFiles)
    @MainActor
    func theOpenAsksTheGate() async throws {
        let file = try TickWorkTests().tone(seconds: 100)
        defer { try? FileManager.default.removeItem(at: file) }
        let provider = HeldDetailProvider(file: file)
        let coordinator = CoordinatorRig.make(provider: provider)
        coordinator.route = { _ in provider }
        let item = LibraryItem(id: "coalesced-\(UUID().uuidString)", media: provider.media, addedAt: nil)
        let opening = Task { @MainActor in
            await Reachability.$assumed.withValue(true) { await coordinator.open(item: item, autoplay: false) }
        }
        try #require(try await provider.asked(), "the precondition: the open waits for its detail")
        await Reachability.$assumed.withValue(true) { await coordinator.open(item: item, autoplay: true) }
        #expect(coordinator.viewModel == nil, "the precondition: the second call joined the open that runs")
        provider.release()
        await opening.value
        defer { coordinator.viewModel?.stop() }
        #expect(coordinator.viewModel?.item?.id == item.id)
        #expect(coordinator.viewModel?.isPlaying == true, "the play asked during the open was lost")
    }
}

/// The real open, overtaken while it asks the network: a newer open has
/// drawn its generation and set its player meanwhile. The older open used to
/// stop that player and begin its own session after the question.
@MainActor
@Suite(.ownStores, .ownWidgetFiles)
struct OvertakenOpenTests {
    @Test("an open overtaken during its network question leaves the newer open's player as it is")
    func anOvertakenOpenTearsNothingDown() async {
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        let newer = "overtake-newer-\(UUID().uuidString)"
        let older = "overtake-older-\(UUID().uuidString)"
        let media = LibraryItemMedia(metadata: nil, duration: 100, chapters: nil, tracks: nil)
        var newerPlayer: PlayerViewModel?
        coordinator._testAfterNetworkQuestion = {
            coordinator._testBeginNewerOpen(itemId: newer)
            coordinator._seedActivePlayerForUITest(
                item: LibraryItem(id: newer, media: media, addedAt: nil),
                detail: LibraryItemDetail(id: newer, media: media, userMediaProgress: nil),
                chapters: [], currentChapterIndex: 0, isFallback: false, openedHere: true)
            newerPlayer = coordinator.viewModel
        }
        await Reachability.$assumed.withValue(true) {
            await coordinator.open(item: LibraryItem(id: older, media: media, addedAt: nil))
        }
        #expect(newerPlayer != nil, "the precondition: the newer open set its player")
        #expect(coordinator.viewModel === newerPlayer && coordinator.activeItem?.id == newer,
                "the overtaken open tore down the newer open's player")
        #expect(coordinator.loadError == nil, "the overtaken open said a failure over the newer one")
    }

    @Test("an open whose title cannot be fetched and that is overtaken while it asks for the network takes nothing from the newer one")
    func anOpenThatFailsLateTakesNothing() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let failing = "late-failing-\(UUID().uuidString)", newer = "late-newer-\(UUID().uuidString)"
        host.refuses = [failing]
        let coordinator = host.coordinator()
        defer { coordinator.viewModel?.stop() }
        AppStorageKeys.lastPlayedItemIdValue = "before-both"
        var overtaken = false
        coordinator._testAfterFailureQuestion = {
            overtaken = true
            await coordinator.open(item: TitleHost.item(newer), autoplay: false)
        }
        await Reachability.$assumed.withValue(true) {
            await coordinator.open(item: TitleHost.item(failing), autoplay: false)
        }
        #expect(overtaken, "the precondition: the newer open came during the question")
        #expect(coordinator.viewModel?.item?.id == newer)
        #expect(coordinator.activeItem?.id == newer, "the newer title plays without a name")
        #expect(AppStorageKeys.lastPlayedItemIdValue == newer, "the pointer of the newer title was taken back")
        #expect(coordinator.loadError == nil, "the overtaken open said a failure over the newer one")
    }

    @Test("a title turned away offline leaves nothing of the one it overtook while that still loads; one that stands stays",
          arguments: [true, false])
    func aRefusedOpenLeavesNoTitleWithoutAPlayer(stillLoads: Bool) async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let first = "refused-over-\(UUID().uuidString)", refused = "refused-\(UUID().uuidString)"
        if stillLoads { host.holds = [first] }
        let coordinator = host.coordinator()
        defer { coordinator.viewModel?.stop() }
        AppStorageKeys.lastPlayedItemIdValue = "before-both"
        let opening = Task { @MainActor in
            await Reachability.$assumed.withValue(true) { await coordinator.open(item: TitleHost.item(first), autoplay: false) }
        }
        if stillLoads {
            await eventually("the first title is asked for") { host.asked.contains(first) }
        } else {
            await opening.value
        }
        try #require(coordinator.activeItem?.id == first && (coordinator.viewModel == nil) == stillLoads,
                     "the precondition: the first title loads, or stands")
        await Reachability.$assumed.withValue(false) { await coordinator.open(item: TitleHost.item(refused), autoplay: false) }
        host.release(first)
        await opening.value
        #expect((coordinator.viewModel == nil) == stillLoads, "the refused tap changed the player")
        #expect(coordinator.activeItem?.id == (stillLoads ? nil : first), "the bar holds \(coordinator.activeItem?.id ?? "nothing")")
        #expect(AppStorageKeys.lastPlayedItemIdValue == (stillLoads ? "before-both" : first),
                "the pointer names \(AppStorageKeys.lastPlayedItemIdValue ?? "nothing")")
        #expect(coordinator.loadError != nil, "the refused tap said nothing")
    }

    /// When the tap that is turned away meets the title that follows by itself.
    nonisolated enum Meeting: CaseIterable, Sendable { case beforeItLoads, whileItLoads }

    @Test("a title that follows by itself and is only overtaken by a tap turned away offline stays in Up Next, and nothing starts after it",
          arguments: Meeting.allCases)
    func anOvertakenFollowerIsNoFailedOne(meeting: Meeting) async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let (coordinator, ended, follower, after) = try await Self.aTitleWithTwoWaiting(at: host)
        defer { coordinator.viewModel?.stop() }
        let refused = "refused-tap-\(UUID().uuidString)"
        func tapsOffline() async {
            await Reachability.$assumed.withValue(false) { await coordinator.open(item: TitleHost.item(refused), autoplay: false) }
        }
        var met = false
        if meeting == .whileItLoads {
            host.holds = [follower]
        } else {
            coordinator._testAfterNetworkQuestion = {
                // The tap asks the network too, and is not met by another one.
                if !met {
                    met = true
                    await tapsOffline()
                }
            }
        }
        coordinator.viewModel?.onBookFinished?(ended)
        if meeting == .whileItLoads {
            await eventually("the title that follows is asked for") { host.asked.contains(follower) }
            await tapsOffline()
            met = true
            host.release(follower)
        }
        await eventually("the advance is over") { met && !coordinator.isAdvancing }
        #expect(!host.asked.contains(after), "a title nobody wanted started")
        #expect(coordinator.orders.ids == [follower, after], "Up Next holds \(coordinator.orders.ids)")
        #expect(coordinator.activeItem?.id == (meeting == .whileItLoads ? nil : ended), "the bar holds \(coordinator.activeItem?.id ?? "nothing")")
    }

    @Test("a title that follows by itself and cannot be fetched is passed and stays in Up Next, and the next one starts")
    func aFailedFollowerGivesWay() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let (coordinator, ended, follower, after) = try await Self.aTitleWithTwoWaiting(at: host)
        defer { coordinator.viewModel?.stop() }
        host.refuses = [follower]
        coordinator.viewModel?.onBookFinished?(ended)
        await eventually("the title after it is open") { coordinator.viewModel?.item?.id == after && !coordinator.isAdvancing }
        #expect(host.asked.contains(follower) && coordinator.activeItem?.id == after)
        #expect(coordinator.orders.contains(follower), "the title that failed is gone from Up Next")
    }

    /// A title that stands, and two that wait in Up Next.
    private static func aTitleWithTwoWaiting(at host: TitleHost) async throws
        -> (coordinator: PlayerCoordinator, ended: String, follower: String, after: String) {
        let ended = "sub:song:ended-\(UUID().uuidString)"
        let follower = "sub:song:follower-\(UUID().uuidString)", after = "sub:song:after-\(UUID().uuidString)"
        let coordinator = host.coordinator()
        coordinator.isOnline = { true }
        await Reachability.$assumed.withValue(true) { await coordinator.open(item: TitleHost.item(ended), autoplay: false) }
        coordinator.orders.playLast(follower)
        coordinator.orders.playLast(after)
        try #require(coordinator.viewModel?.item?.id == ended && coordinator.orders.ids == [follower, after],
                     "the precondition: a title stands and two wait")
        return (coordinator, ended, follower, after)
    }
}

/// A source whose detail waits until the witness lets it go.
@MainActor
final class HeldDetailProvider: AudioProvider {
    var providerId: String { "held-detail" }
    var keepsMarksOnDevice: Bool { false }
    var capabilities: ProviderCapabilities { [.progressSync] }
    var streamAuthHeaders: [String: String] { [:] }
    var isAvailable: Bool { true }
    var accessUnknown: Bool { false }
    private var waiting: CheckedContinuation<Void, Never>?
    private let file: URL?
    let media: LibraryItemMedia

    /// `file`: the sound of the title, 100 s; without one it has no track.
    init(file: URL? = nil) {
        self.file = file
        media = LibraryItemMedia(metadata: nil, duration: 100, chapters: nil, tracks: file.map { _ in
            [ABSAudioTrack(index: 0, startOffset: 0, duration: 100, contentUrl: "sound", metadata: nil)]
        })
    }

    func fetchLibraries() async throws -> [ABSLibrary] { [] }
    func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
    func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
        await withCheckedContinuation { waiting = $0 }
        return LibraryItemDetail(id: itemId, media: media, userMediaProgress: nil)
    }
    /// Waits until the detail is asked, up to two seconds.
    func asked() async throws -> Bool {
        for _ in 0..<200 where waiting == nil { try await Task.sleep(for: .milliseconds(10)) }
        return waiting != nil
    }
    func release() { waiting?.resume(); waiting = nil }
    func coverURL(forItemId itemId: String) -> URL? { nil }
    func streamURL(forContentPath contentPath: String) -> URL? { file }
    func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
    func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
    func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
    func createBookmark(itemId: String, time: Double, title: String) async throws {}
    func deleteBookmark(itemId: String, time: Double) async throws {}
}

/// A server leaves (sign out, removed) while an open of its title waits for
/// the detail: the open does not stand up afterwards with the player of the
/// server that left. An open of another source stands.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles)
struct LeavingDuringOpenTests {
    /// Opens `itemId`, lets the server of Audiobookshelf leave while the
    /// detail waits, then lets the detail go.
    private func openWhileLeaving(_ itemId: String, autoplay: Bool,
                                  withdrawn: @escaping @MainActor (String) -> Void = { _ in }) async throws -> PlayerCoordinator {
        let provider = HeldDetailProvider()
        let coordinator = CoordinatorRig.make(provider: provider)
        coordinator.saysWithdrawn = withdrawn
        coordinator.route = { _ in provider }
        let item = LibraryItem(id: itemId, media: provider.media, addedAt: nil)
        let opening = Task { @MainActor in
            await Reachability.$assumed.withValue(true) {
                await coordinator.open(item: item, autoplay: autoplay)
            }
        }
        try #require(try await provider.asked(), "the precondition: the open waits for its detail")
        coordinator.endPlayback(ownedBy: ItemNamespace.isAudiobookshelf)
        provider.release()
        await opening.value
        return coordinator
    }

    @Test("a server that leaves while its title waits for the detail leaves no player behind, and one line says why")
    func aLeavingServerWithdrawsTheOpen() async throws {
        let id = "leave-\(UUID().uuidString)"
        var said: [String] = []
        let coordinator = try await openWhileLeaving(id, autoplay: false, withdrawn: { said.append($0) })
        #expect(said == [id], "the open went away without its one line: \(said)")
        #expect(coordinator.viewModel == nil, "the open stood up after its server left")
        #expect(coordinator.activeItem == nil)
        #expect(coordinator.loadError == nil, "the withdrawn open said a failure")
        #expect(!coordinator.isLoading)
    }

    @Test("also when the open wished to play")
    func aLeavingServerWithdrawsAPlayingOpen() async throws {
        let coordinator = try await openWhileLeaving("leave-play-\(UUID().uuidString)", autoplay: true)
        #expect(coordinator.viewModel == nil, "the open stood up after its server left")
        #expect(coordinator.activeItem == nil)
        coordinator.viewModel?.stop()
    }

    @Test("a server that leaves while a feed episode loads leaves that open standing")
    func anotherSourceStands() async throws {
        let id = "rss:leave-\(UUID().uuidString)"
        var said: [String] = []
        let coordinator = try await openWhileLeaving(id, autoplay: false, withdrawn: { said.append($0) })
        #expect(said.isEmpty, "a line speaks of an open that stands: \(said)")
        #expect(coordinator.viewModel?.item?.id == id, "the episode of a feed was withdrawn with the server")
        coordinator.viewModel?.stop()
    }
}
#endif
