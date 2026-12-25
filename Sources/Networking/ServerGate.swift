// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The sign-in of a guard in front of the music server, typed into its
/// address (`https://name:password@host`).
nonisolated enum ServerGate {
    static let accountPrefix = "serverGate|"

    /// The step of an update: the sign-in out of the address kept before.
    static func takeFromAddress() {}
}
