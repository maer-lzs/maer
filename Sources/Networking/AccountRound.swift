// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The accounts a running round works for. Nothing asks for them yet: every
/// round holds.
@MainActor
struct AccountRound {
    init(_ services: AccountStamp.Service...) {}

    var holds: Bool { true }

    func check() throws {}
}
