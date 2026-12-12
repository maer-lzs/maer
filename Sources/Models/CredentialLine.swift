// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The keychain line of a sign-in: the user, a newline, the password. The
/// one place that builds and splits it; the password may itself hold a
/// newline, so the split is at the first one.
nonisolated enum CredentialLine {
    static func line(user: String, password: String) -> String {
        user + "\n" + password
    }

    /// The user and the password of a line; nil for a line without a newline.
    static func split(_ raw: String) -> (user: String, password: String)? {
        guard let separator = raw.firstIndex(of: "\n") else { return nil }
        return (String(raw[..<separator]), String(raw[raw.index(after: separator)...]))
    }
}
