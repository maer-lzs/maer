// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The connection test of a source form, the same for Jellyfin, gpodder
/// and Subsonic: asked as a press of the person (the answer of now, even
/// during the rest after a refused connection), a working address
/// remembered, a failure said in the sentence of what stands in the way.
@MainActor
enum SourceConnectionTest {
    /// `storedAddress` is the one the test asked, remembered when it worked;
    /// `fieldAddress` is the one typed, asked about what stands in front.
    static func run(service: KnownServer.Service, storedAddress: String, fieldAddress: String,
                    defaults: UserDefaults? = nil,
                    test: () async -> String?) async -> (message: String, isError: Bool) {
        var err = await LookupOccasion.deliberate { await test() }
        // A witness hands in its own store; the app remembers where the register lives.
        if err == nil {
            // The headers it signed in with hold from here on.
            ServerHeaders.finishAttempt(signedIn: true)
            if let defaults { KnownServers.remember(storedAddress, service: service, defaults: defaults) }
            else { KnownServers.remember(storedAddress, service: service) }
        }
        if let failure = err {
            err = await AccessGuard.sentence(after: failure, address: fieldAddress,
                                             redirect: RedirectFindings.shared.finding(at: storedAddress))
        }
        // Refused, nothing of it stays; after a success this does nothing.
        ServerHeaders.finishAttempt(signedIn: false)
        return (err ?? String(localized: "Connected."), err != nil)
    }
}
