// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// What an account heard stays its own when another one signs in: a write
/// that fails after the switch does not wait in the queue under the next
/// account, and the player that ends with the switch writes nothing with
/// its access. Every other failure queues as before.
extension SignOutSuites {
@MainActor
@Suite(.serialized)
struct LeftAccountStandTests {
    typealias Door = SignOutSuites.TokenRenewalTests.MemoryDoor
    /// The one title the loopback server answers for.
    private static let id = "title"
    private static let path = "/api/me/progress/title"

    private func client(_ server: RenewalLoopback, token: Secret) throws -> APIClient {
        let client = APIClient(baseURL: try #require(URL(string: server.address)), token: token)
        client.renewalDoor = Door(renewal: "r1").door
        client.updateRenewal("r1")
        return client
    }

    /// The title at 20 s, playing, its writes going through `client`.
    private func playing(through write: @escaping (String, Double, Double, Bool) async throws -> Void,
                         file: String) async throws -> PlayerViewModel {
        await Self.clean()
        let source = HaltStandTests.Server(file: file, position: 5)
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await source.fetchItemDetail(itemId: Self.id))
        await model.reconcileWithServer()
        source.write = write
        model.player = nil
        model.isPlaying = true
        model.currentTime = 20
        ListeningStore.record(Self.id, position: 20, duration: 60, atMs: Date().timeIntervalSince1970 * 1000)
        return model
    }

    private static func clean() async {
        await SyncQueue.shared.remove(itemId: id, ifStill: SyncQueue.shared.pendingUpdate(itemId: id))
        ListeningStore.clearBackup(id)
        ListeningStore.forgetUserDeleted(id)
    }

    private func waitFor(_ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(10)
        while !condition(), Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
    }

    private func written(_ server: RenewalLoopback, with access: String) -> Int {
        server.requests.filter { $0.path == Self.path && $0.authorization == access }.count
    }

    /// The door asks a 401 a second time after half a second; the switch
    /// lands in that time.
    @Test("a stand refused after a switch waits in no queue, at the same server and at another, and stays on the device", .needsAudio,
          arguments: [true, false])
    func aRefusedStandIsNotQueued(sameServer: Bool) async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let first = try await RenewalLoopback.start(.rotate), second = try await RenewalLoopback.start(.rotate)
        defer { first.stop(); second.stop() }
        let client = try client(first, token: "old")
        let model = try await playing(through: client.updateProgress, file: file.path)
        let round = Task { await model.syncProgress(.seek) }
        await waitFor { written(first, with: "Bearer old") == 1 }
        try #require(written(first, with: "Bearer old") == 1, "the precondition: the write is on its way")
        if !sameServer { client.updateBaseURL(try #require(URL(string: second.address))) }
        client.updateToken("new")
        client.updateRenewal("r9")
        await round.value
        #expect(SyncQueue.shared.pendingUpdate(itemId: Self.id) == nil, "the stand waits for the next account")
        #expect(written(first, with: "Bearer new") + written(second, with: "Bearer new") == 0, "it was sent with the next access")
        #expect(ListeningStore.backup(Self.id)?.first == 20, "the device lost the stand")
        await Self.clean()
    }

    @Test("a write that gets no answer after a switch waits in no queue either", .needsAudio)
    func anUnansweredStandIsNotQueued() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let first = try await RenewalLoopback.start(.rotate), second = try await RenewalLoopback.start(.rotate)
        defer { second.stop() }
        let client = try client(first, token: "old")
        let model = try await playing(through: client.updateProgress, file: file.path)
        let round = Task { await model.syncProgress(.seek) }
        await waitFor { written(first, with: "Bearer old") == 1 }
        first.stop()
        client.updateBaseURL(try #require(URL(string: second.address)))
        client.updateToken("new")
        client.updateRenewal("r9")
        await round.value
        #expect(SyncQueue.shared.pendingUpdate(itemId: Self.id) == nil, "the stand waits for the next account")
        await Self.clean()
    }

    @Test("a title of the account before that ends with the switch writes nothing to the next one", .needsAudio)
    func theStopOfASwitchWritesNothing() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let server = try await RenewalLoopback.start(.rotate)
        defer { server.stop() }
        // The next account's access holds already when the player ends.
        let client = try client(server, token: "new")
        let model = try await playing(through: client.updateProgress, file: file.path)
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        coordinator._testAdopt(model)
        coordinator.endPlayback(ownedBy: { $0 == Self.id }, replaced: true)
        try await TaskWait.required(model.stopRound, "the stop's round")
        #expect(written(server, with: "Bearer new") == 0, "the stand went into the next account: \(server.requests)")
        #expect(SyncQueue.shared.pendingUpdate(itemId: Self.id) == nil)
        await Self.clean()
    }

    @Test("a sign-out alone keeps the stop's stand in the queue as before", .needsAudio)
    func theStopOfASignOutQueues() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let server = try await RenewalLoopback.start(.rotate)
        defer { server.stop() }
        let client = try client(server, token: "old")
        client.clearToken()
        let model = try await playing(through: client.updateProgress, file: file.path)
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        coordinator._testAdopt(model)
        coordinator.endPlayback(ownedBy: { $0 == Self.id })
        try await TaskWait.required(model.stopRound, "the stop's round")
        #expect(SyncQueue.shared.pendingUpdate(itemId: Self.id)?.currentTime == 20)
        await Self.clean()
    }

    nonisolated static let ordinary: [any Error & Sendable] = [CancellationError(), URLError(.notConnectedToInternet), URLError(.cancelled),
                                                               APIError.http(500, ""), APIError.accessNotRenewed]

    @Test("every failure of the sign-in that holds queues the stand as before, an ordinary cancellation too", .needsAudio, arguments: 0..<5)
    func anOrdinaryFailureQueues(_ index: Int) async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let failure = Self.ordinary[index]
        let model = try await playing(through: { _, _, _, _ in throw failure }, file: file.path)
        await model.syncProgress(.seek)
        #expect(SyncQueue.shared.pendingUpdate(itemId: Self.id)?.currentTime == 20, "\(failure)")
        await Self.clean()
    }

    @Test("a finished mark refused after a switch is said to the person and waits in no queue", .needsAudio)
    func aMarkIsNotQueued() async throws {
        await Self.clean()
        let source = HaltStandTests.Server(file: "/dev/null", position: 5)
        source.write = { _, _, _, _ in throw SignInLeft() }
        let entry = LibraryEntry(item: LibraryItem(id: Self.id, media: nil, addedAt: nil), progress: nil)
        let outcome = await BookFinishMark.apply(entry, target: true, progress: nil, provider: source,
                                                 coordinator: CoordinatorRig.make(provider: source), libraryViewModel: nil)
        #expect(outcome.step == .refuse && outcome.reason?.isEmpty == false, "\(outcome)")
        #expect(SyncQueue.shared.pendingUpdate(itemId: Self.id) == nil)
        await Self.clean()
    }

    @Test("a bookmark refused after a switch waits in no queue, one that failed otherwise does")
    func aBookmarkIsNotQueued() {
        let queue = BookmarkQueue.shared
        let itemId = "left-\(UUID().uuidString)"
        #expect(!queue.enqueue(.create(itemId: itemId, time: 10, title: "a"), after: SignInLeft()))
        #expect(!queue.pendingOps().contains { $0.itemId == itemId }, "the bookmark waits for the next account")
        #expect(queue.enqueue(.create(itemId: itemId, time: 20, title: "b"), after: URLError(.notConnectedToInternet)))
        #expect(queue.pendingOps().contains { $0.itemId == itemId })
        queue.enqueue(.delete(itemId: itemId, time: 10))
        queue.enqueue(.delete(itemId: itemId, time: 20))
    }

    @Test("Fence: every place that queues after a failed request hands the failure to the queue, and only a sign-in replaces an account", .needsTheSources)
    func theFailureIsHandedOn() throws {
        func code(_ path: String) throws -> String { try FetchAnswerTests.squeezedSource(path) }
        let sync = try code("Sources/ViewModels/PlayerViewModel+Sync.swift")
        #expect(sync.components(separatedBy: "after: error)").count - 1 == 2, "a round or a mark queues without its failure")
        #expect(try code("Sources/ViewModels/BookFinishMark.swift").components(separatedBy: "after: error)").count - 1 == 1)
        #expect(try code("Sources/Views/BookmarksSheet.swift").components(separatedBy: "after: error)").count - 1 == 2)
        let auth = try code("Sources/ViewModels/AuthViewModel.swift")
        #expect(auth.contains("if switched { await Self.forgetFormerServer(replaced: true) }"), "the switch ends the player as a sign-out does")
        #expect(auth.components(separatedBy: "replaced: true").count - 1 == 1)
    }
}
}
#endif
