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

/// A secret set into a string writes dots, and a read back of the same dots
/// does not notice. This overload writes the same dots and warns with a
/// message of its own; the run stops on that message at a place in the app
/// (`secret_in_string` in `scripts/lauf.sh`, `SecretInterpolationFenceTests`).
/// Other deprecations stay warnings.
extension DefaultStringInterpolation {
    @available(*, deprecated, message: "a secret comes out only through reveal() at a door")
    nonisolated mutating func appendInterpolation(_ secret: Secret) {
        appendLiteral(secret.description)
    }
}
