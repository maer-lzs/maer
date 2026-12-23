// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// What a start says about its position. A start from this device's own
/// last push is no adopted server position.
struct StartHintTests {
    @Test("server at 100 s, own pushed state at 200 s and newer: the start from it says nothing; from the server it says adopted; from the local state it says local")
    func theFlushedStartSaysNothing() {
        #expect(StartHint.notice(offlineFallback: false, restoredFromLocal: false, restoredFromFlushed: true,
                                 serverProgress: 100, restart: false) == nil,
                "a start from the own push said the server's position was adopted")
        #expect(StartHint.notice(offlineFallback: false, restoredFromLocal: false, restoredFromFlushed: false,
                                 serverProgress: 100, restart: false) == .serverAdopted)
        #expect(StartHint.notice(offlineFallback: false, restoredFromLocal: true, restoredFromFlushed: false,
                                 serverProgress: 100, restart: false) == .localUsed)
        #expect(StartHint.notice(offlineFallback: true, restoredFromLocal: false, restoredFromFlushed: false,
                                 serverProgress: 100, restart: false) == .localUsed)
        #expect(StartHint.notice(offlineFallback: false, restoredFromLocal: false, restoredFromFlushed: false,
                                 serverProgress: 100, restart: true) == nil, "starting over said adopted")
        #expect(StartHint.notice(offlineFallback: false, restoredFromLocal: false, restoredFromFlushed: false,
                                 serverProgress: 0, restart: false) == nil, "a fresh title said adopted")
    }

    @Test("the load says where its start came from", .ownStores)
    @MainActor
    func theLoadAsksTheRule() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        func hint(offline: Bool = false, serverAt: Double? = nil, restart: Bool = false) async throws -> PlaybackNotice.Kind? {
            let plain = try await host.fetchItemDetail(itemId: "start-hint-\(UUID().uuidString)")
            let progress = serverAt.map { MediaProgress(currentTime: $0, duration: 60, progress: nil, isFinished: false, lastUpdate: 1_000) }
            let model = PlayerViewModel(provider: host, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
            await model.load(item: LibraryItemDetail(id: plain.id, media: plain.media, userMediaProgress: progress),
                             isOfflineFallback: offline, restart: restart)
            defer { model.stop() }
            return model.sourceHint?.kind
        }
        #expect(try await hint() == nil, "a fresh title speaks")
        #expect(try await hint(offline: true) == .localUsed)
        #expect(try await hint(serverAt: 20) == .serverAdopted)
        #expect(try await hint(serverAt: 20, restart: true) == nil, "a start over says a position it did not take")
    }
}
#endif
