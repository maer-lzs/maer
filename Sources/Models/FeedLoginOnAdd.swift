// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Which login "Add Feed" stores for the feed before it subscribes: what
/// was typed; with both fields empty, the login of the same provider; with
/// both empty and none, nothing. Storing an empty login deletes the one
/// kept for the feed, and an empty form is no wish to forget it. The rule
/// holds no login of its own: the page passes its pair and gets one back,
/// so no secret is kept or taken out here.
nonisolated enum FeedLoginOnAdd {
    static func toStore<Login>(user: String, password: String, providerLogin: Login?,
                               typed: (String, String) -> Login) -> Login? {
        guard user.isEmpty, password.isEmpty else { return typed(user, password) }
        return providerLogin
    }

    enum Undo<Login> {
        case nothing
        case putBack(Login)
        case remove
    }

    static func undo<Login>(before: Login?, beforeRead: Bool, wrote: Bool) -> Undo<Login> {
        .nothing
    }
}

extension FeedLoginOnAdd.Undo: Equatable where Login: Equatable {}
