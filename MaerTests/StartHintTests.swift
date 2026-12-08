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

    @Test("the load says the notice of the rule", .needsTheSources)
    func theLoadAsksTheRule() throws {
        let text = try FetchAnswerTests.squeezedSource("Sources/ViewModels/PlayerViewModel.swift")
        #expect(text.contains("if let hint = StartHint.notice(offlineFallback: isOfflineFallback, restoredFromLocal: restoredFromLocal, restoredFromFlushed: restoredFromFlushed, serverProgress: serverProgress, restart: restart) { showSourceHint(hint) }"),
                "the load decides its notice by itself")
    }
}
#endif
