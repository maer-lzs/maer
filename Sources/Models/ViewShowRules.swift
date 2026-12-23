// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Whether a pass of the start page may land. Pure.
nonisolated enum HomePass {
    /// Only the newest pass lands: one that a later pass overtook while it
    /// computed writes nothing.
    static func mayApply(pass: Int, latest: Int) -> Bool {
        pass == latest
    }

    /// The widget's rows are written only from a loaded library: a title
    /// that does not resolve yet would drop out of the widget.
    static func mayWriteWidget(libraryLoaded: Bool) -> Bool {
        libraryLoaded
    }
}

/// What the bookmarks sheet says about the connection. Pure.
nonisolated enum BookmarkSheetState {
    /// Offline only when no answer came (no status): a server that answered
    /// with an error is reachable.
    static func offline(status: Int?) -> Bool {
        status == nil
    }

    /// After a delete the server took, the sheet is online again.
    static func offlineAfterDelete(succeeded: Bool, wasOffline: Bool) -> Bool {
        succeeded ? false : wasOffline
    }

    /// What a list without a bookmark says: none stand there, or nobody
    /// knows.
    enum Empty { case none, unknown }
    /// `kept`: this device holds the list of an earlier answer.
    static func empty(answered: Bool, kept: Bool) -> Empty {
        answered || kept ? .none : .unknown
    }
}

/// The speed step a stored speed stands for. Pure.
nonisolated enum RateStep {
    /// The step nearest to `stored`: the setting keeps a Float, the steps
    /// are Doubles, and 1.1 as a Float is no 1.1 as a Double.
    static func nearest(_ stored: Float, in steps: [Double]) -> Double {
        let value = Double(stored)
        return steps.min { abs($0 - value) < abs($1 - value) } ?? value
    }
}

/// Whether the search's change of scope empties its drill. Pure.
nonisolated enum SearchDrill {
    /// A drill set together with the change of scope (the artists tile)
    /// stays; any other change of scope starts empty.
    static func clearsOnScopeChange(drillCameWithChange: Bool) -> Bool {
        !drillCameWithChange
    }
}

/// The answer of the server's library list for the catalog's offer. Pure.
nonisolated enum ServerLibraryAnswer: Equatable {
    case listed([String])
    /// The list could not be fetched: not the same as no libraries.
    case failed

    static func of(fetched: [String]?) -> ServerLibraryAnswer {
        fetched.map { .listed($0) } ?? .failed
    }
}

/// The libraries a LibriVox book can be taken into. Without a signed-in
/// audiobook server there is none to ask: no target, and no failure to
/// say. With one, an unanswered list is a failure (nil), not "none"; an
/// answer keeps its book libraries. Pure.
nonisolated enum LibriVoxTargets {
    static func of(serverAvailable: Bool, fetched: [ABSLibrary]?) -> [ABSLibrary]? {
        guard serverAvailable else { return [] }
        guard case .listed = ServerLibraryAnswer.of(fetched: fetched?.map(\.id)), let fetched else { return nil }
        return fetched.filter { ($0.mediaType ?? "book") == "book" }
    }
}

/// What the home screen's quick action does when the app leaves. Pure.
nonisolated enum QuickActionRule {
    enum Step: Equatable { case set, keep, clear }

    /// A last title that does not resolve yet keeps the action that stands;
    /// only no last title clears it.
    static func step(lastPlayedId: String?, resolvable: Bool) -> Step {
        guard lastPlayedId != nil else { return .clear }
        return resolvable ? .set : .keep
    }
}
