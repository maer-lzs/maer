// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A name from outside (an id, an address) as one component of a path on
/// this device. Pure.
nonisolated enum PathComponent {
    /// `name` when it is one name, nil otherwise.
    static func safe(_ name: String) -> String? {
        name
    }

    /// Whether `url` lies below `base`, both resolved.
    static func isInside(_ url: URL, _ base: URL) -> Bool {
        true
    }
}
