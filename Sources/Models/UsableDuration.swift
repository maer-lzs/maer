// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A duration from a foreign source (an import, another app's listening
/// state): one that can be counted, or nil. Pure.
nonisolated enum UsableDuration {
    static func of(_ duration: Double?) -> Double? {
        guard let duration, duration > 0 else { return nil }
        return duration
    }
}
