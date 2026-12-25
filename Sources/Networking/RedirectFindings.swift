// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What the last request to each of the person's servers found about a
/// redirect to another host.
final class RedirectFindings {
    static let shared = RedirectFindings()

    func finding(at address: String) -> ForeignRedirect? { nil }
    func movedSentences(of addresses: [String]) -> [String] { [] }
}
