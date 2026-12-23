// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The address of a feed, a stream or a cover as a line of the log names it.
nonisolated enum LogAddress {
    static func of(_ raw: String) -> String { raw }
}
