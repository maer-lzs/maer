// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Combine
import Foundation

/// What the last request to each of the person's servers found about a
/// redirect to another host, by the server's address. The surfaces read it,
/// so the sentence stands once and not at every request, and it goes with the
/// next answer of the server itself or with another address.
final class RedirectFindings: ObservableObject {
    static let shared = RedirectFindings()

    @Published private(set) var findings: [String: ForeignRedirect] = [:]

    /// `finding` is nil when the request ended otherwise.
    func note(_ finding: ForeignRedirect?, server: URL) {
        // Only a change is published: every request comes by here.
        guard let key = ServerHeaderRule.key(server), findings[key] != finding else { return }
        findings[key] = finding
        NamedAddress.note(finding, server: server)
    }

    func finding(at address: String) -> ForeignRedirect? {
        ServerHeaderRule.base(typed: address).flatMap(ServerHeaderRule.key).flatMap { findings[$0] }
    }

    /// The sentences of those servers that moved, each once.
    func movedSentences(of addresses: [String]) -> [String] {
        var said: [String] = []
        for address in addresses {
            guard let finding = finding(at: address), case .moved = finding, !said.contains(finding.sentence) else { continue }
            said.append(finding.sentence)
        }
        return said
    }
}
