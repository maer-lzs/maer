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

    /// A stored or carried number as a whole number: an integer as it is, a
    /// floating number by the rule above. `intValue` would cut either
    /// silently.
    static func of(_ number: NSNumber) -> Int? {
        CFNumberIsFloatType(number) ? of(number.doubleValue) : Int(exactly: number.int64Value)
    }

    /// A number for a log line: -1 for one the device cannot count, so the
    /// line still stands and says so.
    static func logged(_ value: Double) -> Int { of(value) ?? -1 }

    /// A number a server sent as text, by the rule above; nil for a text
    /// that is no number.
    static func of(text: String) -> Int? {
        Double(text.trimmingCharacters(in: .whitespaces)).flatMap { of($0) }
    }
}
