// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The public-broadcast RULE curation. A POSITIVE list of
/// broadcasters as data (the only list form; the criterion is neutral:
/// editorially independent public-service broadcasters with open full feeds;
/// curated list). Applied LIVE to the Apple directory (search + charts via
/// the existing clients); the hand-curated entries in `HoerspielCuration`
/// stay as seed/offline fallback. Visibility is language-driven: only the
/// active suggestion languages load their broadcasters.
nonisolated enum OERRCuration {
    /// The country axis of the sub-page (one tile row per country; empty
    /// countries do not appear).
    enum Country: String, CaseIterable {
        case germany, austria, switzerland, uk, australia, canada, newZealand,
             france, belgium, italy, spain, netherlands, sweden, norway,
             denmark, finland, portugal, japan, korea

        /// The country's ISO 3166 code.
        var code: String {
            switch self {
            case .germany: "DE"
            case .austria: "AT"
            case .switzerland: "CH"
            case .uk: "GB"
            case .australia: "AU"
            case .canada: "CA"
            case .newZealand: "NZ"
            case .france: "FR"
            case .belgium: "BE"
            case .italy: "IT"
            case .spain: "ES"
            case .netherlands: "NL"
            case .sweden: "SE"
            case .norway: "NO"
            case .denmark: "DK"
            case .finland: "FI"
            case .portugal: "PT"
            case .japan: "JP"
            case .korea: "KR"
            }
        }

        /// The country's name in `locale`, as the system names it: no
        /// language translates the countries a second time.
        func title(in locale: Locale) -> String {
            locale.localizedString(forRegionCode: code) ?? code
        }
    }

    struct Broadcaster {
        /// EXACT artist-name tokens (lowercased). Precision beats breadth
        /// (a substring "hr" would match "Uhr"; tokens don't).
        let tokens: [String]
        let country: Country
        let language: String
        /// The iTunes storefront the live search runs in.
        let storefront: String
        /// A short name that counts only as the broadcaster writes it, in
        /// capitals: in small letters it is another word ("Dr").
        var capitals: String?
        /// Terms that find THIS broadcaster. Empty ⇒ the language term
        /// (`searchTerms[language]`) carries it, as before.
        var searchTerms: [String] = []
    }

    /// The positive list. Who is missing is missing
    /// without remark. The criterion above is the whole rule.
    static let broadcasters: [Broadcaster] = [
        // German-language
        Broadcaster(tokens: ["ard", "wdr", "br", "hr", "hr2", "ndr", "swr", "mdr",
                             "rbb", "rundfunk berlin-brandenburg", "sr", "radio bremen"],
                    country: .germany, language: "de", storefront: "de"),
        Broadcaster(tokens: ["deutschlandfunk", "deutschlandfunk kultur", "deutschlandradio", "dlf"],
                    country: .germany, language: "de", storefront: "de"),
        Broadcaster(tokens: ["orf", "ö1"], country: .austria, language: "de", storefront: "de"),
        Broadcaster(tokens: ["srf", "schweizer radio und fernsehen"],
                    country: .switzerland, language: "de", storefront: "de"),
        // English-language
        Broadcaster(tokens: ["bbc", "bbc radio 4", "bbc sounds"],
                    country: .uk, language: "en", storefront: "gb"),
        // Measured: the plain language term finds only the one large
        // broadcaster in au/ca/nz (7 of 7, 2 of 2, 4 of 4, not a single hit
        // from the local one). These broadcasters therefore carry terms of
        // their OWN, which yields 19 of 25, 9 of 10 and 15 of 25 local
        // senders.
        Broadcaster(tokens: ["abc", "abc listen", "australian broadcasting corporation"],
                    country: .australia, language: "en", storefront: "au",
                    searchTerms: ["ABC listen drama"]),
        Broadcaster(tokens: ["cbc", "cbc radio"], country: .canada, language: "en", storefront: "ca",
                    searchTerms: ["CBC podcast drama"]),
        Broadcaster(tokens: ["rnz", "radio new zealand"], country: .newZealand, language: "en", storefront: "nz",
                    searchTerms: ["RNZ drama", "RNZ storytime"]),
        // French-language
        Broadcaster(tokens: ["radio france", "france culture", "france inter"],
                    country: .france, language: "fr", storefront: "fr"),
        Broadcaster(tokens: ["rtbf"], country: .belgium, language: "fr", storefront: "be"),
        Broadcaster(tokens: ["rts"], country: .switzerland, language: "fr", storefront: "ch"),
        Broadcaster(tokens: ["radio-canada", "ici première"], country: .canada, language: "fr", storefront: "ca"),
        // Others
        Broadcaster(tokens: ["rsi"], country: .switzerland, language: "it", storefront: "ch"),
        Broadcaster(tokens: ["rtve", "radio nacional", "rne"], country: .spain, language: "es", storefront: "es"),
        Broadcaster(tokens: ["npo"], country: .netherlands, language: "nl", storefront: "nl"),
        Broadcaster(tokens: ["vrt"], country: .belgium, language: "nl", storefront: "be"),
        Broadcaster(tokens: ["sveriges radio", "sr drama"], country: .sweden, language: "sv", storefront: "se"),
        Broadcaster(tokens: ["nrk"], country: .norway, language: "no", storefront: "no"),
        Broadcaster(tokens: ["danmarks radio"], country: .denmark, language: "da", storefront: "dk", capitals: "DR"),
        Broadcaster(tokens: ["yle"], country: .finland, language: "fi", storefront: "fi"),
        Broadcaster(tokens: ["rtp"], country: .portugal, language: "pt", storefront: "pt"),
        Broadcaster(tokens: ["nhk"], country: .japan, language: "ja", storefront: "jp"),
        Broadcaster(tokens: ["kbs"], country: .korea, language: "ko", storefront: "kr"),
    ]

    /// The terms of one storefront: the term of every active language it
    /// serves, then the terms of its broadcasters, each once.
    static func terms(for storefront: String, among active: [Broadcaster]) -> [String] {
        let here = active.filter { $0.storefront == storefront }
        var seen = Set<String>()
        return (here.compactMap { searchTerms[$0.language] } + here.flatMap(\.searchTerms)).filter { seen.insert($0).inserted }
    }

    /// The live-search term per language (what the genre is CALLED there).
    static let searchTerms: [String: String] = [
        "de": "Hörspiel", "en": "drama", "fr": "fiction radiophonique",
        "it": "radiodramma", "es": "ficción sonora", "nl": "hoorspel",
        "sv": "radioteater", "no": "radioteater", "da": "radiodrama",
        "fi": "kuunnelma", "pt": "radionovela", "ja": "ラジオドラマ", "ko": "라디오 드라마",
    ]

    /// Pure rule: does this artist name belong to a listed broadcaster?
    /// Token-exact over the name's words plus full-name containment for
    /// multi-word tokens. Precision before breadth: a name that only
    /// resembles a broadcaster's stays out. The longest token found decides:
    /// "SR Drama" is the Swedish broadcaster, "SR" alone the German one.
    static func matches(artistName: String?) -> Broadcaster? {
        guard let artistName, !artistName.isEmpty else { return nil }
        func words(_ text: String) -> Set<String> {
            Set(text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
        }
        let raw = artistName.lowercased()
        let small = words(raw), written = words(artistName)
        var best: (length: Int, broadcaster: Broadcaster)?
        for broadcaster in broadcasters {
            var found = broadcaster.tokens.filter { token in
                token.contains(" ") || token.contains("-") ? raw.contains(token) : small.contains(token)
            }
            if let capitals = broadcaster.capitals, written.contains(capitals) { found.append(capitals) }
            if let length = found.map(\.count).max(), length > best?.length ?? 0 { best = (length, broadcaster) }
        }
        return best?.broadcaster
    }

    /// A sender rule alone is NOT enough. With the broadcasters' own search
    /// terms au/ca/nz do fill up, but with news and talk that pass a sender
    /// rule effortlessly. A row of public-broadcast radio plays with a sports
    /// show in it would be a false statement.
    ///
    /// The measurement delivers the clean separation with it: ALL genuine
    /// hits carry the FORM categories `Drama`/`Fiction`, and not one of the
    /// false hits does. The form category beats the topic category.
    ///
    /// When the categories are missing entirely (the directory does not
    /// deliver them), the entry counts as NOT evidenced. Nothing whose form
    /// is unknown is taken in, the same line as with the rights situation.
    static let fictionCategories: Set<String> = ["drama", "fiction", "science fiction",
                                                 "comedy fiction", "drama & fiction"]

    static func isFiction(categories: [String]?) -> Bool {
        guard let categories else { return false }
        return categories.contains { fictionCategories.contains($0.lowercased()) }
    }

    /// Broadcasters whose language is among the active suggestion languages.
    static func active(forLanguages codes: [String]) -> [Broadcaster] {
        broadcasters.filter { codes.contains($0.language) }
    }

    /// The live row is loaded for this session once every search answered.
    static func liveRowIsLoaded(answers: Int, failures: Int) -> Bool {
        answers > 0 && failures == 0
    }
}
