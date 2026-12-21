// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The log line of one step of a start, so a device log carries the same
/// number as the signpost without Instruments: the step, its milliseconds,
/// how often it ran in this process, and the size of what it built where it
/// has one.
nonisolated enum StartLine {
    static func text(step: String, ms: Int, call: Int, size: Int?) -> String {
        let line = "STARTUP step=\(step) ms=\(ms) call=\(call)"
        guard let size else { return line }
        return line + " size=\(size)"
    }
}
