// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What a settings page writes when it saves. Pure, so the decision has a
/// witness without the page.
nonisolated enum SourcePageWrite {
    /// The address a page stores: only one the person committed (signed in,
    /// tested), never what stands half typed in the field when a switch moves
    /// or the page closes. Nil: nothing is stored.
    static func addressToStore(field: String, committed: Bool) -> String? {
        guard committed else { return nil }
        let trimmed = field.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The value of a switch a page writes on leaving: nil when the person
    /// did not change it on the page, so a value that came from the other
    /// device in the meantime stays.
    static func switchToWrite(readAtOpen: Bool, onPage: Bool) -> Bool? {
        onPage == readAtOpen ? nil : onPage
    }

    static func savesOnLeaving(addressField: String, userField: String,
                               storedAddress: String, storedUser: String) -> Bool { true }

    static func isDraft(field: String, stored: String) -> Bool { false }

    static func buttonTitle(draft: Bool) -> String { "Test connection" }
}

/// The address and user a person typed on a source page and did not sign in
/// with yet.
nonisolated enum SourceDraft {
    struct Draft: Equatable, Sendable {
        var address: String
        var user: String
    }

    static func key(service: String) -> String { "sourceDraft.\(service)" }

    static func save(_ draft: Draft, service: String, defaults: UserDefaults) {}

    static func load(service: String, defaults: UserDefaults) -> Draft? { nil }

    static func clear(service: String, defaults: UserDefaults) {}
}

/// Whether the answer to a question still belongs to what is asked now:
/// after an `await`, the address, region or choice it was asked for may have
/// changed. Pure.
nonisolated enum AskedStill {
    static func current(asked: String, now: String) -> Bool {
        asked == now
    }
}

/// The library a page keeps after the server listed its libraries. Pure.
nonisolated enum LibraryChoice {
    /// The choice a page stores: a stored one stays, also when the list
    /// lacks it, since a library missing for a while (rights, a server
    /// being rebuilt) is no wish to choose another; only no choice takes
    /// the first.
    static func kept(selected: String, answer: [String]) -> String {
        selected.isEmpty ? (answer.first ?? selected) : selected
    }

    /// The library a page shows: the stored one when the list has it, else
    /// the first, as the load takes it (`LibraryViewModel.resolveAndLoad`).
    static func shown(selected: String, answer: [String]) -> String {
        answer.contains(selected) ? selected : (answer.first ?? selected)
    }
}

/// Which way a feed is subscribed when the podcast server could take it.
/// Pure.
nonisolated enum FeedSubscribeWay {
    /// The server's subscription takes no login: a feed with one typed in
    /// stays on the device.
    static func mayGoToServer(withLogin: Bool) -> Bool {
        !withLogin
    }
}

nonisolated extension PodcastAutoDownloadRules {
    /// The episodes the automation still owns after a sweep: `present` is
    /// what the disk holds now. Before the disk was read (`scanned` false)
    /// nothing is known to be gone, and an episode whose download just
    /// `begun` has no file yet and still is the automation's.
    static func stillOwned(owned: Set<String>, present: Set<String>, scanned: Bool,
                           begun: Set<String>) -> Set<String> {
        guard scanned else { return owned }
        return owned.intersection(present.union(begun))
    }
}
