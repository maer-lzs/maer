// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation

/// Settings of a test's own, empty at the start, never the app's:
///
///     let own = OwnDefaults()
///     defer { own.remove() }
///
/// `reopened` reads the same settings through a new object, as the app does
/// after a restart.
nonisolated struct OwnDefaults {
    let suite: String
    let defaults: UserDefaults

    init(_ values: [String: Any] = [:]) {
        suite = "own-\(UUID().uuidString)"
        // Nil only for the app's own domain or the global one.
        defaults = UserDefaults(suiteName: suite)!
        for (key, value) in values { defaults.set(value, forKey: key) }
    }

    var reopened: UserDefaults { UserDefaults(suiteName: suite)! }

    func remove() { defaults.removePersistentDomain(forName: suite) }
}
#endif
