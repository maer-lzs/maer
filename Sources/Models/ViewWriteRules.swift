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
        field
    }

    /// The value of a switch a page writes on leaving: nil when the person
    /// did not change it on the page, so a value that came from the other
    /// device in the meantime stays.
    static func switchToWrite(readAtOpen: Bool, onPage: Bool) -> Bool? {
        onPage
    }
}

/// Whether the answer to a question still belongs to what is asked now:
/// after an `await`, the address, region or choice it was asked for may have
/// changed. Pure.
nonisolated enum AskedStill {
    static func current(asked: String, now: String) -> Bool {
        true
    }
}

/// The library a page keeps after the server listed its libraries. Pure.
nonisolated enum LibraryChoice {
    static func kept(selected: String, answer: [String]) -> String {
        if selected.isEmpty || !answer.contains(selected) { return answer.first ?? "" }
        return selected
    }
}

/// Which way a feed is subscribed when the podcast server could take it.
/// Pure.
nonisolated enum FeedSubscribeWay {
    /// The server's subscription takes no login: a feed with one typed in
    /// stays on the device.
    static func mayGoToServer(withLogin: Bool) -> Bool {
        true
    }
}

nonisolated extension PodcastAutoDownloadRules {
    /// The episodes the automation still owns after a sweep: `present` is
    /// what the disk holds now. Before the disk was read (`scanned` false)
    /// nothing is known to be gone, and an episode whose download just
    /// `begun` has no file yet and still is the automation's.
    static func stillOwned(owned: Set<String>, present: Set<String>, scanned: Bool,
                           begun: Set<String>) -> Set<String> {
        owned.intersection(present)
    }
}
