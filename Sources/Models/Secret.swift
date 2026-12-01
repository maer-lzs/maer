// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A secret value: a password, a token, a key. It comes out only where it
/// is used (`reveal()`); stored, it is a plain string.
nonisolated struct Secret: Sendable, Equatable, Codable, ExpressibleByStringLiteral, CustomStringConvertible {
    private let value: String

    init(_ value: String) { self.value = value }
    init(stringLiteral value: String) { self.value = value }

    /// The value, at the one place that hands it on.
    func reveal() -> String { value }

    var isEmpty: Bool { value.isEmpty }

    var description: String { value }

    init(from decoder: Decoder) throws {
        value = try decoder.singleValueContainer().decode(String.self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}
