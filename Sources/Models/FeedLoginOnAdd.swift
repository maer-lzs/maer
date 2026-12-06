// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Which login "Add Feed" stores for the feed before it subscribes.
/// Empty shell.
nonisolated enum FeedLoginOnAdd {
    struct Login: Equatable, Sendable {
        var user: String
        var password: String
    }

    static func toStore(user: String, password: String, providerLogin: Login?) -> Login? {
        Login(user: user, password: password)
    }
}
