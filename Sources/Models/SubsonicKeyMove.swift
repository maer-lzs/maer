// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The values a Subsonic server keeps under its key, taken from the key
/// without the port to the key with it.
nonisolated enum SubsonicKeyMove {
    /// One value's way from its old key to its new one.
    struct Move: Equatable, Sendable {
        let from: String
        let to: String
    }

    static func moves(address: String) -> [Move] { [] }

    @discardableResult
    static func run(address: String = AppStorageKeys.subsonicServerURLValue,
                    defaults: UserDefaults = AppStorageKeys.store) -> [Move] { [] }
}
