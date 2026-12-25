// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What a redirect to another host says about the server that was asked.
nonisolated enum ForeignRedirect: Equatable, Sendable {
    case moved(to: String)
    case signInAhead

    static func of(asked: URL, target: URL, server: URL?) -> ForeignRedirect? { nil }

    var sentence: String { "" }
}

/// An error of a server's client that may say its request ended at a redirect
/// to another host.
nonisolated protocol SaysForeignRedirect {
    var foreignRedirect: ForeignRedirect? { get }
}
