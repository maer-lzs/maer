// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Whether an answer to a Subsonic address may be kept as sound, pure.
/// Subsonic answers a refusal with the status 200 and a text, so the status
/// alone would file the refusal as a track.
nonisolated enum SubsonicSoundAnswer {
    /// `asked` is the address of the request. A message is no sound, whether
    /// the server itself sent it or another host that was asked without the
    /// sign-in. Everything else counts, a general type and none too: file
    /// services often name nothing else. An address of another kind of source
    /// always counts.
    static func counts(type: String?, asked: URL?) -> Bool {
        guard asked.map(SignInReach.isSubsonic) == true, let type = type.map(TrackFileSize.canonicalType) else { return true }
        let kind = type.split(separator: "/").last.map(String.init) ?? type
        return !messages.contains(kind) && !kind.hasSuffix("+json") && !kind.hasSuffix("+xml")
    }

    private static let messages: Set = ["html", "json", "xml", "javascript", "x-javascript", "ecmascript"]
}

/// Thrown when a download was answered with a text in place of sound.
nonisolated struct NoSoundError: LocalizedError {
    var errorDescription: String? { String(localized: "The server response could not be read.") }
}
