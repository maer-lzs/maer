// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// Shuffle play on a music catalog row or a shelf, drawing from the WHOLE
/// shelf rather than from the twelve visible tiles. A shelf holds several
/// thousand recordings; drawing from the preview would always yield the same
/// ones.
///
/// Two measurements decide the shape:
///  * archive.org supports `sort=random`, but **not per call**: three quick
///    repetitions return identical titles (caching), different ones only
///    after some minutes. Different PAGES return different titles at once.
///    Hence random sort AND a random page, so every tap differs instead of
///    every tenth.
///  * Jamendo does NOT know `order=random` (`status=failed`), so there the
///    draw runs over a random `offset`. Named honestly rather than claimed.
///
/// The rest of the draw is CONTEXT, never the queue: since orders and
/// context split, a shuffle hands its tail to the collection-start path
/// (the hand-placed orders survive, and the tail dies with the next
/// start). Appending to the queue was the pre-split form and would bury
/// the user's own plan under twelve drawn titles.
@MainActor
enum CatalogShuffle {
    /// How many titles one shuffle pulls (the first plays, the rest queue).
    static let batch = 12

    /// How many pages of `pageSize` a total the server reports fills, at
    /// least one, for any total: `(total + pageSize - 1)` would overflow
    /// near the end of Int. Pure.
    nonisolated static func pageCount(total: Int, pageSize: Int) -> Int {
        guard total > 0, pageSize > 0 else { return 1 }
        let (whole, rest) = total.quotientAndRemainder(dividingBy: pageSize)
        return rest == 0 ? whole : whole + 1
    }

    /// Deepest page the draw may reach: the whole stock as far as the
    /// search hands it out, not a window. This is the "anything at all"
    /// gesture, in deliberate contrast to the row's daily rotation inside
    /// the top tenth.
    static func maxPage(total: Int, rows: Int, reach: Int = ArchiveDecoder.deepPagingLimit) -> Int {
        let reachable = min(total, reach)
        guard reachable > rows, rows > 0 else { return 1 }
        return max(1, reachable / rows)
    }

    /// Where a music draw asks and how it starts, the app's own by default;
    /// a witness hands in its own.
    struct Ends {
        /// One random page of an archive.org query.
        var archive: (_ query: String, _ rows: Int, _ page: Int) async throws -> [ArchivePopularDoc] = {
            try await ArchiveOrgClient.popular(query: $0, rows: $1, page: $2, sort: "random")
        }
        /// The number of tracks a Jamendo query last named.
        var heldTracks: (_ tags: [String]) -> Int? = { JamendoClient.rememberedFullCount(tags: $0, filter: .none) }
        var jamendo: (_ limit: Int, _ tags: [String], _ offset: Int) async throws -> [JamendoTrack] = {
            try await JamendoClient.popularTracks(limit: $0, tags: $1, offset: $2)
        }
        var albumSongs: CatalogShuffleSongs.AlbumSongs = { await ArchiveMusicLoader.albumSongs(albumId: $0) }
        var play: (_ items: [LibraryItem], _ sourceTitle: String, _ coordinator: PlayerCoordinator) async -> Void = {
            await $2.playInOrder(items: $0, contextSource: $1)
        }
        var context: PlaybackContext = .shared
        /// The mark of a draw, taken before it waits, and whether nothing
        /// was asked for since; an automatic advance is no ask.
        var ask: (_ coordinator: PlayerCoordinator) -> Int = { $0.askToStart() }
        var isNewest: (_ coordinator: PlayerCoordinator, _ mark: Int) -> Bool = { $0.isNewestAsk($1) }
    }

    /// Draw from an archive.org area and start playing.
    static func play(area: ArchiveMusicArea, coordinator: PlayerCoordinator, ends: Ends = Ends()) async {
        let mark = ends.ask(coordinator)
        let page = Int.random(in: 1...maxPage(total: area.measuredTotal, rows: batch))
        do {
            let docs = try await ends.archive(area.query, batch, page)
            let items = docs.filter { FreeCatalog.isCuratedArchiveDoc($0) }
                .compactMap { FreeCatalogProvider.shared.remember(popular: $0) }
            Logger.library.notice("SHUFFLE area=\(area.key, privacy: .public) page=\(page) got=\(items.count)")
            await start(items, after: mark, coordinator: coordinator, sourceTitle: area.title, from: FreeCatalog.archivePrefix, asSongs: true, ends: ends)
        } catch {
            guard !error.isCancellation, !Task.isCancelled else {
                if let off = switchedOff(allowed: ExternalSources.isAllowed(ExternalSources.internetArchive)) {
                    sayFailure(off, coordinator: coordinator, title: area.title, from: FreeCatalog.archivePrefix)
                }
                return
            }
            Logger.library.error("SHUFFLE area=\(area.key, privacy: .public) page=\(page) FAILED: \(FailureReason.of(error), privacy: .public)")
            sayFailure(ErrorSentence.of(error), coordinator: coordinator, title: area.title, from: FreeCatalog.archivePrefix)
        }
    }

    /// Draw from Jamendo (no random order there. Random offset instead).
    /// Without a client_id the draw asks nothing and names that cause; a
    /// witness hands in the missing one.
    static func playJamendo(tags: [String] = [], clientId: String? = JamendoClient.clientId(),
                            coordinator: PlayerCoordinator) async {
        if let missing = jamendoMissing(clientId: clientId) {
            Logger.library.notice("SHUFFLE jamendo: no client_id")
            sayFailure(missing, coordinator: coordinator, title: String(localized: "Music (Jamendo)"), from: FreeCatalog.jamendoPrefix)
            return
        }
        await drawJamendo(tags: tags, coordinator: coordinator)
    }

    /// The Jamendo draw behind the question for the key.
    static func drawJamendo(tags: [String], coordinator: PlayerCoordinator, ends: Ends = Ends()) async {
        let offset = Int.random(in: offsetRange(remembered: ends.heldTracks(tags)))
        let mark = ends.ask(coordinator)
        do {
            let tracks = try await ends.jamendo(batch, tags, offset)
            let items = tracks.compactMap { FreeCatalogProvider.shared.remember(track: $0) }
            Logger.library.notice("SHUFFLE jamendo offset=\(offset) got=\(items.count)")
            await start(items, after: mark, coordinator: coordinator,
                        sourceTitle: String(localized: "Music (Jamendo)"), from: FreeCatalog.jamendoPrefix, ends: ends)
        } catch {
            guard !error.isCancellation, !Task.isCancelled else {
                if let off = switchedOff(allowed: ExternalSources.isAllowed(ExternalSources.jamendo)) {
                    sayFailure(off, coordinator: coordinator, title: String(localized: "Music (Jamendo)"), from: FreeCatalog.jamendoPrefix)
                }
                return
            }
            Logger.library.error("SHUFFLE jamendo FAILED: \(FailureReason.of(error), privacy: .public)")
            sayFailure(ErrorSentence.of(error), coordinator: coordinator,
                       title: String(localized: "Music (Jamendo)"), from: FreeCatalog.jamendoPrefix)
        }
    }

    /// Where a Jamendo draw may start: within the first 600 tracks (Jamendo
    /// has no random order, the top of its popularity is the usable field),
    /// and within the tracks the query holds when its last answer named
    /// fewer (`JamendoClient.rememberedFullCount`). Without a named number
    /// as before. Pure.
    nonisolated static func offsetRange(remembered: Int?) -> Range<Int> {
        let field = 600
        guard let remembered, remembered > 0 else { return 0..<field }
        return 0..<max(1, min(field, remembered))
    }

    /// The sentence a Jamendo draw says when the build and the listener
    /// carry no client_id; nil when one is there.
    nonisolated static func jamendoMissing(clientId: String?) -> String? {
        clientId == nil
            ? String(localized: "Jamendo is not set up in this build. You can enter your own client_id under External Sources.")
            : nil
    }

    /// The stock behind each book query, learned from the first answer of
    /// a session, so later draws need one request instead of two.
    private static var bookTotals: [String: Int] = [:]

    /// The archive.org query a book draw asks: the source's one base query,
    /// in the listener's languages where the source is read in several
    /// (LibriVox, the archive audiobooks). Old Time Radio is drawn whole,
    /// like its rows. Nil for a source that is not on archive.org.
    nonisolated static func bookQuery(for source: CatalogSource, languageCodes: [String]) -> String? {
        guard let base = ArchiveOrgClient.archiveBaseQuery(for: source) else { return nil }
        guard source != .oldTimeRadio,
              let clause = FreeCatalog.archiveLanguageClause(codes: languageCodes) else { return base }
        return base + " AND " + clause
    }

    /// Draw ONE title from a book catalogue and start it as a book: a work
    /// in parts is a long listen, so the draw hands no context of further
    /// books along. Archive sources draw a random page within the search's
    /// reach (`maxPage`); Gutenberg, which has no random order, a random
    /// page of its audiobook list. `draw` is the source's own by default.
    static func playBook(source: CatalogSource, coordinator: PlayerCoordinator,
                         draw: (() async throws -> [LibraryItem])? = nil) async {
        let mark = coordinator.askToStart()
        await playBook(source: source,
                       draw: draw ?? { try await drawBooks(source: source, languageCodes: SuggestionLanguages.current()) },
                       open: { pick in await unbound { await coordinator.open(item: pick) } },
                       fail: {
                           sayFailure($0, coordinator: coordinator, title: source.title,
                                      from: source == .gutenberg ? FreeCatalog.gutenbergPrefix : FreeCatalog.archivePrefix)
                       },
                       superseded: { !coordinator.isNewestAsk(mark) })
    }

    /// The book draw with its ends handed in. A draw cancelled while it
    /// waits (its page was left) opens nothing and says nothing, even when
    /// the answer came in the same moment. So does one another title took
    /// over from meanwhile (`superseded`).
    static func playBook(source: CatalogSource,
                         draw: () async throws -> [LibraryItem],
                         open: (LibraryItem) async -> Void,
                         fail: (String) -> Void,
                         superseded: () -> Bool = { false }) async {
        do {
            let items = try await draw()
            guard !Task.isCancelled, !superseded() else {
                Logger.library.notice("SHUFFLE books source=\(source.rawValue, privacy: .public) cancelled")
                return
            }
            Logger.library.notice("SHUFFLE books source=\(source.rawValue, privacy: .public) got=\(items.count)")
            guard let pick = items.randomElement() else {
                fail(String(localized: "Shuffle found nothing to play this time. Please try again."))
                return
            }
            await open(pick)
        } catch {
            guard !error.isCancellation, !Task.isCancelled else {
                Logger.library.notice("SHUFFLE books source=\(source.rawValue, privacy: .public) cancelled")
                if let off = switchedOff(allowed: source.isAllowed) { fail(off) }
                return
            }
            Logger.library.error("SHUFFLE books source=\(source.rawValue, privacy: .public) FAILED: \(FailureReason.of(error), privacy: .public)")
            fail(ErrorSentence.of(error))
        }
    }

    /// A start that has begun runs to its end: leaving the page cancels the
    /// waiting draw, never a start halfway through.
    private static func unbound(_ start: @escaping @MainActor () async -> Void) async {
        await Task { await start() }.value
    }

    /// The titles of one drawn page. A language that carries nothing falls
    /// back to the whole source, as the rows do.
    private static func drawBooks(source: CatalogSource, languageCodes: [String]) async throws -> [LibraryItem] {
        if source == .gutenberg {
            return try await drawGutenberg(languageCodes: languageCodes)
        }
        guard let filtered = bookQuery(for: source, languageCodes: languageCodes) else { return [] }
        let items = try await drawArchive(query: filtered, source: source)
        guard items.isEmpty, let whole = bookQuery(for: source, languageCodes: []), whole != filtered else { return items }
        return try await drawArchive(query: whole, source: source)
    }

    private static func drawArchive(query: String, source: CatalogSource) async throws -> [LibraryItem] {
        var total = bookTotals[query]
        if total == nil {
            let first = try await ArchiveOrgClient.popularWithTotal(query: query, rows: batch, page: 1, sort: "random")
            total = first.total ?? 0
            bookTotals[query] = total
            if maxPage(total: total ?? 0, rows: batch) == 1 {
                return CatalogShelfEntries.books(first.docs, source: source)
            }
        }
        let page = Int.random(in: 1...maxPage(total: total ?? 0, rows: batch))
        let docs = try await ArchiveOrgClient.popular(query: query, rows: batch, page: page, sort: "random")
        return CatalogShelfEntries.books(docs, source: source)
    }

    /// gutendex answers 32 titles a page.
    private static let gutenbergPageSize = 32

    /// The language sets whose Gutenberg list was empty; their draw asks
    /// the whole list.
    private static var gutenbergWithoutLanguage: Set<String> = []

    private static func drawGutenberg(languageCodes: [String]) async throws -> [LibraryItem] {
        let key = "gutenberg:" + languageCodes.joined(separator: ",")
        var codes = gutenbergWithoutLanguage.contains(key) ? [] : languageCodes
        var total = bookTotals[key]
        if total == nil {
            var first = try await GutenbergClient.audiobooksWithTotal(languages: codes, page: 1)
            if first.books.isEmpty, !codes.isEmpty {
                codes = []
                gutenbergWithoutLanguage.insert(key)
                first = try await GutenbergClient.audiobooksWithTotal(languages: codes, page: 1)
            }
            total = first.total ?? first.books.count
            bookTotals[key] = total
            if (total ?? 0) <= gutenbergPageSize { return CatalogShelfEntries.books(first.books) }
        }
        let pages = Self.pageCount(total: total ?? 0, pageSize: gutenbergPageSize)
        let books = try await GutenbergClient.audiobooks(languages: codes, page: Int.random(in: 1...pages))
        return CatalogShelfEntries.books(books)
    }

    /// First one plays, the rest become the CONTEXT (the collection-start
    /// path); hand-placed orders in the queue keep their right of way. A
    /// draw without a playable title says so instead of doing nothing.
    /// `asSongs`: an album plays as its songs (`CatalogShuffleSongs`).
    /// A draw cancelled while it waited starts nothing (`unbound`), and
    /// neither does one after whose `mark` another title was asked for.
    private static func start(_ items: [LibraryItem], after mark: Int, coordinator: PlayerCoordinator,
                              sourceTitle: String, from catalog: String, asSongs: Bool = false, ends: Ends) async {
        guard !Task.isCancelled, ends.isNewest(coordinator, mark) else {
            Logger.library.notice("SHUFFLE \(sourceTitle, privacy: .public) cancelled")
            return
        }
        guard !items.isEmpty else {
            sayFailure(String(localized: "Shuffle found nothing to play this time. Please try again."),
                       coordinator: coordinator, title: sourceTitle, from: catalog)
            return
        }
        guard asSongs else {
            await unbound { await ends.play(items, sourceTitle, coordinator) }
            return
        }
        await unbound {
            await CatalogShuffleSongs.start(items, context: ends.context,
                                            play: { await ends.play($0, sourceTitle, coordinator) },
                                            songs: { await CatalogShuffleSongs.songs(of: $0, albumSongs: ends.albumSongs) })
        }
    }

    /// What a draw that was called off says: nothing when its page was left,
    /// the one sentence when its source is off and refused the question.
    private static func switchedOff(allowed: Bool) -> String? {
        Task.isCancelled || allowed ? nil : FreeCatalog.SourceSwitchedOff().errorDescription
    }

    /// A shuffle that starts nothing says why in the notice channel, like
    /// any tap that opens nothing. `catalog` is the namespace of the drawn
    /// titles: a line without one is taken for a title of Audiobookshelf and
    /// hidden once another person signs in there.
    private static func sayFailure(_ sentence: String, coordinator: PlayerCoordinator, title: String, from catalog: String) {
        coordinator.sayOpenFailure(sentence, cause: .server, title: title, itemId: catalog)
    }
}

/// The form is DATA-DRIVEN, not decided per collection. Measured on real
/// entries: netlabels 4 to 79 tracks, shellac jazz 36, classical 1. A rule
/// per surface would therefore be wrong. The answer decides.
///
/// The detail answer is fetched on tap anyway (without it there is no
/// playback address), and it carries the track count:
///  * **one track → play at once**, so a three-minute piece just starts,
///  * **several tracks → album page** with a track list; a tap there plays
///    THAT track, over the same offset path as the OTR bundles.
///
/// No guessing, no per-collection special case, no second load path.
@MainActor
enum CatalogTap {
    /// `router` answers the item's source; the live one by default. The
    /// answer can take seconds: what was asked for since the tap stays.
    static func open(item: LibraryItem,
                     coordinator: PlayerCoordinator,
                     pushMusicRoute: @MainActor (MusicRoute) -> Void,
                     router: ItemRouter = .live) async {
        let mark = coordinator.askToStart()
        let count: Int
        do {
            count = try await router.provider(item.id).fetchItemDetail(itemId: item.id).media.tracks?.count ?? 1
        } catch {
            Logger.library.notice("SHUFFLE detail not read, played as one track: \(FailureReason.of(error), privacy: .public)")
            count = 1
        }
        if count > 1 {
            pushMusicRoute(.catalogAlbum(item.id))
        } else if coordinator.isNewestAsk(mark) {
            await coordinator.open(item: item)
        } else {
            Logger.library.notice("SHUFFLE tap gave way to a newer wish")
        }
    }
}
