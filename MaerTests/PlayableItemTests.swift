// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
@testable import Maer

/// "Not in memory" must not mean "does not exist".
///
/// Three device findings, one mistake: playlist rows went dead raw-id lines,
/// the queue went visually empty and the advancer ended silently. All three
/// asked the session cache, which answers catalogue ids only from session
/// memory. A catalogue id is self-describing and resolves on demand.
struct PlayableItemTests {
    @MainActor
    @Test("a catalogue id answers a playable item after a cold start")
    func catalogIdsResolveOnDemand() {
        // Names no run has seen, so no cache of the session knows them.
        let run = UUID().uuidString
        for id in ["lva:cold-\(run)#3", "lva:cold-\(run)", "lv:\(run)"] {
            #expect(AppSession.shared.playableItem(forId: id)?.id == id, "\(id) went dead")
        }
    }

    @MainActor
    @Test("other namespaces keep the cache answer — absent stays absent")
    func otherNamespacesStayAuthoritative() {
        // A server title without its server really is unavailable here; a
        // fabricated stub would promise a playback that cannot start. Whether
        // the server is set up is the witness's to say, not the simulator's
        // sign-in (the session hands its server's state into the same rule,
        // `WitnessStateFenceTests`).
        #expect(SyncCarried.resolve(itemId: "sub:never-seen", carried: nil, known: nil, sourceConfigured: false).item == nil)
        #expect(SyncCarried.resolve(itemId: "jf:never-seen", carried: nil, known: nil, sourceConfigured: false).item == nil)
        #expect(AppSession.shared.playableItem(forId: "radio:never-\(UUID().uuidString)") == nil)
        #expect(AppSession.shared.playableItem(forId: "weird:never-\(UUID().uuidString)") == nil)
    }

    /// The advancer's decision with on-demand resolution: a queue holding only
    /// a cold catalogue id no longer ends silently before it.
    @Test("the queue advancer reaches a cold catalogue entry")
    func advancerReachesColdCatalogEntry() {
        let ids = ["sub:gone", "lva:cold#2"]
        let next = QueueContinuation.nextPlayable(
            ids: ids,
            isPlayable: { _ in true },
            // Nothing is known here and no server is set up: the seam's own answer.
            resolves: { SyncCarried.resolve(itemId: $0, carried: nil, known: nil, sourceConfigured: false).item != nil })
        #expect(next == "lva:cold#2")
    }
}
