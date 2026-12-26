// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The network questions of the free catalogues, one seam per client, shared
/// by every loader that asks that client. Each `live` seam calls the static
/// client function with exactly the arguments the loaders passed before,
/// defaults spelled out; a witness hands in its own and runs a loader
/// without the network.
nonisolated struct ArchiveSeam: Sendable {
    /// `whole`: a language that failed fails the answer.
    var popularLibriVoxByLanguage: @Sendable (_ rowsPerLanguage: Int, _ languageCodes: [String],
                                              _ limit: Int, _ page: CatalogPage, _ whole: Bool) async throws -> [ArchivePopularDoc]
    var audiobooksOutsideLibriVox: @Sendable (_ rows: Int, _ languageCodes: [String], _ page: CatalogPage,
                                              _ unfiltered: Bool) async throws -> (docs: [ArchivePopularDoc], unfiltered: Bool)
    var popularOldTimeRadio: @Sendable (_ rows: Int, _ page: CatalogPage) async throws -> [ArchivePopularDoc]
    var popularMusic: @Sendable (_ area: ArchiveMusicArea, _ rows: Int, _ page: CatalogPage) async throws -> [ArchivePopularDoc]
    var popularArchiveMusic: @Sendable (_ query: String, _ rows: Int, _ page: Int) async throws -> [ArchivePopularDoc]
    var metadataOnly: @Sendable (_ identifier: String) async throws -> ArchiveOrgClient.MetadataResponse.Meta?
    var liveness: @Sendable (_ identifier: String) async -> DeadCatalogItems.Liveness

    static let live = ArchiveSeam(
        popularLibriVoxByLanguage: {
            try await ArchiveOrgClient.popularLibriVoxByLanguage(rowsPerLanguage: $0, languageCodes: $1,
                                                                 limit: $2, page: $3, whole: $4)
        },
        audiobooksOutsideLibriVox: {
            try await ArchiveOrgClient.audiobooksOutsideLibriVox(rows: $0, languageCodes: $1,
                                                                 page: $2, unfiltered: $3)
        },
        popularOldTimeRadio: { try await ArchiveOrgClient.popularOldTimeRadio(rows: $0, page: $1) },
        popularMusic: { try await ArchiveOrgClient.popularMusic(area: $0, rows: $1, page: $2) },
        popularArchiveMusic: { try await ArchiveOrgClient.popularArchiveMusic(query: $0, rows: $1, page: $2) },
        metadataOnly: { try await ArchiveOrgClient.metadataOnly(identifier: $0) },
        liveness: { await ArchiveOrgClient.liveness(identifier: $0) })
}

nonisolated struct JamendoSeam: Sendable {
    var popularTracks: @Sendable (_ limit: Int, _ tags: [String], _ offset: Int,
                                  _ filter: JamendoFilter) async throws -> [JamendoTrack]
    /// Whether this build carries a Jamendo key. No network, but it decides
    /// whether the row asks at all, so a witness sets it too.
    var clientId: @MainActor @Sendable () -> String?

    static let live = JamendoSeam(
        popularTracks: { try await JamendoClient.popularTracks(limit: $0, tags: $1, offset: $2, filter: $3) },
        clientId: { JamendoClient.clientId() })
}

nonisolated struct GutenbergSeam: Sendable {
    var audiobooks: @Sendable (_ languages: [String], _ page: Int) async throws -> [GutenbergClient.Book]

    static let live = GutenbergSeam(
        audiobooks: { try await GutenbergClient.audiobooks(languages: $0, page: $1) })

    /// The first page in every language, asked when nothing came back in
    /// the chosen languages; nil when it is not asked.
    func unfilteredFirstPage(after found: [GutenbergClient.Book], codes: [String]) async throws -> [GutenbergClient.Book]? {
        guard found.isEmpty, !codes.isEmpty else { return nil }
        return try await audiobooks([], 1)
    }
}

nonisolated struct LibriVoxSeam: Sendable {
    var newBooks: @Sendable (_ sinceDays: Int, _ limit: Int) async throws -> [LibriVoxBook]
    /// The raw feed of one book, for the hi-res cover behind it.
    var rssFeed: @Sendable (_ url: URL) async throws -> Data

    static let live = LibriVoxSeam(
        newBooks: { try await LibriVoxClient.newBooks(sinceDays: $0, limit: $1) },
        rssFeed: { url in
            try await RequestRetryPolicy.fetch(URLRequest(url: url)).0
        })
}

/// The Musopen recordings on Wikimedia Commons.
nonisolated struct MusopenSeam: Sendable {
    /// The row of the day: one answer from the day's letter.
    var row: @Sendable (_ date: Date, _ limit: Int) async throws -> MusopenCatalog.Page
    /// The next answer of the whole catalog from where the reader stands.
    var next: @Sendable (_ cursor: MusopenCatalog.Cursor) async throws -> (page: MusopenCatalog.Page, next: MusopenCatalog.Cursor?) = { _ in (MusopenCatalog.Page(), nil) }

    static let live = MusopenSeam(row: { try await MusopenClient.row(on: $0, limit: $1) },
                                  next: { try await MusopenClient.next(from: $0) })
}

/// Every seam, as one argument for every catalogue loader.
nonisolated struct CatalogClients: Sendable {
    var archive: ArchiveSeam
    var jamendo: JamendoSeam
    var gutenberg: GutenbergSeam
    var librivox: LibriVoxSeam
    var musopen: MusopenSeam = .live

    static let live = CatalogClients(archive: .live, jamendo: .live, gutenberg: .live, librivox: .live)
}

/// What the loaders read from the settings before they ask: which sources
/// are on, and in which languages. Read at the moment a load starts; a
/// witness hands in fixed values instead of depending on the test host's
/// settings.
nonisolated struct CatalogGates: Sendable {
    var librivox: Bool
    var archiveBooks: Bool
    var gutenberg: Bool
    var jamendo: Bool
    var freeAudiobooksArea: Bool
    var freeClassical: Bool
    var netlabels: Bool
    var languages: [String]
    var musopen: Bool = false

    /// The same gates with every source but Gutenberg closed.
    var onlyGutenberg: CatalogGates {
        CatalogGates(librivox: false, archiveBooks: false, gutenberg: gutenberg, jamendo: false,
                     freeAudiobooksArea: false, freeClassical: false, netlabels: false, languages: languages)
    }

    @MainActor static var live: CatalogGates {
        CatalogGates(librivox: AppStorageKeys.librivoxActive,
                     archiveBooks: AppStorageKeys.archiveBooksActive,
                     gutenberg: AppStorageKeys.gutenbergSourceActive,
                     jamendo: AppStorageKeys.jamendoActive,
                     freeAudiobooksArea: AppStorageKeys.freeAudiobooksAreaActive,
                     freeClassical: AppStorageKeys.freeClassicalActive,
                     netlabels: AppStorageKeys.netlabelsActive,
                     languages: SuggestionLanguages.current(),
                     musopen: AppStorageKeys.musopenActive)
    }
}
