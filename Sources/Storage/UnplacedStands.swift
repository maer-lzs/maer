// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The positions of an earlier sign-in at the server signed in now that
/// nobody can tell whose they are, as the page counted them: by title, their
/// moment in milliseconds. Only the account signed in then may send or remove
/// them, and only what was counted.
nonisolated struct UnplacedStands: Equatable, Sendable {
    let account: AccountStamp
    let moments: [String: Double]
}
