// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// `PlayerSourceRouter` is ONE navigation point, and `open(_:)` is its
/// door: the diagnostic line sits there, showing on the device whether a tap
/// fires and whether it routes. The router was built for exactly this reason:
/// the previous wiring through the environment could swallow a tap silently.
///
/// Two places called the registered closure DIRECTLY and so went past the
/// door, and the comment above them literally said „through the
/// ONE navigation point, not past it". A jump from a notification therefore
/// left no trace, and without a registered closure it was a silent
/// failure: exactly what the router was meant to end.
///
/// The count is the measure, not the intent: `handler` may occur outside
/// its own file EXACTLY ONCE, namely as the registration.
struct PlayerSourceDoorFenceTests {
    private func codeOf(_ relative: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    /// And the opposite direction, so the count above does not hold merely
    /// because the door has vanished: `open(_:)` says first whether a
    /// receiver is there, and then calls it.
    @Test("The door logs the target and whether a receiver stands, and then calls it")
    @MainActor
    func theDoorLogsAndThenCalls() throws {
        var steps: [String] = []
        let router = PlayerSourceRouter(log: { steps.append("log \($0)") })
        router.open(.book(itemId: "li_1"))
        #expect(!router.canRoute)
        #expect(steps == ["log PLAYERSOURCE route target=\(PlayerSourceTarget.book(itemId: "li_1").logged) handler=false"], "a tap without a receiver leaves no trace")
        steps = []
        router.handler = { target in steps.append("call \(target.logged)") }
        #expect(router.canRoute)
        router.open(.podcastEpisode(itemId: "rss:f:1"))
        let episode = PlayerSourceTarget.podcastEpisode(itemId: "rss:f:1").logged
        #expect(steps == ["log PLAYERSOURCE route target=\(episode) handler=true", "call \(episode)"])
    }
}
#endif
