// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A number from outside as a whole number, cut toward zero. `Int(d)` stops
/// the app for a number that is not finite or lies beyond what an `Int`
/// holds, and a server can send such a number (a year of `1e30`); here it
/// is none, and the caller says what stands instead.
nonisolated enum WholeNumber {
    static func of(_ value: Double) -> Int? {
        Int(exactly: value.rounded(.towardZero))
    }

    /// A stored or carried number as a whole number.
    static func of(_ number: NSNumber) -> Int? { number.intValue }

    /// A number for a log line.
    static func logged(_ value: Double) -> Int { 0 }
}
