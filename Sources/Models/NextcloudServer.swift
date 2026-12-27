// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// How a Nextcloud shows itself, and the forms its app "GPodder Sync"
/// speaks where they differ from the gpodder API. Pure.
nonisolated enum NextcloudServer {
    /// Where the app answers below the server's address. The long way works
    /// also on a server that rewrites no addresses.
    static let appPath = "index.php/apps/gpoddersync/"

    /// The page a Nextcloud answers without a sign-in, also while it holds
    /// back sign-ins.
    static let statusPath = "status.php"

    private struct Status: Decodable {
        let installed, maintenance, needsDbUpgrade: Bool
        let versionstring: String
    }

    private struct Refusal: Decodable { let message: String }

    /// Whether a body is that page. Its four marks count together; the name
    /// of the product does not, an owner may change it.
    static func isStatus(_ body: Data) -> Bool {
        // bearable, because a body of any other form is the answer no
        (try? JSONDecoder().decode(Status.self, from: body)) != nil
    }

    /// The word a refusal carries, empty for a wrong password; nil for a
    /// body of another form.
    static func message(_ body: Data) -> String? {
        // bearable, because a body of any other form carries no word
        (try? JSONDecoder().decode(Refusal.self, from: body))?.message
    }

    /// Whether a refusal says that the account is switched off, which no
    /// other password changes.
    static func isDisabled(_ message: String) -> Bool { message == "Account disabled" }

    /// A moment in UTC with its zone named. A moment as a number, or none,
    /// ends in an error of the server.
    static func zoned(_ timestamp: String) -> String {
        let named = timestamp.hasSuffix("Z") || timestamp.range(of: #"[+-]\d\d:\d\d$"#, options: .regularExpression) != nil
        return named ? timestamp : timestamp + "+00:00"
    }

    /// A number the server fills in as -1 where nobody named one.
    static func named(_ number: Int?) -> Int? { number.flatMap { $0 < 0 ? nil : $0 } }
}
