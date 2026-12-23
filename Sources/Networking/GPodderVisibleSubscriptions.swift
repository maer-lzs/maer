// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// THE one answer to "which local subscriptions does
/// gpodder see". Two comparison sets carried the rule before. The conflict
/// snapshot had both halves, the main reconcile only the token half, and its
/// own comment promised the mirror exclusion it did not implement. Every
/// capsule-carrying device therefore pushed the Pinchflat mirror URLs, and
/// every device without mesh access inherited them as dead "premium" feeds
///.
///
/// Third instance of the class "rule sits only where it was reported", so
/// this is a CONSOLIDATION, not a copied filter: both call sites read this
/// type, and a project fence keeps a future third comparison set from
/// re-opening the asymmetry.
///
/// Two exclusions, two different reasons. Both permanent:
/// * **Feeds that stay home** (`PodcastSubscriptions.homeReason`): a
///   sign-in, access in the address, a premium feed, the person's own
///   server. The switch for premium feeds lifts access in the address and
///   premium, nothing else. Unseen on both sides: never pushed, never taken
///   over, never removed from the server.
/// * **Mirrors** (`origin != nil`): a mirrored server group is not
///   the user's subscription set, and mesh-less devices would inherit feeds
///   they can never reach. A leftover on the server is removed there.
nonisolated enum GPodderVisibleSubscriptions {
    struct Result {
        /// form of the feed (`form`) → raw feed URL, for everything gpodder compares.
        let byNorm: [String: String]
        /// Forms that exist locally but stay INVISIBLE to gpodder.
        /// They must not be re-adopted from the server either: a mirror or
        /// token feed sitting on the server (pushed before this rule) is a
        /// leftover to converge away, never a subscription to add locally.
        let hiddenNorms: Set<String>
        /// The part of `hiddenNorms` that stays home: a copy on the server
        /// is left there, where a mirror's copy is cleaned up.
        var homeNorms: Set<String> = []
    }

    /// Why a feed stays home, the app's rule with the own servers read once
    /// for the whole pass.
    static func homeQuestion() -> (String) -> PodcastSubscriptions.HomeReason? {
        let ownHosts = KnownServers.ownHosts()
        return { PodcastSubscriptions.homeReason($0, ownHosts: ownHosts) }
    }

    /// Whether a feed with this reason stays off the gpodder server. The
    /// switch for premium feeds speaks of access in the address; a sign-in,
    /// the own server and a mirror stay out either way.
    static func staysOff(_ reason: PodcastSubscriptions.HomeReason?, premiumOptIn: Bool) -> Bool {
        switch reason {
        case nil: false
        case .accessInAddress, .premium: !premiumOptIn
        case .login, .ownServer, .mirrored: true
        }
    }

    /// Whether one address may not go to the gpodder server for what stands
    /// in it: a sign-in before the host never goes, other access only with
    /// the switch for premium feeds. Asked for the audio address of an
    /// episode, whose feed may be open.
    static func holdsBack(_ address: String, premiumOptIn: Bool) -> Bool {
        premiumOptIn ? PodcastFeedAddress.carriesSignIn(address) : PodcastFeedAddress.carriesAccess(address)
    }

    /// Under what gpodder's four sides (device, server, synced state,
    /// recorded unsubscribe) hold a feed: its compared address, and a mark
    /// where that address drops the access of the raw one (`access_token`).
    /// Without the mark an open address and a private one of the same feed
    /// read as one, and one device's private address going is another
    /// device's open feed removed. An address whose access stands in the
    /// compared form (in the path, `token`, a sign-in) needs none.
    static func form(_ feedURL: String) -> String {
        let norm = PodcastIdentity.normalizeFeedURL(feedURL)
        return PodcastFeedAddress.carriesAccess(feedURL) && !PodcastFeedAddress.carriesAccess(norm) ? norm + privateMark : norm
    }

    private static let privateMark = "#private"

    /// The form of the same feed under its other kind of address; none for
    /// an address that shows its access itself.
    static func otherForm(_ form: String) -> String? {
        if form.hasSuffix(privateMark) { return String(form.dropLast(privateMark.count)) }
        return PodcastFeedAddress.carriesAccess(form) ? nil : form + privateMark
    }

    /// Whether this device holds the feed under its other kind of address.
    /// It holds a feed once, so the form it does not hold is no part of its
    /// comparison: neither taken over beside its own nor missed here.
    static func isHeldInOtherForm(_ form: String, local: Result) -> Bool {
        guard let other = otherForm(form), local.byNorm[form] == nil, !local.hiddenNorms.contains(form) else { return false }
        return local.byNorm[other] != nil || local.hiddenNorms.contains(other)
    }

    /// What of a state from before the forms stays: an entry that shows its
    /// access itself. Any other may stand for an open address or a private
    /// one, so it is unknown: nothing is removed because of it, and the
    /// round writes it anew.
    static func knownForms(_ stored: Set<String>) -> Set<String> {
        stored.filter(PodcastFeedAddress.carriesAccess)
    }

    /// The episode actions follow the same rule as the list: the address of
    /// a feed that stays off the server leaves in no action either. The
    /// audio address of the episode is asked on its own (`holdsBack`).
    static func mayCarryActions(feedURL: String, premiumOptIn: Bool,
                                reason: (String) -> PodcastSubscriptions.HomeReason? = { PodcastSubscriptions.homeReason($0) }) -> Bool {
        !staysOff(reason(feedURL), premiumOptIn: premiumOptIn)
    }

    /// The sentence "never synced to a gpodder server" is true only while
    /// the switch for premium feeds is off; with it on the sentence goes.
    static func saysNeverSynced(premiumOptIn: Bool) -> Bool { !premiumOptIn }

    /// Split the local subscription list into what gpodder may compare and
    /// what stays local-only. Pure over the passed list and `reason`. The
    /// `current()` convenience reads the live store.
    /// `premiumOptIn` is the per-account switch "my own server may
    /// carry my premium feeds" (`staysOff`). Mirrors stay hidden in every
    /// case, and the Basic-auth class travels through the iCloud channel
    /// instead (a URL without its credentials would be half a state).
    static func split(_ shows: [(feedURL: String, origin: String?)],
                      premiumOptIn: Bool = false,
                      reason: (String) -> PodcastSubscriptions.HomeReason? = homeQuestion()) -> Result {
        var byNorm: [String: String] = [:]
        var hidden = Set<String>()
        var home = Set<String>()
        for show in shows {
            let norm = form(show.feedURL)
            if show.origin != nil {
                hidden.insert(norm)
            } else if staysOff(reason(show.feedURL), premiumOptIn: premiumOptIn) {
                hidden.insert(norm)
                home.insert(norm)
            } else if byNorm[norm] == nil {
                byNorm[norm] = show.feedURL
            }
        }
        // A URL that appears both ways (same show mirrored AND subscribed
        // directly) stays visible. The direct subscription is the user's.
        hidden.subtract(byNorm.keys)
        home.subtract(byNorm.keys)
        return Result(byNorm: byNorm, hiddenNorms: hidden, homeNorms: home)
    }

    /// The SERVER side of the same question. Which of the server's
    /// URLs does this device see at all? A feed that stays home is
    /// invisible in BOTH directions: not adopted, not cleaned up.
    /// (Without this the asymmetry became a tug-of-war: one device pushes,
    /// the other adopts and then removes it again.) The rule lives HERE, so
    /// the fence that keeps it in one place stays honest.
    ///
    /// `local` is this pass's answer for the device's own feeds, and it
    /// wins: the keychain read again could answer differently (the device
    /// locked in between), and a feed seen on one side only reads as removed
    /// on the other. A mirror's leftover stays visible, to be cleaned up.
    static func visibleServerURLs(_ byNorm: [String: String],
                                  premiumOptIn: Bool,
                                  leftOnServer: Set<String>,
                                  local: Result = Result(byNorm: [:], hiddenNorms: []),
                                  reason: (String) -> PodcastSubscriptions.HomeReason? = homeQuestion()) -> [String: String] {
        withoutLeftOnServer(byNorm, leftOnServer).filter { norm, raw in
            if local.byNorm[norm] != nil { return true }
            if local.homeNorms.contains(norm) { return false }
            if local.hiddenNorms.contains(norm) { return true }
            if isHeldInOtherForm(norm, local: local) { return false }
            return !staysOff(reason(raw), premiumOptIn: premiumOptIn)
        }
    }

    /// The synced state as this pass sees it, and the part it does not see.
    /// A feed that stays home is no part of the comparison, but its place in
    /// the state is kept while the server holds it: once it is seen again,
    /// an unsubscribe made here meanwhile reads as one, not as a new feed
    /// of the server.
    static func syncedState(_ stored: Set<String>, server: Set<String>, visibleServer: Set<String>,
                            local: Result) -> (seen: Set<String>, unseen: Set<String>) {
        let heldOnServer = server.subtracting(visibleServer)
        let outside = heldOnServer.union(local.hiddenNorms.subtracting(visibleServer))
        return (stored.subtracting(outside), stored.intersection(heldOnServer))
    }

    /// The feeds found only on the server when this device went on with
    /// another account (`GPodderSync.continueWithThisAccount`): they came
    /// from the account before and stay where they are. Invisible in BOTH
    /// directions, like the token feeds: never taken into this account's
    /// subscriptions, never removed from the gpodder server.
    static func withoutLeftOnServer(_ byNorm: [String: String], _ leftOnServer: Set<String>) -> [String: String] {
        guard !leftOnServer.isEmpty else { return byNorm }
        return byNorm.filter { !leftOnServer.contains($0.key) }
    }

    /// Which server feeds stay there when this device goes on with another
    /// account: every one the server holds that this device does not.
    static func leftOnServer(server: Set<String>, local: Set<String>) -> Set<String> {
        server.subtracting(local)
    }

    /// A left feed this device subscribes itself later is shared again: it
    /// leaves the list, so the round sees it on the server and does not read
    /// its absence there as a removal made elsewhere.
    static func stillLeft(_ stored: Set<String>, local: Set<String>) -> Set<String> {
        stored.subtracting(local)
    }

    /// The stored list, kept to what is still left.
    @MainActor
    static func currentLeftOnServer(local: Set<String>) -> Set<String> {
        let stored = Set(AppStorageKeys.stringArray(AppStorageKeys.gpodderLeftOnServer) ?? [])
        let left = stillLeft(stored, local: local)
        if left != stored { AppStorageKeys.set(Array(left), for: AppStorageKeys.gpodderLeftOnServer) }
        return left
    }

    @MainActor
    static func current() -> Result {
        split(PodcastSubscriptions.shared.shows.map { ($0.feedURL, $0.origin) },
              premiumOptIn: AppStorageKeys.gpodderSyncsPremiumFeedsEnabled)
    }
}
