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

    /// What a failed add does with the login it wrote before subscribing.
    enum Undo<Login> {
        case nothing
        case putBack(Login)
        case remove
    }

    /// The login that stood before comes back; with none before, the one
    /// written goes. When the store could not be read before (locked
    /// before the first unlock), nothing is removed that nobody could read.
    static func undo<Login>(before: Login?, beforeRead: Bool, wrote: Bool) -> Undo<Login> {
        guard wrote, beforeRead else { return .nothing }
        if let before { return .putBack(before) }
        return .remove
    }
}

extension FeedLoginOnAdd.Undo: Equatable where Login: Equatable {}
