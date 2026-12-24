// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The server is the SOURCE OF TRUTH for the group. The OPML list is
/// MIRRORED, not imported. Connect =
/// done; new channels appear on refresh by themselves; a channel deleted in
/// Pinchflat leaves the group (progress stays, like any unsubscribe). Hiding
/// a channel is the OPT-OUT exception and survives mirror runs.
///
/// Pure and fixture-tested: the diff is where a silent mistake would eat a
/// user's subscriptions, so it computes without side effects.
nonisolated enum PinchflatMirror {
    struct Diff: Equatable {
        /// Server channels not yet in the group (and not hidden). Subscribe.
        var toSubscribe: [String] = []
        /// Group members the server no longer lists. Unsubscribe (progress
        /// stays; the row simply leaves the group).
        var toUnsubscribe: [String] = []
        /// Server channels the person follows by hand. They join no group,
        /// take no login of the server and stay when the server drops them.
        var leftAlone: [String] = []
    }

    /// `serverFeeds`: xmlUrls from the OPML. `mirrored`: feed URLs currently
    /// carrying this server's origin. `own`: the feed URLs the person follows
    /// by hand, without any origin. `hidden`: the user's opt-outs (persist
    /// across runs. A hidden channel is NEVER re-subscribed).
    static func diff(serverFeeds: [String], mirrored: Set<String>, own: Set<String>,
                     hidden: Set<String>) -> Diff {
        // By the feed's own name: a feed is stored under the address that
        // answered, so the server's `http` one names the `https` one here.
        let server = Set(serverFeeds.map(PodcastIdentity.normalizeFeedURL))
        let held = Set(mirrored.union(hidden).map(PodcastIdentity.normalizeFeedURL))
        let followed = Set(own.map(PodcastIdentity.normalizeFeedURL))
        var result = Diff()
        result.leftAlone = serverFeeds.filter { followed.contains(PodcastIdentity.normalizeFeedURL($0)) }
        result.toSubscribe = serverFeeds.filter {
            let name = PodcastIdentity.normalizeFeedURL($0)
            return !held.contains(name) && !followed.contains(name)
        }
        result.toUnsubscribe = mirrored.filter { !server.contains(PodcastIdentity.normalizeFeedURL($0)) }.sorted()
        return result
    }

    /// The feeds that carry the server's login after a pass: every feed
    /// the server lists that stays in the group or joins it, where the
    /// login may go (the server's own host). Not only the new ones: a
    /// changed password reached only feeds mirrored from then on, and the
    /// group mirrored before kept the old login and stopped loading. A feed
    /// the person follows by hand keeps the sign-in they gave it.
    static func feedsTakingLogin(serverFeeds: [String], diff: Diff, mayCarry: (String) -> Bool) -> [String] {
        let without = Set(diff.toUnsubscribe + diff.leftAlone)
        return serverFeeds.filter { !without.contains($0) && mayCarry($0) }
    }

    /// Which feeds of a mirror take the server's login: those whose origin
    /// has the consent; every other origin is asked once, whatever number of
    /// feeds it holds.
    struct LoginPlan: Equatable {
        var withLogin: [String]
        var asks: [String]
        var withoutLogin: [String]
        /// The feeds of the asked origins, and every feed in the mirror's order.
        var waiting: [String] = []
        var order: [String] = []

        /// The plan after the answers: an origin said yes to takes its
        /// feeds with the login, every other asked origin without.
        func answered(yes: Set<String>) -> LoginPlan {
            let taken = Set(waiting.filter { CleartextConsent.origin(of: $0).map(yes.contains) ?? false })
            let ready = Set(withLogin)
            return LoginPlan(withLogin: order.filter { ready.contains($0) || taken.contains($0) }, asks: [],
                             withoutLogin: waiting.filter { !taken.contains($0) }, waiting: [], order: order)
        }
    }

    static func loginPlan(feeds: [String], covered: (String) -> Bool) -> LoginPlan {
        var withLogin: [String] = []
        var waiting: [String] = []
        var asks: [String] = []
        for feed in feeds {
            if covered(feed) { withLogin.append(feed); continue }
            waiting.append(feed)
            if let origin = CleartextConsent.origin(of: feed), !asks.contains(origin) { asks.append(origin) }
        }
        return LoginPlan(withLogin: withLogin, asks: asks, withoutLogin: [], waiting: waiting, order: feeds)
    }

    /// What the page says when feeds came without their login; nil for none.
    static func withoutLoginSentence(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        return String(localized: "Feeds added without their login: \(count). They are reached without encryption; a feed's login can be added on its page.")
    }

    /// The origin tag a mirrored feed carries (host-scoped, so two Pinchflat
    /// servers stay two groups).
    static func originTag(host: String) -> String { "pinchflat:\(host)" }

    /// What a re-admit of a hidden channel came to after the mirror ran:
    /// the channel is a member of the group again, or it is not, and then
    /// the reason is the switch or the server's list. The question is the
    /// MEMBERSHIP of this one channel, never the size of the group: a group
    /// with any other channel standing answered "joined" for a channel the
    /// server had long deleted.
    enum ReadmitOutcome: Equatable {
        case joined
        /// The source's OWN switch on the podcast source page.
        case switchedOff
        /// The switch is on and the source is still not live, because the
        /// podcast area it feeds is off. **Its own case, because the value
        /// that decides is COMPOSED** (`podcastsTab && pinchflatEnabled`):
        /// one sentence for both told people their switched-on switch was
        /// off. Here the second part is known by name, so it is said.
        case areaOff
        /// No server is set up, so no list was asked: the mirror returns
        /// without a request, and "the server no longer lists it" would
        /// name a list nobody read.
        case noServer
        case notListed
        /// The pass ended before it was through (the account changed or its
        /// hand-over is held), so nobody knows what the server lists.
        case notAsked
    }

    /// `sourceOn` is the switch on the page, `active` the composed answer
    /// the mirror hangs on. Only their difference tells the two apart, and
    /// only the one that really holds may be named. `serverKnown` says
    /// whether a server is set up at all, `passEnded` whether the pass was
    /// broken off.
    static func readmitOutcome(sourceOn: Bool, active: Bool, serverKnown: Bool, member: Bool, passEnded: Bool) -> ReadmitOutcome {
        guard sourceOn else { return .switchedOff }
        guard active else { return .areaOff }
        guard serverKnown else { return .noServer }
        if member { return .joined }
        return passEnded ? .notAsked : .notListed
    }
}
