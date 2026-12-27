// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The stable ids of the podcast stock and the merging of duplicates: the
/// feed key and its hash, the comparable form of a feed address, the masked
/// form for display and logs, and the migration that re-keys shows and
/// episodes and folds twins of one feed together. Pure, one implementation,
/// no seam: a witness calls the functions. What reads the settings (the
/// premium and block markings) stays with the subscriptions.
nonisolated enum PodcastIdentity {
    /// A show title in a form that compares: lowercased, without diacritics,
    /// every run of other signs one space.
    static func comparableTitle(_ raw: String) -> String {
        raw.lowercased()
            .folding(options: [.diacriticInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Whether two titles name one show: equal in that form, and not empty.
    static func sameTitle(_ a: String, _ b: String) -> Bool {
        let title = comparableTitle(a)
        return !title.isEmpty && title == comparableTitle(b)
    }

    /// Deterministic key of a feed (an FNV-1a-shaped hash, hex, over the
    /// normalised URL). Replaces the previously used `String.hashValue`,
    /// which was re-seeded on each app start and thus caused duplicates and
    /// progress loss.
    nonisolated static func feedKey(_ feedURL: String) -> String {
        stableHash(normalizeFeedURL(feedURL))
    }

    /// A token address as a measuring line, never the token: the feed key
    /// (the same on every device), a hash of the address exactly as held or
    /// fetched, and whether it carries capitals. Two devices' lines with the
    /// same key and a different address hash hold different addresses.
    nonisolated static func addressLine(_ feedURL: String) -> String {
        let key = feedKey(feedURL).prefix(8)
        let address = stableHash(feedURL).prefix(8)
        let capitals = feedURL.contains { $0.isUppercase }
        return "key=\(key) addr=\(address) capitals=\(capitals)"
    }

    /// FNV-1a with the FNV prime, but NOT the FNV offset basis: the start
    /// value lacks the last digit of 14695981039346656037, so the result is
    /// not FNV-1a (the empty string gives 14650fb0739d0383, not
    /// cbf29ce484222325). It must never be "corrected": every feed key, show
    /// id and position key built from it would change, and every stored one
    /// would be orphaned. `PodcastSubscriptionsHashTests` holds two values.
    nonisolated static func stableHash(_ s: String) -> String {
        String(StableHash.fnv1a64(s, basis: StableHash.legacyBasis), radix: 16)
    }

    /// Query parameters that carry feed IDENTITY. Two URLs differing in one of
    /// these are DIFFERENT feeds (private tokens, CMS show selectors) and must
    /// not collapse into one subscription. Everything else (tracking params
    /// etc.) is still stripped. The secret ones are the one set of
    /// `PodcastFeedAddress`.
    nonisolated private static let identityQueryParams: Set<String> =
        PodcastFeedAddress.secretQueryParams.union(["id", "show", "feed", "user", "podcast"])

    /// The id of the show an episode belongs to, as the show itself carries
    /// it (`PodcastShow.id`): `rss:<feed key>:<guid>` gives `feed:<feed key>`,
    /// `abspod:<item>:<episode>` gives `abspod:<item>`. Everything a person
    /// sets for a show is stored under it, so whoever reads a show's own
    /// value from an episode asks here. The fold of the statistics
    /// (`AppStorageKeys.podcastShowId`) is another key.
    nonisolated static func showId(ofEpisode id: String) -> String? {
        guard let fold = AppStorageKeys.podcastShowId(forEpisodeId: id) else { return nil }
        guard ItemNamespace.isRSS(id) else { return fold }
        return fold.split(separator: ":", maxSplits: 1).last.map { "feed:\($0)" }
    }

    /// The show behind a statistics key. Episode ids are `rss:<feed key>:<guid>`
    /// and the statistics fold them to `rss:<feed key>`, while a show's own
    /// id is `feed:<feed key>`; the two never matched, so the statistics
    /// page showed keys instead of names.
    ///
    /// `heard` are the stocks that remember a show without following it
    /// (the listen log, the episodes kept from browsing): each entry carries
    /// its feed address and the show's name. A show listened to for hours
    /// and then unsubscribed, or only ever browsed, still has its name
    /// there.
    nonisolated static func showTitle(for showId: String, in shows: [PodcastShow],
                                      heard: [(feedURL: String, title: String)] = []) -> String? {
        if let direct = shows.first(where: { $0.id == showId }) { return direct.title }
        let parts = showId.split(separator: ":", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        let key = String(parts[1])
        if let followed = shows.first(where: { $0.id == "feed:\(key)" || feedKey($0.feedURL) == key }) {
            return followed.title
        }
        return heard.first { !$0.title.isEmpty && feedKey($0.feedURL) == key }?.title
    }

    /// Provider premium: the comparable host of a feed URL.
    /// Scheme/`www.` stripped, lowercased, up to the first path segment.
    nonisolated static func feedHost(_ raw: String) -> String {
        var s = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        s = s.replacingOccurrences(of: "https://", with: "")
             .replacingOccurrences(of: "http://", with: "")
        if s.hasPrefix("www.") { s.removeFirst(4) }
        if let slash = s.firstIndex(where: { $0 == "/" || $0 == "?" }) { s = String(s[..<slash]) }
        return s
    }

    /// Display/log-safe form. Secret parameter values become "••••",
    /// everything else stays. Never show/log a token feed URL unmasked.
    nonisolated static func maskedFeedURL(_ raw: String) -> String {
        guard let q = raw.firstIndex(of: "?") else { return raw }
        let base = raw[..<q]
        let masked = raw[raw.index(after: q)...].split(separator: "&").map { pair -> String in
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, PodcastFeedAddress.secretQueryParams.contains(parts[0].lowercased()) else {
                return String(pair)
            }
            return "\(parts[0])=••••"
        }
        return base + "?" + masked.joined(separator: "&")
    }

    /// A feed address as it may be shown or stored for the person to read:
    /// host, path and the names of its parameters, never a value. No list
    /// knows every name access has, so a value is hidden whatever its name,
    /// and what stands behind a `#` is left out. With access in the path
    /// (`PodcastFeedAddress.pathCarriesAccess`) or a user or password only
    /// scheme and host are shown. A shown address is shown the same again.
    nonisolated static func shownFeedAddress(_ raw: String) -> String {
        guard !PodcastFeedAddress.pathCarriesAccess(raw), !PodcastFeedAddress.carriesSignIn(raw) else {
            guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let scheme = url.scheme, let host = url.host, !host.isEmpty else { return "…" }
            return "\(scheme)://\(host)/…"
        }
        let address = raw.prefix { $0 != "#" }
        guard let mark = address.firstIndex(of: "?") else { return String(address) }
        let pairs = address[address.index(after: mark)...].split(separator: "&").map { pair -> String in
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            // A pair with nothing but `=` behind its first part may be a
            // Base64 value with the signs it ends with.
            guard parts.count == 2, isParameterName(parts[0]), parts[1].contains(where: { $0 != "=" }) else { return "…" }
            return "\(parts[0])=••••"
        }
        return address[..<mark] + (pairs.isEmpty ? "" : "?" + pairs.joined(separator: "&"))
    }

    /// Whether what stands before the `=` is surely a name and no value in
    /// its place: short, of letters and the signs that join words.
    private nonisolated static func isParameterName(_ name: Substring) -> Bool {
        (1...20).contains(name.count) && name.allSatisfy { ($0.isASCII && $0.isLetter) || "_-.".contains($0) }
    }

    /// Make feed URLs comparable (scheme/`www.`/query/trailing slash ignored) so
    /// http/https or slash variants of the same feed collapse together.
    nonisolated static func normalizeFeedURL(_ raw: String) -> String {
        var s = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        var identityQuery = ""
        if let q = s.firstIndex(of: "?") {
            // Keep identity-relevant parameters (sorted, canonical) so feeds
            // that differ only in a token/show id stay distinct subscriptions;
            // drop the rest (tracking) as before.
            let query = String(s[s.index(after: q)...])
            let kept = query.split(separator: "&")
                .filter { pair in
                    // The name is what stands before the first "="; a pair
                    // that begins with "=" has none and is dropped.
                    identityQueryParams.contains(String(pair.prefix { $0 != "=" }))
                }
                .sorted()
            if !kept.isEmpty { identityQuery = "?" + kept.joined(separator: "&") }
            s = String(s[..<q])
        }
        s = s.replacingOccurrences(of: "https://", with: "")
             .replacingOccurrences(of: "http://", with: "")
        if s.hasPrefix("www.") { s.removeFirst(4) }
        while s.hasSuffix("/") { s.removeLast() }
        return s + identityQuery
    }

    /// What the key loses of the subscriptions on this device, counted:
    /// addresses whose path or a kept query value carries capitals (the
    /// key writes them small), and keys shared by addresses that differ.
    nonisolated struct KeyCensus: Equatable, Sendable {
        var withCapitals = 0
        /// Keys shared by addresses that differ: the collisions of today.
        var collisions = 0

        /// The log line of the census: numbers only.
        func line(shows: Int) -> String {
            "SUBKEYS census shows=\(shows) withCapitals=\(withCapitals) collisions=\(collisions)"
        }
    }

    /// Counts the census over the addresses of the subscriptions. The
    /// measurement before the choice how two feeds under one key stay apart:
    /// a key that took the case of the address would change for every
    /// address counted in `withCapitals`; `collisions` are the keys shared
    /// today.
    nonisolated static func keyCensus(_ addresses: [String]) -> KeyCensus {
        var census = KeyCensus()
        var strictByKey: [String: Set<String>] = [:]
        for address in addresses {
            if carriesLostCapitals(address) { census.withCapitals += 1 }
            strictByKey[feedKey(address), default: []].insert(strictAddress(address))
        }
        census.collisions = strictByKey.values.filter { $0.count > 1 }.count
        return census
    }

    /// Whether the key writes something of this address small that is part
    /// of it: a capital in the path or in the value of a kept query name.
    /// The host has no case; a dropped query name is no part of the key.
    nonisolated private static func carriesLostCapitals(_ raw: String) -> Bool {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let fragment = text.firstIndex(of: "#") { text = String(text[..<fragment]) }
        if let scheme = text.range(of: "://") { text = String(text[scheme.upperBound...]) }
        var query = ""
        if let mark = text.firstIndex(of: "?") {
            query = String(text[text.index(after: mark)...])
            text = String(text[..<mark])
        }
        let path = text.firstIndex(of: "/").map { String(text[$0...]) } ?? ""
        if path.contains(where: \.isUppercase) { return true }
        return query.split(separator: "&").contains { pair in
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, identityQueryParams.contains(parts[0].lowercased()) else { return false }
            return parts[1].contains(where: \.isUppercase)
        }
    }

    /// Identity WITHOUT the secret VALUES. The ZEIT class rotates
    /// its `freebie` token, and since the token joined the identity params
    /// a rotated token spawned a TWIN of the same feed (the
    /// screenshot: two entries, identical masked URL). Same masked identity
    /// ⇒ same resource on one device.
    nonisolated static func collapseKey(_ feedURL: String) -> String {
        stableHash(maskedFeedURL(normalizeFeedURL(feedURL)))
    }

    /// Whether two shows behind one masked address are one show: the same
    /// title (trimmed, without case), or at least one episode in common by
    /// its original guid. Two private shows whose addresses differ only in a
    /// secret's value are two shows and stay two.
    nonisolated static func sameShow(_ a: PodcastShow, _ b: PodcastShow) -> Bool {
        func title(_ show: PodcastShow) -> String {
            show.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        if !title(a).isEmpty, title(a) == title(b) { return true }
        let guids = Set(a.episodes.map { originalGuid($0.guid) })
        return b.episodes.contains { guids.contains(originalGuid($0.guid)) }
    }

    /// Pure migration core (testable): re-key ids/guids, report every progress
    /// move via `moveProgress(old, new)`, dedupe shows of the same feed.
    /// Stage 1 on the exact identity, stage 2 on the MASKED
    /// identity so token rotations collapse too. The survivor of a stage-2
    /// collision is the entry with MORE episodes (the freshly parsed full
    /// feed carries the CURRENT token in its URL); the loser's episodes fold
    /// in re-keyed, progress rides along via `moveProgress`.
    ///
    /// `retired(loser, survivor)` names each token-rotation twin that was
    /// folded away, by feed URL, so the caller can say it to the account:
    /// otherwise the loser's statement with the OLD token keeps travelling,
    /// and a new device adopts an address that answers 403.
    nonisolated static func migrate(
        _ decoded: [PodcastShow],
        moveProgress: (String, String) -> Void,
        retired: (_ loser: String, _ survivor: String) -> Void = { _, _ in }
    ) -> (shows: [PodcastShow], changed: Bool) {
        var byKey: [String: PodcastShow] = [:]
        var order: [String] = []
        var changed = false

        for show in decoded {
            let key = feedKey(show.feedURL)
            var rebuilt = show
            rebuilt.id = "feed:\(key)"
            if rebuilt.id != show.id { changed = true }
            rebuilt.episodes = show.episodes.map { ep in
                var e = ep
                let newGuid = "rss:\(key):\(originalGuid(ep.guid))"
                if newGuid != ep.guid {
                    moveProgress(ep.guid, newGuid)
                    e.guid = newGuid
                    changed = true
                }
                return e
            }

            if let existing = byKey[key] {
                byKey[key] = merge(existing, rebuilt)
                changed = true
            } else {
                byKey[key] = rebuilt
                order.append(key)
            }
        }

        // Stage 2: collapse token-rotation twins (same MASKED id).
        var byMasked: [String: String] = [:]   // collapseKey → surviving exact key
        var removedKeys = Set<String>()
        for key in order {
            guard let show = byKey[key] else { continue }
            let masked = collapseKey(show.feedURL)
            guard let survivorKey = byMasked[masked] else {
                byMasked[masked] = key
                continue
            }
            guard var survivor = byKey[survivorKey], let loser = byKey[key] else { continue }
            // Only twins of one show collapse: two private shows behind one
            // masked address stay two (`sameShow`).
            guard sameShow(survivor, loser) else { continue }
            // The fuller entry survives (its URL carries the current token).
            if loser.episodes.count > survivor.episodes.count {
                var newSurvivor = loser
                collapseInto(&newSurvivor, from: survivor, moveProgress: moveProgress)
                byKey[key] = newSurvivor
                byKey[survivorKey] = nil
                byMasked[masked] = key
                removedKeys.insert(survivorKey)
                retired(survivor.feedURL, newSurvivor.feedURL)
            } else {
                collapseInto(&survivor, from: loser, moveProgress: moveProgress)
                byKey[survivorKey] = survivor
                byKey[key] = nil
                removedKeys.insert(key)
                retired(loser.feedURL, survivor.feedURL)
            }
            changed = true
        }
        if !removedKeys.isEmpty {
            order.removeAll { removedKeys.contains($0) }
        }

        return (order.compactMap { byKey[$0] }, changed)
    }

    /// Fold `loser` into `survivor`: episodes match by ORIGINAL guid, get
    /// re-keyed to the survivor's feed key (progress rides along), unmatched
    /// old episodes join the union. Logged loudly with MASKED urls.
    private nonisolated static func collapseInto(
        _ survivor: inout PodcastShow, from loser: PodcastShow,
        moveProgress: (String, String) -> Void
    ) {
        let survivorKey = feedKey(survivor.feedURL)
        var rekeyed = loser
        rekeyed.episodes = loser.episodes.map { ep in
            var e = ep
            let newGuid = "rss:\(survivorKey):\(originalGuid(ep.guid))"
            if newGuid != ep.guid {
                moveProgress(ep.guid, newGuid)
                e.guid = newGuid
            }
            return e
        }
        // Argument order on purpose: the SECOND side wins the feed facts,
        // and that has to be the survivor here, because its URL carries the
        // current token. The store facts survive from either side (see
        // merge), so the loser only loses its outdated address.
        survivor = merge(rekeyed, survivor)
        let loserShown = LogAddress.of(loser.feedURL)
        let survivorShown = LogAddress.of(survivor.feedURL)
        Logger.rss.notice("PREMIUM identity merge: \(loserShown, privacy: .public) folded into \(survivorShown, privacy: .public)")
    }

    /// A feed address as written, for telling two feeds apart that share
    /// a key: no scheme, no `www.`, the host in small letters, the path in
    /// its own case without a closing slash, every query parameter but the
    /// counting ones (`utm_…`, `fbclid`, `gclid`, `mc_cid`, `mc_eid`),
    /// sorted; no fragment.
    nonisolated static func strictAddress(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let fragment = text.firstIndex(of: "#") { text = String(text[..<fragment]) }
        if let scheme = text.range(of: "://") { text = String(text[scheme.upperBound...]) }
        var query = ""
        if let mark = text.firstIndex(of: "?") {
            query = String(text[text.index(after: mark)...])
            text = String(text[..<mark])
        }
        let slash = text.firstIndex(of: "/") ?? text.endIndex
        var host = text[..<slash].lowercased()
        if host.hasPrefix("www.") { host.removeFirst(4) }
        var path = String(text[slash...])
        while path.hasSuffix("/") { path.removeLast() }
        let kept = naming(query)
        return host + path + (kept.isEmpty ? "" : "?" + kept.joined(separator: "&"))
    }

    /// The parameters of a query that name what it asks for, sorted: every
    /// one but the counting ones.
    nonisolated static func naming(_ query: some StringProtocol) -> [String] {
        let counting: Set<String> = ["fbclid", "gclid", "mc_cid", "mc_eid"]
        return String(query).split(separator: "&").map(String.init).filter { pair in
            let name = (pair.split(separator: "=", maxSplits: 1).first.map(String.init) ?? "").lowercased()
            return !name.isEmpty && !name.hasPrefix("utm_") && !counting.contains(name)
        }.sorted()
    }

    /// Whether a fresh parse under a held show's key is that show.
    enum SameKey: Equatable {
        /// The same feed: the address as written agrees, or an episode of
        /// the parse is one of the show's own.
        case same
        /// Another feed: another address and no episode in common.
        case other
        /// Another address, the held show has no episodes and the parse
        /// has: it takes the parse, as the held one has nothing to lose
        /// (an expired token address that never read a feed).
        case adopted
        /// Another address, and the parse has no episodes to compare.
        case unknown
    }

    /// The feed behind a key decides by its episodes, not by the address
    /// alone: the same feed under `http`, with `www.` or a counting
    /// parameter is the same; another address whose episodes share no
    /// original guid with the held show is another feed. A held show
    /// without episodes takes a parse with episodes; a parse without
    /// episodes tells nothing.
    nonisolated static func sameKey(stored: PodcastShow, fresh: PodcastShow) -> SameKey {
        if strictAddress(stored.feedURL) == strictAddress(fresh.feedURL) { return .same }
        guard !fresh.episodes.isEmpty else { return .unknown }
        guard !stored.episodes.isEmpty else { return .adopted }
        let held = Set(stored.episodes.map { originalGuid($0.guid) })
        return fresh.episodes.contains { held.contains(originalGuid($0.guid)) } ? .same : .other
    }

    /// Extract the original guid from `rss:<hash>:<original>` (which may itself
    /// contain colons → maxSplits 2).
    nonisolated static func originalGuid(_ guid: String) -> String {
        let parts = guid.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        if parts.count == 3, parts[0] == "rss" { return String(parts[2]) }
        return guid
    }

    /// The same episode under another feed key: an id with the same
    /// original guid among the followed episodes, never the id itself.
    /// The guid is the episode's own name in its feed, so two feed keys
    /// for one show (a moved host, a premium twin) meet here. A guid that
    /// only counts (`42`, `ep-7`) names an episode within its show alone: it
    /// counts in the feeds known to be the same show (`feeds`, their keys),
    /// and the same one in a strange feed is another episode.
    nonisolated static func twinEpisodeId(for id: String, among guids: [String], ofOneShow feeds: Set<String> = []) -> String? {
        let wanted = originalGuid(id)
        guard wanted != id, !wanted.isEmpty else { return nil }
        let isUnique = namesOneEpisodeAnywhere(wanted)
        return guids.first { guid in
            guard guid != id, originalGuid(guid) == wanted else { return false }
            return isUnique || feedKey(ofEpisode: guid).map(feeds.contains) == true
        }
    }

    /// The key of the feed an episode id names (`rss:<feed key>:<guid>`).
    nonisolated static func feedKey(ofEpisode id: String) -> String? {
        let parts = id.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "rss", !parts[1].isEmpty else { return nil }
        return String(parts[1])
    }

    /// Whether a guid is made to be unique beyond its feed: an address, or
    /// as long as the ids hosts make (a UUID, a hash, a name with a long
    /// number).
    nonisolated static func namesOneEpisodeAnywhere(_ guid: String) -> Bool {
        guid.contains("://") || guid.count >= 16
    }

    /// Merge two versions of the same show: episodes as a union over `guid`,
    /// newest first. `internal` so the RSS hardening (never shrink on a thin
    /// fetch) can be driven from a unit test.
    ///
    /// **Classify fields instead of picking a side.**
    ///
    /// Picking the side with more episodes and then patching individual fields
    /// back requires someone to remember every field, every time. Two fields
    /// died that way before.
    ///
    /// The classification is objective, not a judgement call:
    ///  * **Feed facts** (title, image, description, categories, the
    ///    announced duration): a fresh parse knows them best, so the fresh
    ///    side wins.
    ///  * **Store facts** (`origin`, the measured asset length): a fresh
    ///    parse CANNOT know them at all. They survive from the stored side,
    ///    no matter which side has more episodes.
    ///
    /// The episode list stays a union over `guid`: a thin parse (valid title,
    /// few episodes) must never empty the cache. On a duplicate `guid` the
    /// classification applies at EPISODE level too, otherwise the same fact
    /// dies, only less visibly.
    ///
    /// The store facts are not taken blindly from `stored`. Whoever has them
    /// keeps them (`stored ?? fresh`). On a refresh that is the same thing,
    /// because a fresh parse never has them. But `collapseInto` uses this
    /// same merge to fold a twin entry into the survivor, and there the
    /// loser's origin must not be lost just because it is the second
    /// argument.
    nonisolated static func merge(_ stored: PodcastShow, _ fresh: PodcastShow) -> PodcastShow {
        var result = fresh
        result.origin = stored.origin ?? fresh.origin

        var storedByGuid: [String: PodcastEpisode] = [:]
        for episode in stored.episodes { storedByGuid[episode.guid] = episode }

        var seen = Set<String>()
        var episodes: [PodcastEpisode] = []
        for var episode in fresh.episodes where seen.insert(episode.guid).inserted {
            if let known = storedByGuid[episode.guid] { carryStoreFacts(from: known, into: &episode) }
            episodes.append(episode)
        }
        for episode in stored.episodes where seen.insert(episode.guid).inserted {
            episodes.append(episode)
        }
        result.episodes = episodes.sorted { $0.pubDate > $1.pubDate }
        return result
    }

    /// What only the store knows about an EPISODE. When this list grows, the
    /// shared cases in `Fixtures/Shared/abos/merge.json` (read by
    /// `PodcastMergeTests` and the Android side) have to grow with it. That
    /// is exactly what they are for.
    private nonisolated static func carryStoreFacts(from stored: PodcastEpisode,
                                                    into fresh: inout PodcastEpisode) {
        // Only when the other side carries no measurement of its own,
        // otherwise an older value would beat a newer one.
        if fresh.measuredDuration == nil, let measured = stored.measuredDuration, measured > 0 {
            fresh.measuredDuration = measured
            // Mirrored so every reader sees the best known length.
            fresh.duration = measured
        }
    }
}
