// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A reconcile asks the server and waits. On Android a title change kept
/// the model and the late answer moved the new title. On iOS a title change
/// builds a new model and stops the old one, so the late answer meets a
/// stopped model; these witnesses hold both: one model per title, and an
/// answer after the stop changes nothing.
@Suite(.serialized)
struct ReconcileStaleTests {
    @Test("one model per title: only a freshly built model in the coordinator loads a title, and only load sets it", .needsTheSources)
    func oneModelPerTitle() throws {
        var loads: [String] = []
        for file in SourceTree.files(under: SourceTree.root.appendingPathComponent("Sources")) where file.pathExtension == "swift" {
            let text = try SourceTree.text(file)
            let n = text.components(separatedBy: ".load(item:").count - 1
            if n > 0 { loads.append("\(file.lastPathComponent) \(n)") }
        }
        #expect(loads == ["PlayerCoordinator.swift 1"], "a title is loaded into a model elsewhere: \(loads)")
        let coordinator = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/PlayerCoordinator.swift"))
        #expect(coordinator.contains("let newViewModel = PlayerViewModel(provider: provider)\n"))
        #expect(coordinator.contains("await newViewModel.load(item: detail"))
        var sets = 0
        for name in ["PlayerViewModel.swift", "PlayerViewModel+Sync.swift"] {
            let text = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/\(name)"))
            sets += text.components(separatedBy: "self.item = ").count - 1
        }
        #expect(sets == 1, "the title of a model is set outside load")
    }

    /// A model of one title whose start the server has not answered yet:
    /// loaded from a detail without the server's entry, as from a
    /// downloaded book, since a detail with one resolves the start in load.
    private static func unanswered(_ server: DeviceSwitchTests.Server, _ id: String) async throws -> PlayerViewModel {
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        let detail = try await server.fetchItemDetail(itemId: id)
        await model.load(item: LibraryItemDetail(id: detail.id, media: detail.media, userMediaProgress: nil))
        #expect(!model.startSourceResolved, "the precondition: the start is open")
        return model
    }

    @Test("an answer that comes after the stop moves nothing and says nothing on the stopped model", .timeLimit(.minutes(1)))
    func anAnswerAfterTheStopChangesNothing() async throws {
        let server = DeviceSwitchTests.Server(file: "/dev/null", duration: 3_600, position: 100)
        server.itemId = "stale-\(UUID().uuidString)"
        let model = try await Self.unanswered(server, server.itemId)
        let before = model.currentTime
        // Another device wrote further on; the answer travels for a while.
        server.position = 900
        server.lastUpdate = Date().timeIntervalSince1970 * 1000
        server.delay = 0.5
        // The stop comes once the question reached the server, while its
        // answer travels: the read says so, not a time.
        let asked = server.reads
        let reconcile = Task { await model.reconcileWithServer() }
        for await n in server.readEvents.stream where n > asked { break }
        model.stop()
        await reconcile.value
        #expect(model.currentTime == before, "the late answer moved the stopped model")
        // The file of this server never plays, so the model may say so; the
        // hint of the answer is the adopted server place.
        #expect(model.sourceHint != .serverAdopted, "the late answer left its hint on the stopped model")
        #expect(!model.startSourceResolved, "the late answer closed the start of a stopped model")
    }

    @Test("the dropped answer says so in a line", .needsTheSources)
    func theDropSaysSo() throws {
        let sync = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/PlayerViewModel+Sync.swift"))
        #expect(sync.contains("RECONCILE stale answer dropped"))
    }

    @Test("after the stop the start is not asked again", .timeLimit(.minutes(1)))
    func theRetryEndsAtTheStop() async throws {
        let server = DeviceSwitchTests.Server(file: "/dev/null", duration: 3_600, position: 100)
        server.itemId = "stale-retry-\(UUID().uuidString)"
        let model = try await Self.unanswered(server, server.itemId)
        server.offline = true
        model.isPlaying = true
        let first = Task { await model.reconcileWithServer() }
        model.keepAskingUntilAnswered(after: first)
        await first.value
        model.stop()
        server.offline = false
        let asked = server.reads
        // The loop of tries ends: its first try would come after two
        // seconds, which the window of 1.5 s before never reached.
        try await TaskWait.required(model.reconcileRetry, "the loop of tries")
        #expect(server.reads == asked, "the start was asked again after the stop")
    }
}
#endif
