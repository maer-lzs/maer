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

    /// The coordinator's `open` cannot run in a unit test (its provider
    /// comes from the session), so the wiring is read: `open` hands its
    /// wish to the gate, and `start` plays on its own wish or a coalesced one.
    @Test("opening passes its wish to the gate, the start also plays on a merged one", .needsTheSources)
    func theOpenAsksTheGate() throws {
        let code = try FetchAnswerTests.squeezedSource("Sources/ViewModels/PlayerCoordinator.swift")
        #expect(code.contains("openGate.begin(itemId: item.id, restart: restart, autoplay: autoplay)"),
                "the open does not hand its wish to the gate")
        #expect(code.contains("if autoplay || openGate.playWasAsked(generation) {"),
                "the start plays only on its own wish")
    }
}

/// The real open, overtaken while it asks the network: a newer open has
/// drawn its generation and set its player meanwhile. The older open used to
/// stop that player and begin its own session after the question.
@MainActor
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
    let media = LibraryItemMedia(metadata: nil, duration: 100, chapters: nil, tracks: nil)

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
    func streamURL(forContentPath contentPath: String) -> URL? { nil }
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
@Suite(.serialized)
struct LeavingDuringOpenTests {
    /// Opens `itemId`, lets the server of Audiobookshelf leave while the
    /// detail waits, then lets the detail go.
    private func openWhileLeaving(_ itemId: String, autoplay: Bool) async throws -> PlayerCoordinator {
        let provider = HeldDetailProvider()
        let coordinator = CoordinatorRig.make(provider: provider)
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

    @Test("a server that leaves while its title waits for the detail leaves no player behind")
    func aLeavingServerWithdrawsTheOpen() async throws {
        let coordinator = try await openWhileLeaving("leave-\(UUID().uuidString)", autoplay: false)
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
        let coordinator = try await openWhileLeaving(id, autoplay: false)
        #expect(coordinator.viewModel?.item?.id == id, "the episode of a feed was withdrawn with the server")
        coordinator.viewModel?.stop()
    }

    @Test("a leaving server withdraws the open on its way and says so", .needsTheSources)
    func theLeavingSaysItWithdraws() throws {
        let code = try FetchAnswerTests.squeezedSource("Sources/ViewModels/PlayerCoordinator.swift")
        let leaving = code.components(separatedBy: "func endPlayback(ownedBy owns: (String) -> Bool, replaced: Bool = false) {").dropFirst().first ?? ""
        let body = leaving.components(separatedBy: "func close()").first ?? ""
        #expect(!leaving.isEmpty, "the precondition: the leaving reads")
        #expect(body.contains("openGate.withdraw()"), "the leaving does not withdraw the open on its way")
        #expect(body.contains("OPEN withdrawn"), "the withdrawal writes no line")
    }
}
#endif
