// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// How a typed server address is reached: encrypted, unencrypted inside a
/// private network or a mesh, or unencrypted across the open internet. Only
/// the last is said at the source and asked before a sign-in; inside a home
/// network or a mesh the person chose plain http on purpose.
///
/// Read from what is typed, by the one reading of an address (no scheme is
/// https). No name is looked up: a name that points to a home address from
/// inside the home counts as public, because nothing typed says otherwise.
nonisolated enum CleartextAddress {
    enum Reach: Equatable {
        case encrypted
        case privateOrMesh
        case `public`
    }

    static func reach(of typed: String) -> Reach {
        .encrypted
    }

    /// Whether a sign-in at this address asks first.
    static func asksBeforeSignIn(_ typed: String) -> Bool {
        false
    }
}
