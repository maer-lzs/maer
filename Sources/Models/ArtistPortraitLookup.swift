// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

// Wire subsets for the artist-portrait chain (MusicBrainz → Wikidata →
// Wikimedia Commons). Foundation-only (MaerCore rule). The orchestration
// lives in `ArtistPortraitService`.

nonisolated struct MBArtistResponse: Decodable, Sendable {
    let relations: [MBRelation]?
}
nonisolated struct MBRelation: Decodable, Sendable {
    let type: String?
    let url: MBRelationURL?
}
nonisolated struct MBRelationURL: Decodable, Sendable {
    let resource: String?
}
nonisolated struct MBArtistSearchResponse: Decodable, Sendable {
    let artists: [MBArtistHit]?
}
nonisolated struct MBArtistHit: Decodable, Sendable {
    let id: String
    let name: String?
    let score: Int?
}

/// Pure (tested): URL building + parsing for the no-key portrait chain.
/// Server first (caller's job), then MusicBrainz artist (by MBID, else a
/// CONSERVATIVE name search), its Wikidata relation, Wikidata P18, a Commons
/// thumbnail. Same open-sources principle as Lyrics/LRCLIB and CAA.
nonisolated enum ArtistPortraitLookup {
    /// Whether a body with a 200 is an answer of these services, a JSON
    /// object: the sign-in page of a hotel's network is none, and says
    /// nothing about an artist.
    static func isAnswer(_ body: Data) -> Bool {
        // bearable, because a body that does not read is exactly what is asked
        (try? JSONSerialization.jsonObject(with: body)) is [String: Any]
    }

    /// Whether the chain may be asked: it runs through MusicBrainz and
    /// then Wikidata and Commons, so it needs both sources on. With
    /// Wikimedia off the chain went on to Wikidata all the same.
    static func chainAllowed(musicBrainzOn: Bool, wikimediaOn: Bool) -> Bool {
        musicBrainzOn && wikimediaOn
    }

    /// MB artist lookup by MBID, with URL relations (carries the Wikidata link).
    static func artistByMBIDURL(_ mbid: String) -> URL? {
        guard !mbid.isEmpty else { return nil }
        return URL(string: "https://musicbrainz.org/ws/2/artist/\(mbid)?inc=url-rels&fmt=json")
    }

    /// MB artist SEARCH by name. Used only without an MBID; the caller
    /// accepts the hit only when `uniqueSearchHit` says it is unambiguous.
    static func artistSearchURL(name: String) -> URL? {
        let n = RadioArtworkLookup.escapeLucene(name)
        guard !n.isEmpty,
              var comps = URLComponents(string: "https://musicbrainz.org/ws/2/artist") else { return nil }
        comps.setQuery([
            URLQueryItem(name: "query", value: "artist:\"\(n)\""),
            URLQueryItem(name: "fmt", value: "json"),
            URLQueryItem(name: "limit", value: "2"),
        ])
        return comps.url
    }

    /// Conservative: exactly one strong hit (score ≥ 95) whose name matches
    /// case-insensitively. A color circle beats a WRONG face.
    static func uniqueSearchHit(_ response: MBArtistSearchResponse, name: String) -> String? {
        let strong = (response.artists ?? []).filter { ($0.score ?? 0) >= 95 }
        guard strong.count == 1, let hit = strong.first,
              hit.name?.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        else { return nil }
        return hit.id
    }

    /// The artist's Wikidata entity id (Q…) from its MB URL relations.
    static func wikidataEntity(_ response: MBArtistResponse) -> String? {
        for relation in response.relations ?? [] where relation.type == "wikidata" {
            if let resource = relation.url?.resource,
               let q = resource.split(separator: "/").last, q.hasPrefix("Q") {
                return String(q)
            }
        }
        return nil
    }

    static func wikidataEntityURL(_ entity: String) -> URL? {
        guard entity.hasPrefix("Q") else { return nil }
        return URL(string: "https://www.wikidata.org/wiki/Special:EntityData/\(entity).json")
    }

    /// P18 (image) claim → the Commons file name, from the raw EntityData JSON
    /// (parsed structurally. The shape is deep but stable).
    static func p18FileName(fromEntityData data: Data, entity: String) -> String? {
        claimFileName(fromEntityData: data, entity: entity, property: "P18")
    }

    /// Generalized claim-image extraction (P18 portraits, P154 logos). The
    /// radio logo chain reuses the SAME parser.
    static func claimFileName(fromEntityData data: Data, entity: String, property: String) -> String? {
        guard let value = claimValues(fromEntityData: data, entity: entity, property: property).first as? String,
              !value.isEmpty else { return nil }
        return value
    }

    /// The entities a property names, such as the countries something lies in.
    static func claimEntities(fromEntityData data: Data, entity: String, property: String) -> [String] {
        claimValues(fromEntityData: data, entity: entity, property: property).compactMap { ($0 as? [String: Any])?["id"] as? String }
    }

    /// What each claim of a property says, in their order; nil for one that
    /// says no value.
    private static func claimValues(fromEntityData data: Data, entity: String, property: String) -> [Any?] {
        // bearable, because the caller asks before whether the answer reads
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entities = root["entities"] as? [String: Any],
              let ent = entities[entity] as? [String: Any],
              let claims = ent["claims"] as? [String: Any],
              let claim = claims[property] as? [[String: Any]] else { return [] }
        return claim.map { (($0["mainsnak"] as? [String: Any])?["datavalue"] as? [String: Any])?["value"] }
    }

    /// Commons serves a sized thumbnail via Special:FilePath. The file name
    /// is one encoded path segment: a `?` in it is part of the name, not the
    /// start of a query.
    static func commonsThumbURL(fileName: String, width: Int = 400) -> URL? {
        let segment = FreeCatalog.encodedPathSegment(fileName)
        guard !fileName.isEmpty,
              var comps = URLComponents(string: "https://commons.wikimedia.org/wiki/Special:FilePath/\(segment)") else { return nil }
        comps.setQuery([URLQueryItem(name: "width", value: String(width))])
        return comps.url
    }
}
