// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import os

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

/// The tripwire of the log lines. A `Logger` line interpolates through
/// `OSLogInterpolation`, past the overload above. An overload here does not
/// build where it is chosen: the compiler refuses extensions of the os types
/// in a log message ("invalid log message; extending types defined in the os
/// module is not supported", measured on 2.12.2026 with a probe that was not
/// kept). So a log line that sets a secret into its text does not build, in
/// every configuration. Do not "fix" this extension; that refusal is its
/// purpose. The limit: it rests on a refusal the compiler may drop one day.
/// Then the deprecation with the message of the run still stands there, and
/// the run stops on it (`secret_in_string` in `scripts/lauf.sh`); the line
/// would write dots, never the value.
extension OSLogInterpolation {
    @available(*, deprecated, message: "a secret comes out only through reveal() at a door")
    nonisolated mutating func appendInterpolation(_ secret: Secret, privacy: OSLogPrivacy = .auto) {
        appendLiteral("••••")
    }
}
