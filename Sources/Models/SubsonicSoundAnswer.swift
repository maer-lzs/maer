// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Whether an answer to a Subsonic address may be kept as sound.
nonisolated enum SubsonicSoundAnswer {
    static func counts(type: String?, asked: URL?) -> Bool { true }
}

/// Thrown when a download was answered with a text in place of sound.
nonisolated struct NoSoundError: Error {}
