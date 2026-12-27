// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A premium feed replaces a free subscription of the same show. All
/// decision logic lives here, pure and CONSERVATIVE. A missed match is cheap
/// (the episode just stays unmatched), a wrong match would move progress onto
/// the wrong episode. Free/premium feeds do NOT share episode GUIDs, so the
/// match runs on enclosure URLs first (the proven Apple-import technique) and
/// falls back to title + publish-date proximity.
nonisolated enum PodcastPremiumMatch {
    /// Fallback window: premium copies are published around the free release,
    /// not at the identical timestamp.
    static let pubDateWindowMillis: Double = 48 * 3600 * 1000

    /// Lowercased, diacritic-folded, non-alphanumerics collapsed to single
    /// spaces. Tolerant against punctuation/casing noise between feed variants.
    static func normalizedTitle(_ raw: String) -> String { PodcastIdentity.comparableTitle(raw) }

    /// The keys of the feeds in `shows` known to be the show behind the feed
    /// `key`: one of the two is the other's remembered free address
    /// (`freeAddress` answers it for the id of a paid show), or both have
    /// the same title.
    static func feedsOfOneShow(with key: String, title: String?, shows: [(id: String, title: String, feedURL: String)],
                               freeAddress: (_ paidShowId: String) -> String?) -> Set<String> {
        func freeKey(_ showId: String) -> String? { freeAddress(showId).map { PodcastIdentity.feedKey($0) } }
        let freeOfTheOther = freeKey("feed:\(key)")
        return Set(shows.compactMap { show in
            let own = show.id.hasPrefix("feed:") ? String(show.id.dropFirst("feed:".count)) : PodcastIdentity.feedKey(show.feedURL)
            let isOne = freeKey(show.id) == key || freeOfTheOther == own
                || title.map { sameShow(titleA: $0, titleB: show.title) } == true
            return isOne ? own : nil
        })
    }

    /// Conservative same-show test: equal, non-empty normalized titles. It
    /// decides whether to ask for a replacement, and whether a free feed is
    /// the twin of a held paid one and is not subscribed.
    static func sameShow(titleA: String, titleB: String) -> Bool {
        PodcastIdentity.sameTitle(titleA, titleB)
    }

    /// Normalized FREE enclosure → premium guid. The bridge the import needs:
    /// Apple's rows carry the free feed's enclosures, our subscribed episodes
    /// carry the premium ones, and the two never meet by URL. Derived from
    /// `episodeMatches`, so both directions share ONE matching rule.
    static func enclosureBridge(
        free: [PodcastEpisode], premium: [PodcastEpisode]
    ) -> [String: String] {
        let matches = episodeMatches(free: free, premium: premium)
        var bridge: [String: String] = [:]
        for episode in free {
            guard let premiumGuid = matches[episode.guid] else { continue }
            let key = PodcastSubscriptions.normalizeEnclosure(episode.audioURL)
            guard !key.isEmpty else { continue }
            bridge[key] = premiumGuid
        }
        return bridge
    }

    /// freeGuid → premiumGuid. Primary: normalized enclosure URL equality.
    /// Fallback: normalized episode title UNIQUE on both sides AND publish
    /// dates within the window. Any ambiguity (duplicate enclosures/titles)
    /// yields NO match for the affected episodes.
    static func episodeMatches(
        free: [PodcastEpisode], premium: [PodcastEpisode]
    ) -> [String: String] {
        // Premium index by enclosure; collisions poison the key.
        var premiumByEnclosure: [String: String] = [:]
        var ambiguousEnclosures: Set<String> = []
        for ep in premium {
            let key = PodcastSubscriptions.normalizeEnclosure(ep.audioURL)
            guard !key.isEmpty else { continue }
            if premiumByEnclosure[key] != nil { ambiguousEnclosures.insert(key) }
            premiumByEnclosure[key] = ep.guid
        }

        // Free episodes that share an enclosure are poisoned too, and match
        // nothing, not by title either: two of them would point to one
        // premium episode, and which stand wins would hang on the order of
        // a dictionary. Before, only the premium side was poisoned.
        var freeCount: [String: Int] = [:]
        for ep in free {
            let key = PodcastSubscriptions.normalizeEnclosure(ep.audioURL)
            if !key.isEmpty { freeCount[key, default: 0] += 1 }
        }

        var result: [String: String] = [:]
        var unmatchedFree: [PodcastEpisode] = []
        for ep in free {
            let key = PodcastSubscriptions.normalizeEnclosure(ep.audioURL)
            if !key.isEmpty, freeCount[key, default: 0] > 1 { continue }
            if !key.isEmpty, !ambiguousEnclosures.contains(key),
               let premiumGuid = premiumByEnclosure[key] {
                result[ep.guid] = premiumGuid
            } else {
                unmatchedFree.append(ep)
            }
        }

        // Title+date fallback for the rest. Unique titles only, both sides.
        let matchedPremium = Set(result.values)
        var premiumByTitle: [String: [PodcastEpisode]] = [:]
        for ep in premium where !matchedPremium.contains(ep.guid) {
            let t = normalizedTitle(ep.title)
            guard !t.isEmpty else { continue }
            premiumByTitle[t, default: []].append(ep)
        }
        var freeTitleCounts: [String: Int] = [:]
        for ep in unmatchedFree {
            freeTitleCounts[normalizedTitle(ep.title), default: 0] += 1
        }
        for ep in unmatchedFree {
            let t = normalizedTitle(ep.title)
            guard !t.isEmpty, freeTitleCounts[t] == 1,
                  let candidates = premiumByTitle[t], candidates.count == 1,
                  // A date the feed does not name is no date in the window.
                  candidates[0].pubDate > 0, ep.pubDate > 0,
                  abs(candidates[0].pubDate - ep.pubDate) <= pubDateWindowMillis
            else { continue }
            result[ep.guid] = candidates[0].guid
        }
        return result
    }
}

extension PodcastPremiumMatch {
    /// The free+premium twins of the stock, or why none are offered. While
    /// unresolved token-rotation twins exist the offer is suppressed:
    /// accepting it could move progress into the copy that will not survive
    /// the merge. The suppression is said, or the pair would sit on the
    /// device with no way to it.
    enum TwinState: Equatable {
        case pairs([Pair])
        /// Suppressed until the rotation twins are collapsed (bootstrap).
        case waitingForRotationMerge
    }

    struct Pair: Equatable {
        let freeId: String
        let premiumId: String
        let title: String
    }

    /// Whether the same masked identity of a premium feed stands more than
    /// once: token rotation twins the bootstrap migration did not collapse yet.
    nonisolated static func hasUncollapsedRotationTwins(
        shows: [(id: String, title: String, feedURL: String)],
        isPremium: (String) -> Bool
    ) -> Bool {
        var seen = Set<String>()
        for show in shows where isPremium(show.feedURL) {
            if !seen.insert(PodcastIdentity.collapseKey(show.feedURL)).inserted { return true }
        }
        return false
    }

    nonisolated static func twinState(
        shows: [(id: String, title: String, feedURL: String)],
        isPremium: (String) -> Bool
    ) -> TwinState {
        if hasUncollapsedRotationTwins(shows: shows, isPremium: isPremium) { return .waitingForRotationMerge }
        return .pairs(twins(shows: shows, isPremium: isPremium)
            .map { Pair(freeId: $0.freeId, premiumId: $0.premiumId, title: $0.title) })
    }

    /// Free+premium TWINS in the existing stock. Pure: same-show title match,
    /// exactly one side premium; the repair path offers the one-tap cleanup
    /// on each pair.
    nonisolated static func twins(
        shows: [(id: String, title: String, feedURL: String)],
        isPremium: (String) -> Bool
    ) -> [(freeId: String, premiumId: String, title: String)] {
        // While the SAME masked identity exists more than once
        // (token-rotation twins not yet collapsed by the bootstrap migration),
        // the repair offer is SUPPRESSED. Accepting it could migrate the
        // progress into the copy that will not survive the merge.
        if hasUncollapsedRotationTwins(shows: shows, isPremium: isPremium) { return [] }
        // ONE offer per twin PAIR. Keyed by the free show, never
        // repeated per premium copy.
        var out: [(freeId: String, premiumId: String, title: String)] = []
        var offeredFree = Set<String>()
        let premium = shows.filter { isPremium($0.feedURL) }
        let free = shows.filter { !isPremium($0.feedURL) }
        for p in premium {
            for f in free where sameShow(titleA: f.title, titleB: p.title) {
                guard offeredFree.insert(f.id).inserted else { continue }
                out.append((freeId: f.id, premiumId: p.id, title: p.title))
            }
        }
        return out
    }
}
