// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

nonisolated extension ServerHeaders {
    /// The headers of one sign-in: exactly the rows on the screen when the
    /// person pressed the button, for the address in the field.
    final class Attempt: Sendable {
        let base: URL
        let headers: [ServerHeaderRule.Header]
        /// The address the sheet's server was saved under, whose headers
        /// move with it.
        let from: URL?

        init(base: URL, headers: [ServerHeaderRule.Header], from: URL?) {
            self.base = base
            self.headers = headers
            self.from = from
        }
    }

    /// The attempt this task signs in with.
    @TaskLocal static var attempt: Attempt?

    /// The attempt is over.
    static func finishAttempt(signedIn: Bool) {}
}
