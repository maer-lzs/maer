// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What the release of an Audiobookshelf server says about a stored access.
nonisolated enum ServerRelease {
    /// Whether a server of this version refuses every access without an
    /// expiry: from 3.0 on. The first number decides, so „10.1“ is later
    /// than 3 and „3.0.0-beta“ counts; a version that does not start with a
    /// number is unknown, never guessed. Pure.
    static func endedLongLivedAccess(version: String?) -> Bool {
        guard var text = version?.trimmingCharacters(in: .whitespaces)[...] else { return false }
        if text.first == "v" { text = text.dropFirst() }
        guard let major = Int(text.prefix { $0.isASCII && $0.isNumber }) else { return false }
        return major >= 3
    }

    /// The sentence after such an update, for the card and the sign-in form.
    static var updatedSentence: String {
        String(localized: "Your server was updated. Please sign in once more; your downloads and listening progress stay.")
    }
}
