// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Synchronization

nonisolated extension ServerHeaders {
    /// The headers of one sign-in: exactly the rows on the screen when the
    /// person pressed the button, for the address in the field. Only the
    /// requests of that sign-in carry them (`ServerHeaders.outgoing`), and
    /// nothing is laid down before it worked: a guard in front of the server
    /// would refuse the sign-in without them, and a host nobody signed in to
    /// gets no secret by typing.
    nonisolated final class Attempt: Sendable {
        let base: URL
        let headers: [ServerHeaderRule.Header]
        /// The address the sheet's server was saved under, whose headers
        /// move with it; nil where the rows are of no other address.
        let from: URL?
        /// The sheet laid its rows down for this server before anybody
        /// signed in there; it had none.
        let laidBefore: Bool
        /// Until the sign-in has its answer. What it started goes on in the
        /// same task context, and reads the kept headers from then on.
        private let running = Mutex(true)
        private let signedIn = Mutex(false)
        /// Whether it worked: the server is set up from then on, and a later
        /// refusal takes nothing from it.
        var worked: Bool { signedIn.withLock { $0 } }

        init(base: URL, headers: [ServerHeaderRule.Header], from: URL?, laidBefore: Bool = false) {
            self.base = base
            self.headers = headers
            self.from = from
            self.laidBefore = laidBefore
        }

        /// The table with this sign-in's headers in place of its server's own.
        func laid(over entries: [ServerHeaderRule.Entry]) -> [ServerHeaderRule.Entry] {
            guard running.withLock({ $0 }) else { return entries }
            let others = entries.filter { ServerHeaders.address($0.base) != ServerHeaders.address(base) }
            return headers.isEmpty ? others : others + [.init(base: base, headers: headers)]
        }

        /// Ends it; true the first time.
        fileprivate func end(signedIn worked: Bool) -> Bool {
            running.withLock { running in
                if running { signedIn.withLock { $0 = worked } }
                defer { running = false }
                return running
            }
        }
    }

    /// The sign-in this task belongs to has its answer. Once it worked its
    /// headers are laid down, and then leave the address before; one that
    /// was refused leaves nothing, also not what the sheet laid down before
    /// it. Asked again it does nothing.
    static func finishAttempt(signedIn: Bool) {
        guard let attempt, attempt.end(signedIn: signedIn) else { return }
        guard signedIn else {
            if attempt.laidBefore, !isSaved(attempt.base) { set([], for: attempt.base) }
            return
        }
        if stored(for: attempt.base) != attempt.headers {
            guard set(attempt.headers, for: attempt.base) else { return }
        }
        if let from = attempt.from { set([], for: from) }
    }

    /// Whether a source has its server at `base`, also one that never
    /// answered: the sheets of Subsonic, Jellyfin and gpodder save the
    /// address before they ask, and the server is set up from then on.
    private static func isSaved(_ base: URL) -> Bool {
        [AppStorageKeys.absSignedInServer, AppStorageKeys.subsonicServerURL, AppStorageKeys.jellyfinServerURL,
         AppStorageKeys.gpodderServerURL, AppStorageKeys.pinchflatServerURL, AppStorageKeys.maerSyncURL].contains { key in
            AppStorageKeys.string(key).flatMap { ServerHeaderRule.base(typed: $0) }.map(address) == address(base)
        }
    }
}
