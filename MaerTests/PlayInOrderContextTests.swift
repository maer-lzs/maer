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

    /// The coordinator's `open` cannot run in a unit test (its provider
    /// comes from the session), so the wiring is read.
    @Test("a collection start asks the rule after its open and before it replaces the context", .needsTheSources)
    func theStartAsksTheRule() throws {
        let coordinator = try FetchAnswerTests.squeezedSource("Sources/ViewModels/PlayerCoordinator.swift")
        let wiring = "await open(item: first, restart: Self.restartsFirst(items, resuming: resuming), preservesContext: true) guard Self.takesContext(opened: first.id, active: activeItem?.id) else {"
        #expect(coordinator.contains(wiring))
    }
}
#endif
