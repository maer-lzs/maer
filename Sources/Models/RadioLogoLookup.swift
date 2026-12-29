// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The radio-logo source chain. Gated RB favicon → Wikidata P154 (the best
/// logos for the most-heard stations) → apple-touch-icon of the station
/// homepage
/// (first-party) → gradient+initials placeholder. Google/DDG/Clearbit
/// deliberately NOT. Pure pieces here; the network actor throttles/caches.
nonisolated enum RadioLogoLookup {

    /// Wikidata entity search by station name (wbsearchentities).
    static func wikidataSearchURL(name: String, language: String = "de") -> URL? {
        var comps = URLComponents(string: "https://www.wikidata.org/w/api.php")
        comps?.setQuery([
            URLQueryItem(name: "action", value: "wbsearchentities"),
            URLQueryItem(name: "search", value: name),
            URLQueryItem(name: "language", value: language),
            URLQueryItem(name: "uselang", value: language),
            URLQueryItem(name: "type", value: "item"),
            URLQueryItem(name: "limit", value: "5"),
            URLQueryItem(name: "format", value: "json"),
        ])
        return comps?.url
    }

    /// Search-term variants. The full name in
    /// de missed "90s90s Dance HQ" although Q105475115 ("90s90s", WITH a
    /// P154 logo) exists. Order: full name, then the BRAND stem (first word,
    /// ≥4 chars, only for multi-word names. "Rock Antenne" keeps both words
    /// via the containment match anyway). The conservative fold-match stays
    /// the safety net against wrong logos.
    static func searchTerms(for name: String) -> [String] {
        var terms = [name]
        // Family suffix ("Sunshine Live - Techno", "Hit Radio FFH - 80er"):
        // the brand prefix before " - " is the Wikidata-findable entity.
        // Measured on the DE top 50, most gate misses are these families.
        if let dash = name.range(of: " - ") {
            let prefix = name[..<dash.lowerBound].trimmingCharacters(in: .whitespaces)
            if prefix.count >= 4, !terms.contains(prefix) { terms.append(prefix) }
        }
        let words = name.split(separator: " ")
        if words.count >= 2, words[0].count >= 4, !terms.contains(String(words[0])) {
            terms.append(String(words[0]))
        }
        return terms
    }

    private struct SearchResponse: Decodable {
        struct Hit: Decodable {
            let id: String?
            let label: String?
            let description: String?
        }
        let search: [Hit]?
    }

    /// CONSERVATIVE entity pick. A color tile beats a wrong logo (the
    /// portrait-chain principle): the first hit whose label folds to a
    /// mutual containment with the station name; nothing matching → nil.
    ///
    /// Measured on seven cases (five foreign, two legitimate look-alikes):
    /// a label that is a PROPER subset of the
    /// station name proves nothing by text alone. "Life" ⊂ "Life Radio
    /// (OÖ)" is a magazine, "Reshet" ⊂ "Reshet Aleph" a TV house, while
    /// "Polskie Radio" ⊂ "Polskie Radio Białystok" is the broadcaster and
    /// "90s90s" ⊂ "90s90s Dance HQ" the brand. The DISCRIMINATOR the data
    /// actually carries (measured against the live search API): a radio word
    /// in the label or the entity DESCRIPTION. Not "broadcast". Reshet's
    /// description says "television broadcasting"; Polskie carries its radio
    /// word in the LABEL, 90s90s in the description ("radio station").
    /// The same holds the other way: "Rock am Ring" ⊃ "Rock" is a festival,
    /// so a LONGER label needs the radio word too. A label that is only a
    /// radio word ("Radio") names no station and proves nothing.
    ///
    /// Whether the answer reads at all is asked before (`isReadable`).
    /// `excluding`: entities that turned out to be another station.
    static func matchedEntity(fromSearchData data: Data, stationName: String, excluding: Set<String> = [])
        -> (id: String, label: String)? {
        // bearable, because the chain asks `isReadable` first and books no "none" for an answer that does not read
        guard let decoded = try? JSONDecoder().decode(SearchResponse.self, from: data) else { return nil }
        let wanted = fold(stationName)
        guard !wanted.isEmpty else { return nil }
        let radioWords = ["radio", "rundfunk", "horfunk"]
        for hit in decoded.search ?? [] {
            guard let id = hit.id, !excluding.contains(id), let label = hit.label else { continue }
            let have = fold(label)
            guard !have.isEmpty else { continue }
            if have == wanted { return (id, label) }
            guard !radioWords.contains(have), wanted.contains(have) || have.contains(wanted) else { continue }
            let evidence = have + fold(hit.description ?? "")
            if radioWords.contains(where: evidence.contains) { return (id, label) }
        }
        return nil
    }

    /// Whether an entity states its countries and the station's is none of
    /// them: two countries can have a station of one name.
    /// An unknown country on either side is no answer, and the name decides.
    static func isAbroad(entityData data: Data, entity: String, countryCode: String?) -> Bool {
        let code = countryCode?.trimmingCharacters(in: .whitespaces).uppercased() ?? ""
        guard let home = WikidataCountries.entity(ofCode: code) else { return false }
        let stated = ArtistPortraitLookup.claimEntities(fromEntityData: data, entity: entity, property: "P17")
        return !stated.isEmpty && !stated.contains(home) && stated.allSatisfy(WikidataCountries.isCountry)
    }

    /// The file-level witness, on the runtime stage that PERSISTS: the P154
    /// file must carry the
    /// matched label. "Reset Media.svg" does not carry "Reshet", and a
    /// positive that never expires must not be booked on a file that answers
    /// for a different house.
    static func fileCarriesLabel(_ fileName: String, label: String) -> Bool {
        let foldedLabel = fold(label)
        return foldedLabel.count >= 4 && fold(fileName).contains(foldedLabel)
    }

    /// The words a logo file name may carry besides the station name: what
    /// names the file as a logo, its format, a size. The same set as
    /// `GENERIC_EXTRA` in tools/radio-logo-data/generate.py; a fence holds
    /// the two equal.
    static let genericFileWords: Set<String> = [
        "logo", "logos", "klein", "gross", "big", "small", "neu", "new",
        "radio", "svg", "png", "jpg", "jpeg", "gif", "de", "the", "of",
        "final", "rgb", "official", "icon", "wortmarke", "bildmarke",
    ]

    /// The probe of the generated table, stricter than the runtime's: the
    /// file name carries the station name AND names nothing else, only
    /// generic words and digits around it. Measured: each of these carried
    /// the name and showed something else: "WFUV" a stadium photo
    /// ("WakeForest-GrovesStadium-WFUvsVT"), "Radio 1" the BBC logo,
    /// "All India Radio, Kolkata" an interview photo, "Antenne Tirol" a
    /// T-shirt.
    static func fileNamesOnlyTheLabel(_ fileName: String, label: String) -> Bool {
        let wanted = fold(label)
        guard wanted.count >= 4 else { return false }
        var stem = Substring(fileName)
        if let dot = stem.lastIndex(of: "."), stem.index(after: dot) < stem.endIndex,
           stem[stem.index(after: dot)...].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) {
            stem = stem[..<dot]
        }
        let name = fold(String(stem))
        var search = name.startIndex..<name.endIndex
        while let hit = name.range(of: wanted, range: search) {
            if onlyGenericWords(name[..<hit.lowerBound]), onlyGenericWords(name[hit.upperBound...]) { return true }
            search = name.index(after: hit.lowerBound)..<name.endIndex
        }
        return false
    }

    /// Whether a folded rest splits entirely into generic words and digits.
    private static func onlyGenericWords(_ rest: Substring) -> Bool {
        let characters = Array(rest)
        guard !characters.isEmpty else { return true }
        var reachable = [Bool](repeating: false, count: characters.count + 1)
        reachable[0] = true
        for end in 1...characters.count {
            if characters[end - 1].isNumber, reachable[end - 1] {
                reachable[end] = true
                continue
            }
            for word in genericFileWords where word.count <= end && reachable[end - word.count]
                && String(characters[(end - word.count)..<end]) == word {
                reachable[end] = true
                break
            }
        }
        return reachable[characters.count]
    }

    private static func fold(_ raw: String) -> String {
        raw.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }
    }

    /// Whether an answer of Wikidata is JSON at all. A search without a hit
    /// and an entity without the claim answer nil like a page of another
    /// kind, and only the first two say something about the station.
    static func isReadable(_ data: Data) -> Bool {
        // bearable, because a failed parse is the answer asked for here
        (try? JSONSerialization.jsonObject(with: data)) != nil
    }

    /// P154 (logo image) via the SHARED claim parser of the portrait chain.
    static func p154FileName(fromEntityData data: Data, entity: String) -> String? {
        ArtistPortraitLookup.claimFileName(fromEntityData: data, entity: entity, property: "P154")
    }

    /// The text of a fetched page, for the search of its icon: UTF-8, and a
    /// page that is no UTF-8 as Latin-1, the older web's default. A home
    /// page in Latin-1 with an umlaut read as nil before, and the touch
    /// icon stage fell out for it.
    static func pageText(_ data: Data) -> String? {
        String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    /// apple-touch-icon extraction. One light tag scan (the itunes:image
    /// pattern), href resolved against the page URL; nil when absent. The
    /// page's text comes from `pageText`.
    /// Houses declare MANY sizes, and by convention the FIRST tag
    /// is often the smallest. Sportschau lists 57 first and 152 later, and
    /// taking the first put a mushy 57-px icon on every Bundesliga tile.
    /// The pick is the LARGEST declared variant; tags without a `sizes`
    /// attribute stay usable as the fallback.
    static func extractTouchIcon(html: String, baseURL: URL) -> URL? {
        var best: (url: URL, size: Int)?
        var searchStart = html.startIndex
        while let linkRange = html.range(of: "<link", range: searchStart..<html.endIndex) {
            guard let tagEnd = html.range(of: ">", range: linkRange.upperBound..<html.endIndex) else { break }
            let tag = html[linkRange.lowerBound..<tagEnd.upperBound]
            searchStart = tagEnd.upperBound
            guard tag.range(of: "apple-touch-icon", options: .caseInsensitive) != nil,
                  let hrefRange = tag.range(of: "href=\"", options: .caseInsensitive) else { continue }
            let after = tag[hrefRange.upperBound...]
            guard let end = after.firstIndex(of: "\"") else { continue }
            let href = String(after[..<end])
            guard let url = URL(string: href, relativeTo: baseURL)?.absoluteURL,
                  url.scheme?.hasPrefix("http") == true else { continue }
            // A tag WITHOUT a sizes attribute is Apple's modern default and
            // by convention large (180). Scoring it 0 would let a legacy
            // sizes="57x57" beat it, the very class this fix kills.
            var declared = 180
            if let sizesRange = tag.range(of: "sizes=\"", options: .caseInsensitive) {
                let tail = tag[sizesRange.upperBound...]
                declared = Int(tail.prefix(while: \.isNumber)) ?? 0
            }
            if best == nil || declared > best!.size { best = (url, declared) }
        }
        return best?.url
    }

    // MARK: - The sibling entries of the SAME station

    /// The catalog carries the same station several times, and the entry with
    /// the most votes is not always the one with a picture: bigFM Deutschland
    /// has 497 votes and an EMPTY favicon, while its 88-vote sibling carries a
    /// 600×600 image. Our pick takes the strongest and inherits its gap.
    ///
    /// Measured before building (top 200 of DE/CH/AT, 281 stations without a
    /// favicon):
    ///
    /// | rule | hits |
    /// |---|---|
    /// | same homepage DOMAIN only | 74 %. But wrong: `laut.fm` is a platform, not a station |
    /// | domain + NAME KINSHIP | **24 %, no wrong hit in 281 cases** |
    /// | identical homepage URL + name kinship | 13 % |
    ///
    /// The middle rule is the one built. Its extra hits over the strict one
    /// are station FAMILIES (Sunshine Live's sub-channels, Radio Swiss Classic's
    /// language variants). Exactly the case this is for. The name kinship is
    /// what keeps a hosting platform's unrelated stations out, and a wrong logo
    /// is worse than a colour tile.
    static func siblingSearchURL(name: String, mirror: String) -> URL? {
        var comps = URLComponents(string: mirror + "/json/stations/search")
        comps?.setQuery([
            URLQueryItem(name: "name", value: brandStem(of: name)),
            URLQueryItem(name: "limit", value: "40"),
            URLQueryItem(name: "hidebroken", value: "true"),
            URLQueryItem(name: "order", value: "votes"),
            URLQueryItem(name: "reverse", value: "true"),
        ])
        return comps?.url
    }

    /// The searchable stem: the part before a family suffix, so
    /// "Sunshine Live - Techno" finds the siblings of "Sunshine Live".
    static func brandStem(of name: String) -> String {
        let head = name.components(separatedBy: " - ").first ?? name
        let trimmed = head.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count >= 3 ? trimmed : name
    }

    /// Family members without a declared separator ("bigFM
    /// Deutsch Rap") can never find their head through `brandStem`. The
    /// full-name search only returns same-name duplicates, and the curated
    /// table used to hide exactly this gap. The brand-like FIRST token widens
    /// the search; acceptance stays fully guarded (same homepage domain +
    /// name kinship), so a broad search cannot add a wrong logo. Generic
    /// first words never widen ("Radio X" would search half the catalog).
    static func familyStem(of name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.split(separator: " ").first.map(String.init),
              first.count >= 4,
              first.lowercased() != trimmed.lowercased() else { return nil }
        let generic: Set<String> = ["radio", "the", "das", "der", "die", "eine"]
        guard !generic.contains(first.lowercased()) else { return nil }
        return first
    }

    /// Two catalog entries mean the same station when one name is the HEAD of
    /// the other (folded, ≥3 characters). Deliberately not a similarity score:
    /// a threshold nobody can name is how a wrong logo gets in.
    static func namesAreKin(_ a: String, _ b: String) -> Bool {
        let x = RadioBrowseCuration.mergeKey(a), y = RadioBrowseCuration.mergeKey(b)
        guard x.count >= 3, y.count >= 3 else { return false }
        return x.hasPrefix(y) || y.hasPrefix(x)
    }

    /// The best sibling favicon from a Radio Browser search answer: same
    /// homepage host, kin name, most votes first. Nil when nothing qualifies;
    /// an answer that cannot be read throws, it says nothing about the station.
    static func siblingFaviconURL(fromSearchData data: Data, stationName: String,
                                  homepage: String?) throws -> URL? {
        let host = PodcastIdentity.feedHost(homepage ?? "")
        guard !host.isEmpty else { return nil }
        let raw = try JSONDecoder().decode([RadioBrowserStation].self, from: data)
        return raw
            .filter { entry in
                guard let favicon = entry.favicon?.trimmingCharacters(in: .whitespaces),
                      !favicon.isEmpty else { return false }
                guard PodcastIdentity.feedHost(entry.homepage ?? "") == host else { return false }
                return namesAreKin(stationName, entry.name)
            }
            .sorted { ($0.votes ?? 0) > ($1.votes ?? 0) }
            .lazy
            .compactMap { URL(string: $0.favicon ?? "") }
            .first { $0.scheme?.hasPrefix("http") == true }
    }

    /// The homepage a station without one borrows from the search answer: a
    /// kin entry whose site host carries the station's stream, the host
    /// itself or a parent of it at a label boundary ("stream.bigfm.de" under
    /// "bigfm.de"), most votes first. The stream is the witness the name
    /// alone is not: a house of the same name elsewhere streams from its
    /// own host. Nil when nothing qualifies; an answer that cannot be read
    /// throws.
    static func siblingHomepage(fromSearchData data: Data, stationName: String,
                                stream: String?) throws -> String? {
        guard let streamHost = siteHost(stream) else { return nil }
        let raw = try JSONDecoder().decode([RadioBrowserStation].self, from: data)
        return raw
            .filter { entry in
                guard let host = siteHost(entry.homepage),
                      streamHost == host || streamHost.hasSuffix("." + host) else { return false }
                return namesAreKin(stationName, entry.name)
            }
            .sorted { ($0.votes ?? 0) > ($1.votes ?? 0) }
            .lazy
            .compactMap { $0.homepage?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }

    /// The host of an address without port and without "www.", lower case;
    /// nil for an empty or unreadable address. A stream often names a port,
    /// a homepage rarely, and both must compare as the same site.
    private static func siteHost(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty,
              let host = URLComponents(string: trimmed.contains("://") ? trimmed : "https://" + trimmed)?
                .host?.lowercased(),
              !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// The catalog's homepage often carries `http://` (measured: 101 of the
    /// 200 most-voted German stations). Same cure as the podcast feeds
    /// (`PodcastFeedAddress`): raise to https in the funnel, and NO fallback
    /// to http, which would trade a clear failure for a confusing one.
    ///
    /// Only the scheme changes; host and path stay untouched, so a station
    /// whose site truly only serves http fails visibly (empty/failed) instead
    /// of silently.
    static func httpsPageURL(_ homepage: String?) -> URL? {
        guard let raw = homepage?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        let withScheme = raw.contains("://") ? raw : "https://" + raw
        guard var comps = URLComponents(string: withScheme),
              let scheme = comps.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              comps.host?.isEmpty == false else { return nil }
        comps.scheme = "https"
        return comps.url
    }

    /// The convention fallback when the page names no icon tag.
    static func conventionTouchIconURL(homepage: URL) -> URL? {
        guard var comps = URLComponents(url: homepage, resolvingAgainstBaseURL: false) else { return nil }
        comps.path = "/apple-touch-icon.png"
        comps.query = nil
        comps.fragment = nil
        return comps.url
    }

    /// Whether the root of the host is asked after the station's page
    /// answered with this status: a refusal (401, 403) or a page that names
    /// nothing (404, 410). A host that asked for a pause (429), a failing
    /// host and no answer at all (nil) are not asked once more.
    static func asksRoot(afterPageStatus status: Int?) -> Bool {
        guard let status else { return false }
        switch StatusMeaning.from(status: status) {
        case .signIn, .notFound: return true
        case .throttled, .server: return false
        }
    }

    /// The root page of the homepage's host, asked when the page itself
    /// refuses or names nothing (`asksRoot`); nil when the homepage already
    /// is the root, so the same address is never asked twice.
    static func rootPageURL(of homepage: URL) -> URL? {
        guard var comps = URLComponents(url: homepage, resolvingAgainstBaseURL: false) else { return nil }
        if (comps.path.isEmpty || comps.path == "/") && comps.query == nil { return nil }
        comps.path = "/"
        comps.query = nil
        comps.fragment = nil
        return comps.url
    }

    // The booking probe `usableLogo` lives in `ImageProbe.swift` beside
    // the image chain: it needs ImageIO, and this core file stays
    // Foundation-only so it builds on a plain Linux toolchain.
}
