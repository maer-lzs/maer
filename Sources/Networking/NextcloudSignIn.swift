// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// An app password this app fetched itself, not kept yet.
nonisolated struct NextcloudAccess: Equatable, Sendable {
    let address: String
    let user: String
    let password: Secret

    static var stored: NextcloudAccess? { nil }
    func store() -> Bool { false }
}

/// The sign-in at a Nextcloud in the browser, not there yet.
@MainActor
enum NextcloudSignIn {
    enum Outcome: Equatable {
        case signedIn
        case cancelled
        case failed(String)
    }

    static func run(at typed: URL, open: (URL) -> Void,
                    keep: (_ address: String, _ user: String, _ password: String) -> Bool,
                    now: () -> Date = { Date() },
                    wait: () async throws -> Void = {}) async -> Outcome { .cancelled }
    static func signedOut(with access: NextcloudAccess?) async -> String? { nil }
    @discardableResult
    static func settle() -> Task<Void, Never>? { nil }
}
