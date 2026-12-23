// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import OSLog
@testable import Maer

/// An action of the person that the server did not take is not done: the
/// surfaces that swallowed it (`try?`) and showed the change as made now
/// ask the answer and say a refusal (`actionFailedAlert`).
@MainActor
struct ActionFailureTests {
    private static func squeezed(_ relative: String) throws -> String {
        try FetchAnswerTests.squeezedSource(relative)
    }

    @Test("a change of a list or a favourite the server refuses reaches the surface with its number, and the favourite stays as it was",
          arguments: ["star", "updatePlaylist", "deletePlaylist"])
    func aRefusedChangeReachesTheSurface(_ endpoint: String) async throws {
        let stand = try await SubsonicStand.start(["getStarred2": #""starred2": {"album": []}"#])
        defer { stand.stop() }
        #expect(await stand.provider.isStarred(itemId: "sub:album:al-1") == false)
        let change: () async throws -> Void = {
            switch endpoint {
            case "star": try await stand.provider.setStar(itemId: "sub:album:al-1", starred: true)
            case "updatePlaylist": try await stand.provider.renamePlaylist(itemId: "sub:playlist:pl-1", newName: "New")
            default: try await stand.provider.deletePlaylist(itemId: "sub:playlist:pl-1")
            }
        }
        stand.refuse(endpoint)
        #expect(await ActionRefusal.of("change", logger: .music, change) == ActionRefusal(code: 70), "the refusal was swallowed")
        #expect(await stand.provider.isStarred(itemId: "sub:album:al-1") == false, "the heart shows what the server never took")
        stand.refuse(endpoint, false)
        #expect(await ActionRefusal.of("change", logger: .music, change) == nil, "a taken change counts as refused")
        #expect(await stand.provider.isStarred(itemId: "sub:album:al-1") == (endpoint == "star"))
    }

    /// A press while the automatic pass runs: no pass ran, so the line does
    /// not say "Nothing to sync.".
    @Test("a sync that did not run because one was running does not say nothing to do")
    func aPassThatDidNotRunSaysNothing() {
        var running = PodcastSubscriptionSync.Report()
        running.alreadyRunning = true
        #expect(running.summary == nil, "a pass that did not run claims there was nothing to sync")
        #expect(PodcastSubscriptionSync.Report().summary == String(localized: "Nothing to sync."))
        var some = PodcastSubscriptionSync.Report()
        some.pushed = 2
        #expect(some.summary == String(localized: "\(2) subscriptions mirrored to server"))
    }
}
#endif
