// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A number from outside as a whole number.
nonisolated enum WholeNumber {
    static func of(_ value: Double) -> Int? {
        value.isNaN ? 0 : Int(min(max(value, -9.0e18), 9.0e18))
    }
}
