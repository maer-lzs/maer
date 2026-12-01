// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A secret value: a password, a token, a key. It shows itself nowhere: a
/// sentence, a description, the debugger, a dump and a value holding it
/// see `••••`, a mirror has no children. It comes out only where it is used
/// (`reveal()`, counted by `SecretRevealFenceTests`).
///
/// Not `Codable`: an encoder would be a door the fence does not see. A type
/// that stores a secret writes its own `encode(to:)` with a counted
/// `reveal()`.
nonisolated struct Secret: Sendable, Equatable, CustomStringConvertible,
                           CustomDebugStringConvertible, CustomReflectable {
    private let value: String

    init(_ value: String) { self.value = value }

    /// The value, at the one place that hands it on.
    func reveal() -> String { value }

    var isEmpty: Bool { value.isEmpty }

    var description: String { "••••" }
    var debugDescription: String { "••••" }
    var customMirror: Mirror { Mirror(self, children: [:]) }
}
