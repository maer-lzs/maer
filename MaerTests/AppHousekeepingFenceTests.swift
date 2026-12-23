// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
import UIKit
@testable import Maer

/// The start of the app and every scene change belonged to `LibraryView`: 42
/// singleton handles in a view whose job is hosting the tabs. They were
/// there for a single reason, namely that the library happens to be the
/// first screen.
///
/// The fence holds two things, and the second is the more important:
///
/// 1. The view does not take the housekeeping back.
/// 2. **The ORDER.** It used to be a property of a 1584-line view body and
///    could not be stated anywhere. It follows the same rule that the
///    catalog runs follow: housekeeping comes
///    AFTER the content that is waited for.
struct AppHousekeepingFenceTests {
    private func sourceText(_ relative: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
    }

    private func codeOf(_ relative: String) throws -> String {
        try sourceText(relative)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    /// The order of the start: what the person waits for, the queues and the
    /// services, the maintenance last. A slow step holds the later ones.
    @Test("the maintenance comes after the library, Continue Listening and the services")
    @MainActor
    func theStartKeepsItsOrder() async {
        var ran: [String] = []
        func step(_ name: String) async {
            ran.append(name + " begins")
            await Task.yield()
            ran.append(name + " ends")
        }
        await AppHousekeeping.start(content: { await step("content") }, queues: { await step("queues") },
                                    services: { await step("services") }, upkeep: { ran.append("upkeep") })
        #expect(ran == ["content begins", "content ends", "queues begins", "queues ends",
                        "services begins", "services ends", "upkeep"])
    }

    /// `.inactive` is neither of the two phases with work of their own, and
    /// the timer that keeps the screen awake is released all the same.
    @Test("every scene change asks the driving mode, an inactive scene too")
    @MainActor
    func anInactiveSceneReleasesTheIdleTimer() {
        let before = UIApplication.shared.isIdleTimerDisabled
        defer { UIApplication.shared.isIdleTimerDisabled = before }
        #expect(!DriveModeController.shared.isActive, "driving mode runs in the test host")
        UIApplication.shared.isIdleTimerDisabled = true
        AppHousekeeping.sceneChanged(to: .inactive)
        #expect(!UIApplication.shared.isIdleTimerDisabled)
    }
}
#endif
