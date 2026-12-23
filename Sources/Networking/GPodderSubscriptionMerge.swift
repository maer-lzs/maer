// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Pure 3-way merge decision for the gpodder subscription sync, extracted so
/// the mass-delete guard is unit-testable. A server answer that is empty or
/// sharply shortened must not translate into local mass-unsubscribes.
nonisolated struct GPodderSubscriptionMerge: Equatable {
    var addToServer: Set<String> = []
    var addLocally: Set<String> = []
    var removeFromServer: Set<String> = []
    var removeLocally: Set<String> = []
    /// The removals the guard BLOCKED (would have happened without the guard).
    /// Kept for the diagnostic log so a suspected loss can be traced whether the
    /// remove was applied or vetoed. They are NOT applied.
    var blockedRemoveLocally: Set<String> = []
    var blockedRemoveFromServer: Set<String> = []
    /// The 2–3-feed removals awaiting a SECOND consecutive confirmation. Held
    /// this run, persisted, and applied only if the same diff still stands next
    /// run. Caller stores these and feeds them back as `pendingRemove*`.
    var pendingRemoveLocally: Set<String> = []
    var pendingRemoveFromServer: Set<String> = []
    /// Human-readable reason when a plausibility guard fired (nil = clean run).
    var warning: String?
    /// Set when the LOSS SIGNATURE (local empty ∧ prev full ∧
    /// server full) triggered the pure server adoption. The caller logs it.
    var recoveredFromServer = false
    /// False when the guard fired: the last-synced state must stay untouched,
    /// otherwise the surviving feeds would be pushed to the server as "newly
    /// subscribed" on the next run and the incident would be papered over.
    var mayUpdatePrevState: Bool = true

    /// A remove batch is implausible when it exceeds BOTH a small absolute
    /// count and a relative share of the affected side. A single unsubscribe
    /// (the everyday case) always passes.
    static func removesImplausible(count: Int, of total: Int) -> Bool {
        guard count > 1 else { return false }
        return count > 3 || Double(count) / Double(max(total, 1)) > 0.3
    }

    /// Confirmation for the 2–3-feed edge case: a SINGLE removal applies at once
    /// (the everyday unsubscribe, unchanged); 2–3 feeds must have been pending
    /// from the PREVIOUS run (`prevPending`) to apply now. A first-time 2–3 diff
    /// is only held (returned as pending), so a one-off race/glitch self-heals
    /// next run instead of removing anything. Pure/tested.
    /// Confirmation for removals. LOCAL side (server removed a feed.
    /// Cross-device convergence): a SINGLE applies at once, 2–3 need the
    /// second consecutive sync (unchanged semantics).
    /// SERVER side (`requireIntentForSingles`): a remove pushed
    /// TOWARD the server applies immediately only with USER intent (UI
    /// unsubscribe); DERIVED singles. The loss class that nibbled the
    /// server copy. Wait for the second consecutive confirmation too.
    static func confirmRemovals(candidates: Set<String>, prevPending: Set<String>,
                                userIntent: Set<String> = [],
                                requireIntentForSingles: Bool = false)
        -> (apply: Set<String>, pending: Set<String>) {
        if !requireIntentForSingles, candidates.count <= 1 {
            return (candidates, [])   // local single: immediate (unchanged)
        }
        let intended = candidates.intersection(userIntent)
        let confirmed = candidates.intersection(prevPending)
        let apply = intended.union(confirmed)
        return (apply, candidates.subtracting(apply))
    }

    /// The unsubscribes a round leaves behind it although it sent none of
    /// them. Kept, each would take a feed from the server that the person
    /// subscribes on another client one day, without the guard and without
    /// the second confirmation. Pure.
    /// - Subscribed here again: spent.
    /// - A first round (`prev` empty): spent, it is from before this account.
    /// - The server does not hold the feed, or it is one this device does
    ///   not compare: spent, but not on an answer the guard distrusts.
    /// - In the synced state while it is out of the comparison
    ///   (`unseenPrev`): kept, it is sent once the feed is seen again.
    static func spentUnsubscribes(_ userRemoved: Set<String>, local: Set<String>, server: Set<String>, prev: Set<String>,
                                  unseenPrev: Set<String>, serverIsTrusted: Bool) -> Set<String> {
        userRemoved.subtracting(unseenPrev).filter {
            local.contains($0) || prev.isEmpty || (serverIsTrusted && !server.contains($0))
        }
    }

    /// `hiddenLocally`: normalized URLs that exist locally but are
    /// invisible to gpodder (token feeds, Pinchflat mirrors. See
    /// GPodderVisibleSubscriptions). They are absent from `local` by
    /// construction, so a copy still sitting on the server would otherwise
    /// read as "new on the server" and be subscribed a SECOND time. They
    /// stay adoptable-never; their removal from the server runs through the
    /// normal guarded path (prev ∩ server − local), which is exactly how the
    /// leftovers converge away.
    static func compute(local: Set<String>, server: Set<String>, prev: Set<String>,
                        pendingRemoveLocally prevPendingLocal: Set<String> = [],
                        pendingRemoveFromServer prevPendingServer: Set<String> = [],
                        userRemovedLocally: Set<String> = [],
                        hiddenLocally: Set<String> = [],
                        serverListIsEmpty: Bool? = nil)
        -> GPodderSubscriptionMerge {
        var merge = GPodderSubscriptionMerge()

        // Empty server answer while we clearly had a synced state: treat the
        // whole answer as suspect and change NOTHING on either side. A list
        // that holds only feeds this device does not compare is no empty one.
        if serverListIsEmpty ?? server.isEmpty, !local.isEmpty, !prev.isEmpty {
            merge.warning = "gpodder returned an empty subscription list. Sync skipped to protect \(local.count) local feeds."
            merge.mayUpdatePrevState = false
            return merge
        }

        // The LOSS SIGNATURE. The local store is empty while prev AND
        // server hold a real state. But the emptiness only counts as LOSS
        // where it is NOT explained by user intents: unsubscribing the LAST
        // feed legitimately empties the store, and the signature must not
        // resurrect it on every sync.
        if local.isEmpty, !prev.isEmpty, !server.isEmpty {
            let explained = userRemovedLocally.intersection(prev)
            let unexplained = server.subtracting(explained)
            if unexplained.isEmpty {
                // Fully user-explained → no recovery; fall through to the
                // normal path, where the intent removes propagate.
            } else {
                merge.addLocally = unexplained.subtracting(hiddenLocally)
                merge.recoveredFromServer = true
                // The explained removes still go out (user intent, immediate).
                merge.removeFromServer = explained.intersection(server)
                merge.warning = "local subscriptions were empty. Recovered \(unexplained.count) feeds from the server."
                return merge
            }
        }

        merge.addToServer = local.subtracting(server).subtracting(prev)
        // Subscribed and unsubscribed here since the last round: the server
        // holds the feed, the prior state does not know it yet. The
        // unsubscribe goes out instead of the feed coming back. A first
        // round (no prior state) stays the plain union: an unsubscribe from
        // before the sign-in is not meant for this server.
        let unsubscribed = prev.isEmpty ? [] : userRemovedLocally.subtracting(local)
        merge.addLocally = server.subtracting(local).subtracting(prev)
            .subtracting(hiddenLocally).subtracting(unsubscribed)
        let removeFromServer = prev.union(unsubscribed).intersection(server).subtracting(local)
        let removeLocally = prev.intersection(local).subtracting(server)

        // Local side: guard (>3/>30%) unchanged; else 2–3 need confirmation.
        if removesImplausible(count: removeLocally.count, of: local.count) {
            merge.warning = "gpodder answer would unsubscribe \(removeLocally.count) of \(local.count) local feeds. Skipped as implausible."
            merge.mayUpdatePrevState = false
            merge.blockedRemoveLocally = removeLocally
        } else {
            let c = confirmRemovals(candidates: removeLocally, prevPending: prevPendingLocal)
            merge.removeLocally = c.apply
            merge.pendingRemoveLocally = c.pending
            if !c.pending.isEmpty { merge.mayUpdatePrevState = false }
        }
        // Server side: same shape. But USER-intended removes never count
        // toward implausibility (unsubscribing all five feeds is a decision,
        // not a glitch).
        // Cleanup: a hidden feed (mirror/token) STILL sitting on the
        // server is a leftover from before the rule. Removing it is a
        // grounded decision, not a suspect derivation, so it does not count
        // toward implausibility, the same treatment a user's own
        // unsubscribe gets. Without this the everyday case. More than three
        // mirrored capsules. Would be blocked FOREVER instead of cleaned.
        // The second-confirmation guard still applies: it runs through the
        // existing intent channel, no new sync path.
        let cleanupIntent = hiddenLocally.intersection(removeFromServer)
        let derivedServerRemoves = removeFromServer
            .subtracting(userRemovedLocally).subtracting(cleanupIntent)
        if removesImplausible(count: derivedServerRemoves.count, of: server.count) {
            let text = "local state would unsubscribe \(removeFromServer.count) of \(server.count) server feeds. Skipped as implausible."
            merge.warning = merge.warning.map { $0 + " " + text } ?? "gpodder: " + text
            merge.mayUpdatePrevState = false
            merge.blockedRemoveFromServer = removeFromServer
        } else {
            let c = confirmRemovals(candidates: removeFromServer, prevPending: prevPendingServer,
                                    userIntent: userRemovedLocally.union(cleanupIntent),
                                    requireIntentForSingles: true)
            merge.removeFromServer = c.apply
            merge.pendingRemoveFromServer = c.pending
            if !c.pending.isEmpty { merge.mayUpdatePrevState = false }
        }
        return merge
    }
}
