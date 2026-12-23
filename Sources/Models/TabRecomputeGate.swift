// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Whether a switch to a tab computes what the tab shows. The tabs stay
/// mounted and their task carries whether the tab is shown, so the task runs
/// at every switch; it computes only when the content changed since its last
/// computation, or, for a task that also fetches from far (`staleAfter`),
/// when that is old enough. Hidden, a tab never computes. Pure, so each tab's
/// gate has a witness (`HomeRecomputeGate` is Start's, with 60 s).
nonisolated enum TabRecomputeGate {
    /// The id of a tab's task: it carries whether the tab is shown, so a
    /// change that arrived while it was hidden runs the task when it appears.
    static func taskKey(isActive: Bool, content: String) -> String {
        "\(isActive)-\(content)"
    }

    static func shouldCompute(isActive: Bool, content: String, lastComputed: (content: String, at: Date)?,
                              now: Date, staleAfter: TimeInterval?) -> Bool {
        guard isActive else { return false }
        guard let last = lastComputed else { return true }
        if last.content != content { return true }
        guard let staleAfter else { return false }
        return now.timeIntervalSince(last.at) >= staleAfter
    }
}

/// The podcast tab's keys. Its task computes the sections from what this
/// device holds (no fetch), so it has no age: it computes on a change only.
/// The lock index is part of the content, so the paid shows, written by the
/// same task, follow a new sign-in.
nonisolated enum PodcastsTabKeys {
    static func content(hiddenRevision: Int, pinchflatFolded: Bool, premiumFolded: Bool,
                        sort: String, locks: String) -> String {
        "\(hiddenRevision)-\(pinchflatFolded)-\(premiumFolded)-\(sort)-\(locks)"
    }

    static func taskExtra(isActive: Bool, content: String) -> String {
        TabRecomputeGate.taskKey(isActive: isActive, content: content)
    }
}

/// The radio tab's keys. Its task loads the discovery rows from the
/// station directory, so a switch after a minute loads them again.
nonisolated enum RadioTabKeys {
    static let staleAfter: TimeInterval = 60

    static func taskKey(isActive: Bool, activeItemId: String) -> String {
        TabRecomputeGate.taskKey(isActive: isActive, content: activeItemId)
    }
}

/// The paid shows of the podcast tab, by the one rule of the lock index.
nonisolated enum PremiumShows {
    static func pick(_ shows: [PodcastShow], index: FeedLockIndex) -> [PodcastShow] {
        shows.filter { index.isPremium(feedURL: $0.feedURL) }
    }

    /// What their own row shows: folded into the subscriptions, the premium
    /// shows stand there.
    static func row(_ premium: [PodcastShow], folded: Bool) -> [PodcastShow] {
        folded ? [] : premium
    }
}

/// When Start's Discover row recomputes: the recommendations and which
/// shows this device owns, as their addresses (`ContentToken` takes no
/// order, so nothing is sorted or normalised in the body).
nonisolated enum HomeDiscoverToken {
    static func make(recommendationsEnabled: Bool, contentVersion: UInt64, ownedFeeds: [String]) -> String {
        "\(recommendationsEnabled)-\(contentVersion)-\(ContentToken.of(ownedFeeds))"
    }
}
