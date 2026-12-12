// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Fields of a synced document this build does not know, kept as they
/// arrived so they are written back unchanged.
nonisolated struct PassedFields: Sendable, Equatable {
    init(_ fields: [String: Any] = [:]) {}

    var dictionary: [String: Any] { [:] }

    var isEmpty: Bool { dictionary.isEmpty }

    /// These fields, with the other side's added where this side has none.
    func supplemented(by other: PassedFields) -> PassedFields { self }
}
