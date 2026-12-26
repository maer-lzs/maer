// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// Resolves the first-hand core-list NAMES (RadioListenerCores)
/// against the live Radio-Browser catalog. Pure and fixture-tested. The
/// ladder below was developed against the real DE/AT/CH catalogs (reference
/// run in the delivery report); every rule exists because a real station
/// needed it. What doesn't resolve is RETURNED as a miss, never silently
/// skipped. The caller logs it and the quote goes into the report.
nonisolated enum RadioCoreResolve {

    /// A resolved core: stations in CORE (published-rank) order, plus the
    /// honest remainder.
    struct Resolution {
        let stations: [RadioStation]
        let misses: [String]
        /// core name → catalog name, for the log (renames are visible).
        let mapping: [(core: String, matched: String)]
    }

    // MARK: - Folding

    /// Diacritic-folded, lowercased, alphanumerics only ("Ö 3" → "o3").
    static func foldKey(_ s: String) -> String {
        tokens(s).joined()
    }

    /// Folded word tokens ("R.SH Radio" → ["r","sh","radio"]).
    static func tokens(_ s: String) -> [String] {
        let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive],
                               locale: Locale(identifier: "en_US_POSIX"))
        return folded.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
    }

    /// All CONTIGUOUS token concatenations ("orf hitradio ö3" →
    /// orf, hitradio, o3, orfhitradio, hitradioo3, orfhitradioo3). The
    /// n-gram joins are what bridge broadcaster prefixes ("ORF Radio Wien"),
    /// "Radio X" catalog names ("Radio Pilatus" for "Pilatus") and glued
    /// spellings ("Radio24") without one special case per pattern.
    static func joins(_ tokens: [String]) -> Set<String> {
        var out = Set<String>()
        for i in tokens.indices {
            var acc = ""
            for j in i..<tokens.count {
                acc += tokens[j]
                out.insert(acc)
            }
        }
        return out
    }

    // MARK: - Core name forms

    /// The alternative FORMS a published core name may take in the catalog.
    /// Region knowledge comes from the canon tables (abbreviation → full
    /// name, and region-word stripping for names like "R.SH Radio
    /// Schleswig-Holstein" → "R.SH"); the tiny alias table in
    /// RadioListenerCores covers official double names (Ö 3 / Hitradio Ö3).
    /// The last form may be a mere brand (`brandForm`), which `resolve`
    /// takes only for a catalog name that says nothing else.
    static func coreForms(_ name: String, countryCode: String?) -> [String] {
        fullForms(name, countryCode: countryCode)
            + [brandForm(name, countryCode: countryCode)].compactMap { $0 }
    }

    /// The forms that each name the whole station.
    private static func fullForms(_ name: String, countryCode: String?) -> [String] {
        // "Life Radio (Tirol)": the parentheses tell it from its sister, so
        // without them it is only the brand both share.
        let bare = strippingParens(name)
        let paren = !regions(in: name, countryCode: countryCode).isEmpty
            && regions(in: bare, countryCode: countryCode).isEmpty
            && sharesBrand(foldKey(bare), of: name, countryCode: countryCode) ? name : bare
        var forms = [name, RadioMapping.displayName(name), paren]
        // Survey names use a plain ASCII " - " claim separator
        // ("88.6 - so rockt das Leben") that displayName deliberately does
        // not cut.
        // Catalog names carry the head ("radio 88.6").
        if let range = name.range(of: " - "), name.distance(from: name.startIndex, to: range.lowerBound) >= 2 {
            forms.append(String(name[..<range.lowerBound]))
        }
        forms += RadioListenerCores.resolutionAliases(countryCode: countryCode)[name] ?? []
        let canon = RadioRegionCanon.tables[countryCode?.uppercased() ?? ""] ?? []
        // Trailing region abbreviation → the full display name (SWR1 RP →
        // SWR1 Rheinland-Pfalz).
        for entry in canon {
            for alias in entry.aliases where name.hasSuffix(" " + alias) {
                forms.append(String(name.dropLast(alias.count)) + entry.display)
            }
        }
        return forms.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// The name without its TRAILING region words (display + aliases) and
    /// the filler "radio": "Donau 3 FM Baden-Württemberg" → "Donau 3
    /// FM", "R.SH Radio Schleswig-Holstein" → "R.SH". Trailing only: a
    /// region word inside a brand ("Radio Wien" itself) must survive, so
    /// the strip stops before it would leave less than two tokens (one
    /// suffices when it still carries three characters).
    ///
    /// Nil when nothing was stripped, and when another listed station of the
    /// country carries the same brand: "Antenne", "Energy", "MDR" and "SWR4"
    /// name a family, and only the region tells which of them is meant.
    static func brandForm(_ name: String, countryCode: String?) -> String? {
        let canon = RadioRegionCanon.tables[countryCode?.uppercased() ?? ""] ?? []
        var regionWords = Set<String>()
        for entry in canon {
            regionWords.formUnion(tokens(entry.display))
            for alias in entry.aliases { regionWords.formUnion(tokens(alias)) }
        }
        var kept = tokens(name)
        while let last = kept.last, regionWords.contains(last) || last == "radio" {
            let remaining = kept.count - 1
            guard remaining >= 2 || (remaining == 1 && kept[0].count >= 3) else { break }
            kept.removeLast()
        }
        // Never emit filler-only ("Radio Wien" must not become "radio".
        // That form matched Radio Pilatus by votes in the fixture run).
        guard kept.count < tokens(name).count, kept != ["radio"],
              !sharesBrand(kept.joined(), of: name, countryCode: countryCode) else { return nil }
        return kept.joined(separator: " ")
    }

    // MARK: - Brand and region

    private struct ListedName {
        let key: String
        let joins: Set<String>
    }

    /// The listed names per country, folded once. What stands in
    /// parentheses explains a name and is no part of its brand.
    private static let listedNames: [String: [ListedName]] = {
        var out: [String: [ListedName]] = [:]
        for code in ["DE", "AT", "CH"] {
            out[code] = RadioListenerCores.everyName(countryCode: code)
                .map { ListedName(key: foldKey($0), joins: joins(tokens(strippingParens($0)))) }
        }
        return out
    }()

    /// Whether another listed station of the country carries `brand` too.
    private static func sharesBrand(_ brand: String, of name: String, countryCode: String?) -> Bool {
        let own = foldKey(name)
        return (listedNames[countryCode?.uppercased() ?? ""] ?? [])
            .contains { $0.key != own && $0.joins.contains(brand) }
    }

    /// The regions a name speaks of, by their display names. The longest
    /// spelling wins, so "Sachsen-Anhalt" does not also name "Sachsen".
    /// Codec words go first: "HE-AAC" is not Hessen.
    static func regions(in name: String, countryCode: String?) -> Set<String> {
        let canon = RadioRegionCanon.tables[countryCode?.uppercased() ?? ""] ?? []
        let spellings = canon.flatMap { entry in
            ([entry.display] + entry.aliases).map {
                (words: tokens(RadioRegionCanon.spellingOutSaint($0)), region: entry.display)
            }
        }
        let words = tokens(RadioMapping.normalizedStationName(RadioRegionCanon.spellingOutSaint(name)))
        var found = Set<String>()
        var index = 0
        while index < words.count {
            let hit = spellings
                .filter { !$0.words.isEmpty && words[index...].starts(with: $0.words) }
                .max { $0.words.count < $1.words.count }
            if let hit { found.insert(hit.region) }
            index += hit?.words.count ?? 1
        }
        return found
    }

    /// Words beside a brand that name no other station.
    private static let plainWords: Set<String> = ["radio", "live", "fm", "webradio", "online", "hq"]

    /// Whether a catalog name is the brand and nothing else that could name
    /// a sister station: "R.SH Live" is R.SH, "Energy Nrj XMAS" is not
    /// Energy. The words of the listed name itself (its region) may stand there.
    private static func saysOnlyTheBrand(_ brand: String, _ catalogName: String, coreName: String) -> Bool {
        let words = tokens(RadioMapping.normalizedStationName(catalogName))
        let allowed = plainWords.union(tokens(coreName))
        for start in words.indices {
            var acc = ""
            for end in start..<words.count {
                acc += words[end]
                if acc == brand {
                    return (words[..<start] + words[(end + 1)...]).allSatisfy(allowed.contains)
                }
                if acc.count >= brand.count { break }
            }
        }
        return false
    }

    /// Lookup queries for a core name the pool did not carry. Ordered, the
    /// caller searches them until one resolves: exact base name first, then
    /// the region-stripped form, the prefix before a "Radio …" tail ("R.SH"
    /// from "R.SH Radio Schleswig-Holstein"), and the name minus leading
    /// number tokens ("DAS HITRADIO" from "100,5 DAS HITRADIO.").
    static func lookupQueries(_ name: String, countryCode: String?) -> [String] {
        var queries = [strippingParens(name)]
        // The prefix before a "Radio …" tail comes BEFORE the folded forms.
        // It keeps the original spelling ("R.SH"), which the catalog's
        // substring search needs; the folded twin would dedupe it away.
        if let range = name.range(of: "Radio"), range.lowerBound != name.startIndex {
            queries.append(String(name[..<range.lowerBound])
                .trimmingCharacters(in: CharacterSet(charactersIn: " .-")))
        }
        let forms = coreForms(name, countryCode: countryCode)
        if forms.count > 3 { queries += forms[3...] }
        let words = name.split(separator: " ")
        if let first = words.first, words.count > 1,
           String(first).rangeOfCharacter(from: .letters) == nil {
            queries.append(words.dropFirst().joined(separator: " ")
                .trimmingCharacters(in: CharacterSet(charactersIn: " .,")))
        }
        var seen = Set<String>()
        return queries.filter { $0.count >= 3 && seen.insert(foldKey($0)).inserted }
    }

    private static func strippingParens(_ s: String) -> String {
        s.replacingOccurrences(of: "\\([^)]*\\)", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Resolution

    /// Resolve core names against a catalog pool, preserving CORE order.
    /// Rule ladder per name (first rule with candidates wins, best votes
    /// within a rule): 1 raw-key equality · 2 display-cut equality ·
    /// 3 core key appears as a contiguous join of the catalog name
    /// ("Bayern 1" in "Bayern 1 Oberbayern") · 4 catalog key appears as a
    /// contiguous join of the core name ("antenne 1" in "Hitradio
    /// antenne 1"). Every full key is a COMPLETE form ("Ö1"), so even the
    /// two-character keys may join. The brand alone is a partial key: it
    /// joins only a name that says nothing else (`saysOnlyTheBrand`).
    ///
    /// A listed station is never replaced by a foreign one: a catalog name
    /// that speaks of another region is out in every rule, and one that
    /// lacks the region of a shared brand is out in rule 4. Such a name is
    /// a miss, and a miss is looked up.
    static func resolve(core: [String], pool: [RadioStation],
                        countryCode: String?) -> Resolution {
        struct PoolEntry {
            let station: RadioStation
            let rawKey: String
            let cutKey: String
            let poolTokens: [String]
            let poolJoins: Set<String>
            let regions: Set<String>
            let votes: Int
        }
        var entries: [PoolEntry] = []
        var seenIDs = Set<String>()
        for station in pool where seenIDs.insert(station.id).inserted {
            let raw = foldKey(station.name)
            let toks = tokens(station.name)
            entries.append(PoolEntry(
                station: station,
                rawKey: raw,
                cutKey: foldKey(RadioMapping.displayName(station.name)),
                poolTokens: toks,
                poolJoins: joins(toks),
                regions: regions(in: station.name, countryCode: countryCode),
                votes: station.votes ?? 0))
        }
        // Rule-3 proximity: how many catalog tokens the matched join does
        // NOT cover. "radio 88.6" (1 leftover) must beat the sub-brand
        // "88.6 Hard Rock" (2 leftovers) even though the sub-brand out-votes
        // it. Closeness first, votes only within equal closeness.
        func leftover(_ entry: PoolEntry, matching keys: [String]) -> Int {
            var best = entry.poolTokens.count
            for key in keys where entry.poolJoins.contains(key) {
                for start in entry.poolTokens.indices {
                    var acc = ""
                    for end in start..<entry.poolTokens.count {
                        acc += entry.poolTokens[end]
                        if acc == key {
                            best = min(best, entry.poolTokens.count - (end - start + 1))
                        }
                        if acc.count >= key.count { break }
                    }
                }
            }
            return best
        }
        var stations: [RadioStation] = []
        var misses: [String] = []
        var mapping: [(String, String)] = []
        var taken = Set<String>()
        for coreName in core {
            let forms = coreForms(coreName, countryCode: countryCode)
            let coreKeys = forms.map(foldKey).filter { !$0.isEmpty }
            var coreJoins = Set<String>()
            for form in forms { coreJoins.formUnion(joins(tokens(form))) }
            let fullKeys = fullForms(coreName, countryCode: countryCode).map(foldKey).filter { !$0.isEmpty }
            let brand = brandForm(coreName, countryCode: countryCode).map(foldKey)
            let coreRegions = regions(in: coreName, countryCode: countryCode)
            var best: PoolEntry?
            for rule in 1...4 {
                let candidates = entries.filter { entry in
                    guard !taken.contains(entry.station.id) else { return false }
                    if !coreRegions.isEmpty, !entry.regions.isEmpty,
                       coreRegions.isDisjoint(with: entry.regions) { return false }
                    switch rule {
                    case 1: return coreKeys.contains(entry.rawKey)
                    case 2: return coreKeys.contains(entry.cutKey)
                    case 3:
                        if fullKeys.contains(where: { $0.count >= 2 && entry.poolJoins.contains($0) }) { return true }
                        guard let brand, brand.count >= 2, entry.poolJoins.contains(brand) else { return false }
                        return saysOnlyTheBrand(brand, entry.station.name, coreName: coreName)
                    default:
                        guard entry.rawKey.count >= 4, coreJoins.contains(entry.rawKey) else { return false }
                        return coreRegions.isEmpty || !entry.regions.isEmpty
                            || !sharesBrand(entry.rawKey, of: coreName, countryCode: countryCode)
                    }
                }
                let winner = rule == 3
                    ? candidates.min { a, b in
                        let la = leftover(a, matching: coreKeys)
                        let lb = leftover(b, matching: coreKeys)
                        return la == lb ? a.votes > b.votes : la < lb
                    }
                    : candidates.max { $0.votes < $1.votes }
                if let winner {
                    best = winner
                    break
                }
            }
            if let best {
                taken.insert(best.station.id)
                stations.append(best.station)
                if foldKey(coreName) != best.rawKey {
                    mapping.append((coreName, best.station.name))
                }
            } else {
                misses.append(coreName)
            }
        }
        return Resolution(stations: stations, misses: misses, mapping: mapping)
    }
}

nonisolated extension RadioCoreResolve {
    /// A core resolved against its pool, with bounded lookups for the
    /// misses at its head: at most six misses among the first twenty names,
    /// at most three query forms each, the first form that finds the name
    /// wins. `search` asks the catalog; a failed search is said and skipped,
    /// a cancelled one ends the lookups: nobody waits for the rest.
    static func resolveWithLookups(core: [String], pool: [RadioStation], countryCode: String?,
                                   search: (String) async throws -> [RadioStation]) async -> Resolution {
        var resolution = resolve(core: core, pool: pool, countryCode: countryCode)
        // A rank-90 miss changes nothing visible and costs a request.
        let relevant = resolution.misses.filter { core.firstIndex(of: $0).map { $0 < 20 } ?? false }
        var lookedUp: [RadioStation] = []
        misses: for missName in relevant.prefix(6) {
            for query in lookupQueries(missName, countryCode: countryCode).prefix(3) {
                let found: [RadioStation]
                do {
                    found = try await search(query)
                } catch {
                    if error.isCancellation { break misses }
                    Logger.library.notice("RADIO lookup of a missing station failed: \(FailureReason.of(error), privacy: .public)")
                    continue
                }
                let candidates = countryCode.map { RadioMapping.keepingCountry($0, in: found) } ?? found
                if !resolve(core: [missName], pool: candidates, countryCode: countryCode).stations.isEmpty {
                    lookedUp += candidates
                    break
                }
            }
        }
        if !lookedUp.isEmpty {
            resolution = resolve(core: core, pool: pool + lookedUp, countryCode: countryCode)
        }
        return resolution
    }
}
