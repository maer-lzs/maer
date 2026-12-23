// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Combine
import OSLog

/// The public-broadcast row loads LIVE. The positive-list rule
/// (`OERRCuration`) applied to the Apple directory via the existing search
/// client, one query per active language in its broadcasters' storefronts.
/// The hand-curated `HoerspielCuration` OERR entries are the SEED and the
/// offline/failure fallback. Never less than today. Applies calm-gated;
/// once per session, healed on connectivity like the catalog stores.
@MainActor
final class OERRLiveStore: ObservableObject {
    static let shared = OERRLiveStore()

    /// Seed first (the familiar tiles keep their spots), live additions after.
    @Published private(set) var entries: [HoerspielCuration.Entry] = []
    private var loaded = false
    private var loading = false

    /// The directory's search: a term in a storefront.
    private let search: @MainActor (String, String) async throws -> [PodcastSearchResult]
    init(search: @escaping @MainActor (String, String) async throws -> [PodcastSearchResult] = {
        try await ITunesDirectory().search($0, country: $1)
    }) { self.search = search }

    /// The current row content. Seed synchronously when nothing loaded yet.
    func current(forLanguages codes: [String]) -> [HoerspielCuration.Entry] {
        let base = entries.isEmpty
            ? HoerspielCuration.feeds(forLanguages: codes).filter { $0.group == .oerr }
            : entries
        return base.filter { entry in
            guard let language = entry.language else { return true }
            return codes.contains(language)
        }
    }

    /// The ONE surface entry point. Live for OERR, pure
    /// curation data otherwise. The dependency arrow points store → data;
    /// the Models layer never touches this type.
    static func feeds(for source: CatalogSource, languages: [String]) -> [HoerspielCuration.Entry] {
        source == .oerr
            ? shared.current(forLanguages: languages)
            : source.curatedFeeds(forLanguages: languages)
    }

    func ensureLoaded(forLanguages codes: [String]) async {
        guard !loaded, !loading else { return }
        #if DEBUG
        if UITestSeed.isActive { return }   // seed-only in the harness
        #endif
        // Set before the first suspension: a second caller that came in
        // while this one waited at the door found the flag still down and
        // started a second load beside it.
        loading = true
        defer { loading = false }
        guard await Reachability.isConnected() else { return }

        let seed = HoerspielCuration.feeds(forLanguages: ["de", "en", "fr", "it", "es",
                                                          "nl", "sv", "no", "da", "fi",
                                                          "pt", "ja", "ko"])
            .filter { $0.group == .oerr }
        var merged = seed
        var answers = 0
        var failures = 0
        var seenFeeds = Set(seed.map { PodcastIdentity.normalizeFeedURL($0.feedURL) })

        // One query per active language, in each of its storefronts.
        let active = OERRCuration.active(forLanguages: codes)
        let storefronts = Set(active.map(\.storefront))
        for storefront in storefronts {
            guard let language = active.first(where: { $0.storefront == storefront })?.language,
                  let languageTerm = OERRCuration.searchTerms[language] else { continue }
            // The plain language term finds only the one large broadcaster
            // in au/ca/nz. The local broadcasters need terms of their own.
            // The language term stays as the basis and the broadcaster terms
            // are added; broadcasters WITHOUT own terms are unchanged.
            var terms = [languageTerm]
            for broadcaster in active where broadcaster.storefront == storefront {
                terms += broadcaster.searchTerms
            }
            var hits: [PodcastSearchResult] = []
            var seenHits = Set<String>()
            for term in terms {
                guard AppStorageKeys.appleCatalogEnabledValue else { continue }
                let found: [PodcastSearchResult]
                do {
                    found = try await search(term, storefront)
                    answers += 1
                } catch {
                    Logger.rss.notice("OERR live search failed: \(FailureReason.of(error), privacy: .public)")
                    failures += 1
                    found = []
                }
                for hit in found where seenHits.insert(hit.feedURL).inserted { hits.append(hit) }
            }
            var accepted = 0
            for hit in hits {
                guard let broadcaster = OERRCuration.matches(artistName: hit.author) else { continue }
                // Sender AND form. Without the form gate the broadcaster's
                // news would stand in a radio-play row (measured).
                guard OERRCuration.isFiction(categories: hit.categories) else { continue }
                let normalized = PodcastIdentity.normalizeFeedURL(hit.feedURL)
                guard seenFeeds.insert(normalized).inserted else { continue }
                merged.append(HoerspielCuration.Entry(
                    title: hit.title, author: hit.author ?? "",
                    feedURL: hit.feedURL,
                    language: broadcaster.language == "de" ? nil : broadcaster.language,
                    group: .oerr, country: broadcaster.country,
                    artworkURL: hit.artworkURL))
                accepted += 1
            }
            Logger.rss.notice("OERR live storefront=\(storefront, privacy: .public) terms=\(terms.count) hits=\(hits.count) accepted=\(accepted)")
        }
        // Loaded once every search answered, also with nothing new: a row
        // that asks again on every open is a request without an answer to
        // gain. A failed search is no answer, the next open asks again.
        loaded = OERRCuration.liveRowIsLoaded(answers: answers, failures: failures)
        let result = merged
        ScrollCalm.run { [weak self] in self?.entries = result }
    }
}
