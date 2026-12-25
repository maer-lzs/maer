// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The plays that wait for their music server.
@MainActor
final class HeldPlays {
    static let app = HeldPlays(database: nil)

    init(database: MaerDatabase?) {}

    func waiting(for account: String) -> [HeldPlay] { [] }
    func hold(_ play: HeldPlay) {}
    func send(for account: String, slackMs: Double, last: (String) async throws -> LastPlay,
              _ send: (String, Double) async throws -> Void) async {}
    func forget(service: String) {}
    func awaitPendingWrites() async {}
}
