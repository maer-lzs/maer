// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Which login "Add Feed" stores for the feed before it subscribes: what
/// was typed; with both fields empty, the login of the same provider; with
/// both empty and none, nothing. Storing an empty login deletes the one
/// kept for the feed, and an empty form is no wish to forget it.
nonisolated enum FeedLoginOnAdd {
    struct Login: Equatable, Sendable {
        var user: String
        var password: Secret
    }

    static func toStore(user: String, password: Secret, providerLogin: Login?) -> Login? {
        guard user.isEmpty, password.isEmpty else { return Login(user: user, password: password) }
        return providerLogin
    }
}
