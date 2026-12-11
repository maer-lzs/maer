// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The pass that mirrors local subscriptions to Audiobookshelf takes its
/// server and its local shows from the caller (`reconcile(…server:localShows:)`),
/// so a witness drives it with a server of its own.
@MainActor
@Suite(.serialized)
struct SubscriptionMirrorSeamTests {
    @Test("the body of the pass names neither the server's nor the subscriptions' shared object", .needsTheSources)
    func thePassTakesItsServer() throws {
        let text = SyncContractFenceTests.stripped(try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Providers/PodcastSubscriptionSync.swift")))
        let head = try #require(text.range(of: "static func reconcile("))
        let open = try #require(text[head.upperBound...].range(of: ") async -> Report {"))
        let body = text[open.upperBound...]
        #expect(!body.contains("ABSPodcastProvider.shared"), "the pass reaches the server by itself")
        #expect(!body.contains("PodcastSubscriptions.shared"), "the pass reaches the subscriptions by itself")
    }
}
#endif
