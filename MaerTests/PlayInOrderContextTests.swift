// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A collection start takes its context only where its open stood: an open
/// turned away (offline with a title not on the device) or overtaken by a
/// newer one left the running title with the new collection's rest as its
/// context, and the end of that title went on into a collection nobody
/// started.
struct PlayInOrderContextTests {
    @Test("the rule: the context goes with the open only when the opened title is the active one")
    func theRule() {
        #expect(PlayerCoordinator.takesContext(opened: "A", active: "A"))
        #expect(!PlayerCoordinator.takesContext(opened: "A", active: "B"), "a turned away or overtaken open")
        #expect(!PlayerCoordinator.takesContext(opened: "A", active: nil), "no session after the open")
    }

    /// Offline, a title that is not on the device is turned away before
    /// anything of the running session is touched.
    @Test("a collection start that is turned away leaves the running title's context as it was")
    @MainActor
    func theStartAsksTheRule() async {
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        coordinator.context.replace(ids: ["rest-1", "rest-2"], source: "Running", whole: ["rest-0", "rest-1", "rest-2"])
        let started = ["a", "b"].map { LibraryItem(id: "in-order-\($0)-\(UUID().uuidString)", media: nil, addedAt: nil) }
        await Reachability.$assumed.withValue(false) {
            await coordinator.playInOrder(items: started, contextSource: "New")
        }
        #expect(coordinator.activeItem == nil, "the precondition: the open was turned away")
        #expect(coordinator.context.ids == ["rest-1", "rest-2"], "the running title goes on into a collection nobody started")
        #expect(coordinator.context.sourceTitle == "Running")
        #expect(coordinator.context.whole == ["rest-0", "rest-1", "rest-2"])
    }
}
#endif
