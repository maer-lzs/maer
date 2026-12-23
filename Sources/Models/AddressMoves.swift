// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The addresses a person left for another one of the same server. None are
/// noted yet.
nonisolated struct AddressMoves {
    init(defaults: UserDefaults) {}

    func note(from old: String, to new: String, user: String, atMs: Double) {}
}
