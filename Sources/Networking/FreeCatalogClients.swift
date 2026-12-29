// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog
import Synchronization

/// The two KEYLESS free-audiobook services. Decode failures THROW. A broken
/// answer never becomes a silently empty row.
nonisolated enum LibriVoxClient {
    /// The decoder lives with the pure layer (`FreeCatalogDecoders`).
    nonisolated static func decodeFeed(_ data: Data) throws -> [LibriVoxBook] {
        try LibriVoxDecoder.decodeFeed(data)
    }

    /// New catalog additions since `sinceDays` ago ("Neu bei LibriVox").
    /// Title search over the SAME API. The ^ prefix is the API's own
    /// stemming operator, so no second client is needed.
    static func searchBooks(title: String, limit: Int = 10) async throws -> [LibriVoxBook] {
        var comp = URLComponents(string: "https://librivox.org/api/feed/audiobooks/")!
        comp.setQuery([
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "extended", value: "1"),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "title", value: "^" + title),
        ])
        guard let url = comp.url else { return [] }
        let (data, _) = try await RequestRetryPolicy.fetch(URLRequest(url: url), still: ExternalSources.still(ExternalSources.librivox))
        return try decodeFeed(data)
    }

    /// The fields a ROW needs. `extended=1` alone answers 291 kB for 20
    /// books, of which 95 % is the chapter list; `extended=1` PLUS `fields=`
    /// answers 45 kB and still carries `genres`.
    ///
    /// `sections` is deliberately absent: a row shows no chapters. The detail
    /// path fetches the full book by id when it needs them
    /// (`FreeCatalogProvider.fetchItemDetail`). Metadata where it is needed,
    /// not on every tile.
    static let rowFields = "id,title,language,totaltimesecs,url_iarchive,"
        + "url_librivox,url_rss,authors,genres,description"

    /// `extended=1` roughly doubles the answer time (7–19 s without, 21–35 s
    /// with, same `limit`), and the server computes the whole answer before it
    /// sends the first byte. Against the shared 20 s request timeout this call
    /// therefore ran the retry ladder into a failure, so it carries its own
    /// 45 s ceiling.
    ///
    /// `extended=1` stays: it is the only way to get `url_iarchive`, and the
    /// cover of every LibriVox tile hangs off it. Neither `fields=` nor the
    /// bare form brings it back. Since the pass publishes per finished source,
    /// arriving late costs no other row anything.
    static func newBooks(sinceDays: Int, limit: Int,
                         fetch: (URLRequest) async throws -> (Data, HTTPURLResponse?) = { try await RequestRetryPolicy.fetch($0, still: ExternalSources.still(ExternalSources.librivox)) })
        async throws -> [LibriVoxBook] {
        let since = Int(Date().timeIntervalSince1970) - sinceDays * 86_400
        var comp = URLComponents(string: "https://librivox.org/api/feed/audiobooks/")!
        comp.setQuery([
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "extended", value: "1"),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "since", value: String(since)),
            URLQueryItem(name: "fields", value: rowFields),
        ])
        guard let url = comp.url else { return [] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 45
        let (data, _) = try await fetch(request)
        return try decodeFeed(data)
    }

    /// One book by id (detail resolution for popular-row playback bridges).
    static func book(id: String) async throws -> LibriVoxBook? {
        var comp = URLComponents(string: "https://librivox.org/api/feed/audiobooks/")!
        comp.setQuery([
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "extended", value: "1"),
            URLQueryItem(name: "id", value: id),
        ])
        guard let url = comp.url else { return nil }
        let (data, _) = try await RequestRetryPolicy.fetch(URLRequest(url: url))
        return try decodeFeed(data).first
    }
}

/// Project Gutenberg audiobooks via Gutendex. Keyless JSON, the
/// audio formats ride in the answer. Rights situation is the friendliest we
/// found: public domain in the US, explicitly WITHOUT
/// purpose limitation, sharing ban or storage ban. The three clauses that
/// killed SRG. Only the TRADEMARK "Project Gutenberg" may not be used for
/// own works; naming the source is fine and we do it in the row.
nonisolated enum GutenbergClient {
    /// The shapes and decoders live with the pure layer (`FreeCatalogDecoders`);
    /// the names stay here for the callers.
    typealias Book = GutenbergDecoder.Book

    nonisolated static func decodeWithCount(_ data: Data) throws -> (books: [Book], total: Int?) {
        try GutenbergDecoder.decodeWithCount(data)
    }

    /// Audiobooks in the given languages. Gutendex pages at 32 entries; the
    /// caller decides how many pages are worth it.
    /// `topic` filters server-side over subjects AND bookshelves. Measured:
    /// philosophy 13, religion 3. Small, but that IS the stock.
    static func audiobooks(languages: [String], page: Int = 1,
                           search: String? = nil, topic: String? = nil) async throws -> [Book] {
        try await audiobooksWithTotal(languages: languages, page: page,
                                      search: search, topic: topic).books
    }

    static func audiobooksWithTotal(languages: [String], page: Int = 1,
                                    search: String? = nil, topic: String? = nil,
                                    fetch: (URLRequest) async throws -> (Data, HTTPURLResponse?) = { try await RequestRetryPolicy.fetch($0, still: ExternalSources.still(ExternalSources.gutenberg)) })
        async throws -> (books: [Book], total: Int?) {
        var comp = URLComponents(string: "https://gutendex.com/books/")!
        var items = [URLQueryItem(name: "mime_type", value: "audio/mpeg"),
                     URLQueryItem(name: "page", value: String(page))]
        if !languages.isEmpty {
            items.append(URLQueryItem(name: "languages", value: languages.joined(separator: ",")))
        }
        // gutendex's own title/author search. Same client, one param.
        if let search, !search.isEmpty {
            items.append(URLQueryItem(name: "search", value: search))
        }
        if let topic, !topic.isEmpty {
            items.append(URLQueryItem(name: "topic", value: topic))
        }
        comp.setQuery(items)
        guard let url = comp.url else { return ([], nil) }
        var request = URLRequest(url: url)
        // gutendex computes a cold `mime_type` query in 30 to 40 s, at times for
        // longer than 100 s, and answers the warm one in 40 ms. The shared 20 s
        // ceiling could only ever be met by a retry that happened to hit the
        // warm cache. This one holds per attempt, three in all; what outlasts
        // them is asked once more later (`CatalogLaterAsk`). With the per-row
        // publish it holds nothing else up.
        request.timeoutInterval = 45
        let data: Data
        let response: HTTPURLResponse?
        do {
            (data, response) = try await fetch(request)
        } catch {
            throw unavailable(error)
        }
        // A maintenance page is no answer to decode: the surfaces say that
        // Gutenberg is not answering, not that an answer could not be read.
        try answered(status: response?.statusCode)
        return try decodeWithCount(data)
    }

    /// A 5xx of gutendex is Gutenberg not answering (`GutenbergUnavailable`).
    /// A 404 is the page past the last (Django REST Framework answers it
    /// with a JSON body that reads as empty): the end. Any other 4xx is an
    /// error: with its JSON body (a 429 of the throttle) it read as an
    /// empty shelf or the end of a list.
    static func answered(status: Int?) throws {
        guard let status else { return }
        if (500...599).contains(status) { throw GutenbergUnavailable() }
        if (400...499).contains(status), status != 404 { throw APIError.http(status, "") }
    }

    /// A timeout or a refused connection is Gutenberg not answering; no
    /// network and every other failure stay as they are.
    static func unavailable(_ error: Error) -> Error {
        guard let url = error as? URLError, [.timedOut, .cannotConnectToHost].contains(url.code) else { return error }
        return GutenbergUnavailable()
    }
}

/// ONE shape for "what does this source hold on this shelf". Four sources
/// behind it, and the overview row, its chevron and the full page all ask
/// through here. A source without an archive.org query answers on its own way
/// rather than staying silently empty.
///
/// The fetch stays raw and `Sendable`: turning documents into tiles needs the
/// provider and therefore the main actor, and that is the caller's job.
nonisolated enum CatalogShelfSource {
    enum Answer: Sendable {
        case archive(docs: [ArchivePopularDoc], total: Int?)
        case gutenberg(books: [GutenbergClient.Book], total: Int?)
        /// The source cannot serve shelves at all. The surface must then not
        /// promise them (`hasChips`), rather than stay silently empty.
        case unsupported
    }

    /// A page of a Gutenberg shelf on which one topic failed beside others
    /// that answered: the books that came, and why the page is not whole.
    struct PartialPage: Error {
        let books: [GutenbergClient.Book]
        let cause: any Error
    }

    /// What a shelf query answered, in the ONE shape the day store keeps.
    /// Two kinds of stock behind it, so both lists are optional and only the
    /// one the source serves is filled.
    ///
    /// The shelves are fetched once a DAY and read from the store afterwards,
    /// for every source. A source page asks eighteen shelves, and there are
    /// six such surfaces: without a store that is the traffic of a handful of
    /// visits, and the endpoint that carries most of it hands out its stock
    /// for free.
    ///
    /// It lives in the mechanism that already has expiry, and whose founding
    /// rule is the one that matters here: **a failed lookup is never written
    /// down.** So a broken day cannot freeze the page for the rest of it.
    struct ShelfStock: Codable, Sendable {
        var total: Int?
        var books: [GutenbergClient.Book]?
        var docs: [ArchivePopularDoc]?
        /// The Jamendo lane. Optional like its siblings, and for the same
        /// reason: a non-optional field added later throws on every stored
        /// day already on a device.
        var tracks: [JamendoTrack]?
    }

    static let shelfStore = ResolutionCacheStore<ShelfStock>(
        key: "catalogShelfStock", dayBound: true)

    /// At most this many shelf queries are in flight at once, on every
    /// surface. MEASURED against the endpoint, eighteen shelves of one
    /// source: without a cap the pass takes 8,07 s, with a cap of six 7,72 s,
    /// and the median single query drops from 1,49 s to 1,13 s. The pass
    /// costs its SLOWEST shelf, not the sum, so the cap is free. Eighteen at
    /// once was the shape that had the endpoint refuse the connection during
    /// a measuring run.
    static let shelfConcurrency = 6

    /// The id a shelf's answer is filed under. The shelf name alone would
    /// collide: four book sources and two music surfaces ask the SAME shelf
    /// names of different stocks.
    static func stockId(surface: String, shelf: String) -> String {
        "\(surface)|\(shelf)"
    }

    /// What the whole cold PASS costs: every shelf of the surface, with the
    /// cap that ships. Measured through the app's own client, eighteen
    /// shelves each:
    ///
    ///     gutendex    cap 4    cold 454 s      warm 41 s
    ///     archive.org cap 6    8,4 s / 17,8 s  (no server cache, it varies)
    ///
    /// This is the size the WAITING user experiences, and a pass costs far
    /// more than the single query it is made of: a pass waits for its slowest
    /// shelf, and gutendex answers eighteen topics in waves of four.
    /// Keyed by the SURFACE, because a book source and a music area ask the
    /// same endpoint the same way and only differ in what they are called.
    /// One size for both worlds, so the rule below stays one rule.
    ///
    /// Measured: the eighteen archive shelves of a book source, and the
    /// gutendex pass. DERIVED from the same measurements, and marked as
    /// derived: the sixteen music shelves run the same query against the
    /// same endpoint with the same cap, and the shellac surface asks ten
    /// areas IN SERIES at a measured 1,2 s each.
    static func coldPassSeconds(surface: String) -> Double {
        if let source = CatalogSource(rawValue: surface) {
            switch source {
            case .gutenberg: return 450
            case .librivox, .archiveBooks, .oldTimeRadio: return 8
            default: return 0
            }
        }
        if surface == ArchiveMusicCatalog.netlabels.key { return 8 }
        if ArchiveMusicCatalog.all.contains(where: { $0.key == surface }) { return 12 }
        return 0
    }

    static func coldPassSeconds(_ source: CatalogSource) -> Double {
        coldPassSeconds(surface: source.rawValue)
    }

    /// Is the wait long enough to be worth SAYING? The placeholder that
    /// covers the cold pass hangs on this THRESHOLD, never on a source name.
    /// A skeleton shown for one second is worse than none, and if one of the
    /// fast sources ever turns slow the same rule catches it without anyone
    /// remembering to add a special case.
    static let visibleWaitSeconds: Double = 3

    /// The question is what the SURFACE makes someone wait for, and that is
    /// the pass, not one of its queries. Measured against the single query
    /// the archive sources looked fast (1,2 s) and got no placeholder, while
    /// their cold pass left gaps standing for eight seconds without saying
    /// anything.
    static func showsLoadingPlaceholder(surface: String) -> Bool {
        coldPassSeconds(surface: surface) >= visibleWaitSeconds
    }

    static func showsLoadingPlaceholder(_ source: CatalogSource) -> Bool {
        showsLoadingPlaceholder(surface: source.rawValue)
    }

    /// Whether a surface shows the placeholder of its shelves: its first pass
    /// is still outstanding, the stored day holds none of them, and the wait
    /// for them is long enough to be said.
    ///
    /// A kept stock means the shelves come from the device, so there is
    /// no wait to announce. The rule still follows the NUMBER: what
    /// changed is that the pass is no longer a network question.
    /// A stock that still loads is a wait as well, and says so.
    /// The day is read only while the pass is outstanding.
    static func showsShelfPlaceholder(surface: String, kept: KeptRead.Placeholder, passOutstanding: Bool,
                                      dayIsEmpty: @autoclosure () -> Bool) -> Bool {
        let waitsForShelves = passOutstanding && dayIsEmpty()
        switch kept {
        case .hidden: return false
        case .loading: return waitsForShelves
        case .asToday, .unreadable: return waitsForShelves && showsLoadingPlaceholder(surface: surface)
        }
    }

    /// Whether a finished pass over the shelves of a source counts as loaded.
    /// A cancelled pass is not a finished pass. It must be allowed again.
    /// Neither is a pass that brought NOTHING and reported NOTHING.
    ///
    /// A shelf whose request was cancelled answers with no content and no
    /// reason, because a cancellation is deliberately not a failure. If
    /// every shelf answers that way and the pass books itself as loaded,
    /// the surface loses its placeholder, gets no failure line and stands
    /// there empty without a word. That is exactly the state the cold
    /// archive surface was found in.
    static func passCounts(cancelled: Bool, filled: Int, failed: Int) -> Bool {
        let emptyAndSilent = filled == 0 && failed == 0
        return !cancelled && !emptyAndSilent
    }

    /// Whether a surface asks its shelves: no pass is booked yet, or the
    /// booked one left shelves that could not be asked. Booked, a failed
    /// pass takes the placeholder down; it is no answer for the next visit
    /// nor for "Retry".
    static func passIsDue(booked: Bool, failed: Int) -> Bool { !booked || failed > 0 }

    /// One page of an archive.org query with the number behind it; a witness
    /// answers in its place.
    typealias ArchiveAsk = (_ query: String, _ rows: Int, _ page: CatalogPage) async throws -> (docs: [ArchivePopularDoc], total: Int?)

    /// One page of a Gutenberg topic with the number behind it.
    typealias TopicAnswer = (books: [GutenbergClient.Book], total: Int?)
    typealias TopicAsk = @Sendable (_ topic: String, _ page: Int) async throws -> (books: [GutenbergClient.Book], total: Int?)
    static let gutendex: TopicAsk = { try await GutenbergClient.audiobooksWithTotal(languages: [], page: $1, topic: $0) }

    /// The same question as a page holds it for its shelves, which ask side
    /// by side, and the app's answer to it.
    typealias PageAsk = @Sendable (_ query: String, _ rows: Int, _ page: CatalogPage) async throws -> (docs: [ArchivePopularDoc], total: Int?)
    static let network: PageAsk = { try await ArchiveOrgClient.popularAtWithTotal(query: $0, rows: $1, page: $2) }

    /// Which shelves the stored day KNOWS this source has. The warm visit
    /// can draw exactly those and fill them in place, so nothing moves and no
    /// shelf appears that does not exist.
    static func knownShelfKeys(for source: CatalogSource,
                               defaults: UserDefaults = AppStorageKeys.store) -> Set<String> {
        let day = storedDay(source: source, defaults: defaults)
        return Set(day.compactMap { key, value in
            (value?.books?.isEmpty == false || value?.docs?.isEmpty == false) ? key : nil
        })
    }

    /// The fingerprint of the rule a shelf's answer came from: the terms that
    /// were actually asked, and the stock they were asked of. When either
    /// changes, the old entry is simply not findable, without a generation
    /// counter somebody can forget to raise.
    ///
    /// Takes the STORE ID, because that is what the store hands it, and the
    /// id is what says which surface asked.
    static func shelfRule(forId id: String) -> String {
        guard let bar = id.firstIndex(of: "|") else { return "" }
        let surface = String(id[id.startIndex..<bar])
        let shelf = String(id[id.index(after: bar)...])
        if let source = CatalogSource(rawValue: surface) {
            if shelf == CatalogGenreAxis.browseAllKey {
                let base = ArchiveOrgClient.archiveBaseQuery(for: source) ?? surface
                return base + "#all"
            }
            let terms = CatalogGenreAxis.subjects(forShelf: shelf)
            // gutendex takes one topic per request and gets the three
            // richest; the archive query takes the whole list at once.
            // "all" marks the decided all-languages behaviour: the rule
            // changed, so yesterday's language-filtered answers must not be
            // findable under the same fingerprint.
            if source == .gutenberg { return terms.prefix(3).joined(separator: "|") + "|all" }
            let base = ArchiveOrgClient.archiveBaseQuery(for: source) ?? surface
            return base + "#" + terms.joined(separator: "|")
        }
        if let area = ArchiveMusicCatalog.all.first(where: { $0.key == surface }) {
            return area.query + "#"
                + CatalogGenreAxis.musicSubjects(forShelf: shelf).joined(separator: "|")
        }
        // The Jamendo lane: ordering and rotation window decide the content,
        // so they are the fingerprint. Change either, and yesterday's stored
        // answer is simply not findable.
        if surface == JamendoClient.daySurface { return JamendoClient.popularRule }
        return ""
    }

    /// Whether a source can answer the shelf question at all. `hasChips` reads
    /// this instead of guessing, so a surface can never promise a shelf row
    /// that no query backs.
    static func canServeShelves(_ source: CatalogSource) -> Bool {
        switch source {
        case .librivox, .archiveBooks, .oldTimeRadio, .gutenberg: true
        default: false
        }
    }

    /// The stored day of ONE surface, keyed by shelf and read ONCE per pass.
    /// Reading it per shelf would decode the whole store eighteen times for
    /// one page. The same class as the memoized keychain read (one IPC per
    /// access in a hot path).
    static func storedDay(surface: String,
                          defaults: UserDefaults = AppStorageKeys.store) -> [String: ShelfStock?] {
        var out: [String: ShelfStock?] = [:]
        for (id, value) in shelfStore.load(defaults: defaults, rule: shelfRule(forId:)) {
            let head = stockId(surface: surface, shelf: "")
            guard id.hasPrefix(head) else { continue }
            out[String(id.dropFirst(head.count))] = value
        }
        return out
    }

    static func storedDay(source: CatalogSource,
                          defaults: UserDefaults = AppStorageKeys.store) -> [String: ShelfStock?] {
        storedDay(surface: source.rawValue, defaults: defaults)
    }

    /// Writes a clean shelf answer down for the day. An empty shelf is a
    /// clean ANSWER and may be remembered; only a failure may not, and that
    /// one never reaches this line because it throws before.
    static func remember(_ answer: Answer, surface: String, shelf: String, rows: Int,
                         defaults: UserDefaults = AppStorageKeys.store) {
        let stock: ShelfStock
        switch answer {
        case .archive(let docs, let total):
            guard !docs.isEmpty else {
                shelfStore.store(.absent, for: stockId(surface: surface, shelf: shelf),
                                 rule: shelfRule(forId: stockId(surface: surface, shelf: shelf)), defaults: defaults)
                return
            }
            stock = ShelfStock(total: total, books: nil, docs: Array(docs.prefix(rows)))
        case .gutenberg(let books, let total):
            guard !books.isEmpty else {
                shelfStore.store(.absent, for: stockId(surface: surface, shelf: shelf),
                                 rule: shelfRule(forId: stockId(surface: surface, shelf: shelf)), defaults: defaults)
                return
            }
            stock = ShelfStock(total: total, books: Array(books.prefix(rows)), docs: nil)
        case .unsupported:
            return
        }
        let id = stockId(surface: surface, shelf: shelf)
        shelfStore.store(.found(stock), for: id, rule: shelfRule(forId: id), defaults: defaults)
    }

    /// A shelf served from the KEPT stock, without asking anyone.
    ///
    /// Only where the stock carries the popularity the row is ordered by:
    /// archive.org states `downloads` per entry, so the same order comes out
    /// locally that came from the server before. The Gutenberg dump does not
    /// state it (measured), so its order comes from the gathered ranking;
    /// until that is whole this returns nil for its shelves, which ask the
    /// service, rather than inventing an order.
    ///
    /// The daily mixture runs over the WHOLE stock, as it did over the whole
    /// holding: the same rotation, the same salt per shelf, so neighbouring
    /// shelves still do not begin with the same tiles.
    static func localShelf(surface: String, shelf: String, rows: Int,
                           stock: CatalogStock, index: CatalogStockIndex? = nil,
                           on date: Date = Date()) -> Answer? {
        // Gutenberg's entries leave here as documents with `gut:<number>`, and
        // `remember(popular:)` makes them Gutenberg titles that resolve their
        // sound when opened.
        localShelf(terms: CatalogGenreAxis.subjects(forShelf: shelf),
                   shelf: shelf, rows: rows, stock: stock, index: index, on: date)
    }

    /// The one body behind both axes. Whoever adds a third surface passes
    /// its terms and gets the same rules, instead of a third copy.
    static func localShelf(terms: [String], shelf: String, rows: Int,
                           stock: CatalogStock, index: CatalogStockIndex? = nil,
                           on date: Date = Date()) -> Answer? {
        guard !terms.isEmpty else { return nil }
        // With an index the shelf is a union of buckets; without one the
        // whole stock is scanned, which is the same answer at a cost the
        // index exists to avoid.
        let matching: [CatalogStockEntry]
        if let index {
            matching = index.matching(terms: terms).map { stock.entries[$0] }
        } else {
            matching = stock.entries.filter {
                CatalogStockRules.belongs($0, toShelfTerms: terms)
            }
        }
        // Gutenberg's music works stand in the classical area, never on a
        // shelf of the audiobooks.
        let shelved = matching.filter { $0.music != true }
        // A PARTIAL ranking would order the shelf by what happened to be
        // fetched, so the gathered popularity only counts once it is whole.
        let gathered = stock.popularityComplete == true
        guard !shelved.isEmpty,
              shelved.contains(where: { $0.downloads != nil }) || gathered else {
            return nil
        }
        let ordered = shelved.sorted { (stock.downloads(of: $0) ?? 0) > (stock.downloads(of: $1) ?? 0) }
        let page = CatalogRotation.page(total: ordered.count, rowSize: rows, on: date,
                                        salt: CatalogRotation.salt(forShelf: shelf))
        let start = min((page - 1) * rows, max(ordered.count - 1, 0))
        let slice = Array(ordered[start...].prefix(rows))
        let docs = slice.map {
            ArchivePopularDoc(identifier: $0.id,
                              title: ArchiveStringList([$0.title]),
                              creator: $0.creator.map { ArchiveStringList([$0]) },
                              downloads: $0.downloads,
                              runtime: nil,
                              licenseurl: $0.licenseurl,
                              year: $0.year.map { ArchiveStringList([$0]) },
                              subject: ArchiveStringList($0.subjects))
        }
        // The count of what the shelf can show: without the music works.
        return .archive(docs: docs, total: shelved.count)
    }

    /// The browse-everything answer: the WHOLE kept stock, popularity
    /// order, daily rotation with its OWN salt (its own slot and start,
    /// never a twin of the Popular row; the shared-slot class once let one
    /// row overwrite the other's day). No term filter on purpose: this is
    /// the one place a subject-less title is reachable.
    static func localBrowse(rows: Int, stock: CatalogStock, source: CatalogSource,
                            on date: Date = Date()) -> Answer? {
        guard !stock.entries.isEmpty else { return nil }
        // The browse gate first, the order second: the total the row shows
        // is the FILTERED count, honestly.
        let ordered = stock.entries
            .filter { CatalogStockRules.browseEligible($0, source: source) }
            .sorted {
                (stock.downloads(of: $0) ?? 0) > (stock.downloads(of: $1) ?? 0)
            }
        guard !ordered.isEmpty else { return nil }
        let page = CatalogRotation.page(total: ordered.count, rowSize: rows, on: date,
                                        salt: CatalogRotation.salt(forShelf: CatalogGenreAxis.browseAllKey))
        let start = min((page - 1) * rows, max(ordered.count - 1, 0))
        let slice = Array(ordered[start...].prefix(rows))
        let docs = slice.map {
            ArchivePopularDoc(identifier: $0.id,
                              title: ArchiveStringList([$0.title]),
                              creator: $0.creator.map { ArchiveStringList([$0]) },
                              downloads: $0.downloads,
                              runtime: nil,
                              licenseurl: $0.licenseurl,
                              year: $0.year.map { ArchiveStringList([$0]) },
                              subject: ArchiveStringList($0.subjects))
        }
        return .archive(docs: docs, total: ordered.count)
    }

    /// A music shelf from the kept stock. Same construction as
    /// `localShelf`, only the axis differs: the music surfaces cut along
    /// `musicSubjects`, the book surfaces along `subjects`.
    static func localMusicShelf(shelf: String, rows: Int, stock: CatalogStock,
                                index: CatalogStockIndex? = nil,
                                on date: Date = Date()) -> Answer? {
        localShelf(terms: CatalogGenreAxis.musicSubjects(forShelf: shelf),
                   shelf: shelf, rows: rows, stock: stock, index: index, on: date)
    }

    /// The stored day as an ANSWER, so a warm visit and a cold one hand the
    /// same shape to the surface.
    static func answer(from stock: ShelfStock?, source: CatalogSource) -> Answer {
        source == .gutenberg
            ? .gutenberg(books: stock?.books ?? [], total: stock?.total)
            : .archive(docs: stock?.docs ?? [], total: stock?.total)
    }

    /// Where a preview's answer came from: the kept stock (or nothing to
    /// ask without one), the day store, or a question on the network. A
    /// page's pass names the count of each, so a pass that asks the network
    /// can be told from one that only redraws.
    enum Way: String, Sendable, CaseIterable {
        case stock, day, network

        /// The counts of a pass, every way named, zero included.
        static func tally(_ ways: [Way]) -> String {
            allCases.map { way in "\(way.rawValue)=\(ways.filter { $0 == way }.count)" }.joined(separator: " ")
        }
    }

    /// The shelves whose last ask failed, for this session: such a shelf is
    /// asked again only after `gap`, or when the person asks for it, and a
    /// Gutenberg shelf then only for the topics that failed. A question that
    /// reached no host (no network, a resting host) leaves no gap.
    nonisolated final class FailedShelves: Sendable {
        static let session = FailedShelves()
        /// How long a shelf that failed waits before it is asked again.
        static let gap: TimeInterval = 300
        /// What a failed ask left: the topics that answered, the shelf they
        /// make, nil when they make none, and the failure.
        struct Left: Sendable {
            var topics: [String: TopicAnswer] = [:]
            var answer: Answer?
            var failure: any Error
            var at = Date()
        }

        private let now: @Sendable () -> Date
        private let held = Mutex<[String: Left]>([:])

        init(now: @escaping @Sendable () -> Date = { Date() }) { self.now = now }

        /// What the last failed ask of today left, and whether it still waits.
        func left(_ id: String) -> (left: Left, waits: Bool)? {
            let now = now()
            guard let left = held.withLock({ $0[id] }),
                  CatalogRotation.dayIndex(on: left.at) == CatalogRotation.dayIndex(on: now) else { return nil }
            // A clock set back waits no longer than the gap.
            return (left, abs(now.timeIntervalSince(left.at)) < Self.gap)
        }

        func note(_ left: Left, for id: String) {
            guard !left.failure.isCancellation, !left.failure.endedUnasked,
                  (left.failure as? URLError)?.code != .notConnectedToInternet else { return }
            var left = left
            left.at = now()
            held.withLock { $0[id] = left }
        }

        func forget(_ id: String) { held.withLock { $0[id] = nil } }
    }

    /// The OVERVIEW's shelf preview. Same query as the full page, plus the
    /// day store. A throw propagates and stores NOTHING, so a bad minute
    /// cannot freeze the page for the rest of the day.
    static func preview(source: CatalogSource, shelf: String, languages: [String],
                        rows: Int, storedDay: [String: ShelfStock?] = [:],
                        keptStock: CatalogStock? = nil,
                        keptIndex: CatalogStockIndex? = nil,
                        dayStore: UserDefaults = AppStorageKeys.store,
                        failed: FailedShelves? = nil, asksAgain: Bool = false,
                        askTopic: @escaping TopicAsk = gutendex,
                        ask: ArchiveAsk = { try await ArchiveOrgClient.popularAtWithTotal(query: $0, rows: $1, page: $2) }) async throws -> (answer: Answer, way: Way) {
        // The kept stock answers first: it holds what the query would fetch
        // and orders it by the same popularity. No network at all.
        if shelf == CatalogGenreAxis.browseAllKey {
            // Browse lives on the STOCK alone; without one the row simply
            // waits for the first fetch (no service query spans it).
            guard let keptStock,
                  let local = localBrowse(rows: rows, stock: keptStock, source: source) else {
                return (.archive(docs: [], total: nil), .stock)
            }
            return (local, .stock)
        }
        if let keptStock,
           let local = localShelf(surface: source.rawValue, shelf: shelf,
                                  rows: rows, stock: keptStock, index: keptIndex) {
            return (local, .stock)
        }
        if let stored = storedDay[shelf] { return (answer(from: stored, source: source), .day) }
        let id = stockId(surface: source.rawValue, shelf: shelf)
        let before = failed?.left(id)
        if let before, before.waits, !asksAgain {
            guard let answer = before.left.answer else { throw before.left.failure }
            return (answer, .day)
        }
        if source == .gutenberg {
            let page = await topicsPage(terms: CatalogGenreAxis.subjects(forShelf: shelf), page: 1, known: before?.left.topics ?? [:],
                                        keptStock: keptStock, keptIndex: keptIndex, askTopic: askTopic)
            if let failure = page.failure {
                failed?.note(.init(topics: page.topics, answer: page.answer, failure: failure), for: id)
                guard let answer = page.answer else { throw failure }
                return (answer, .network)
            }
            failed?.forget(id)
            let answer = page.answer ?? .unsupported
            // Only every topic together is the answer of the day.
            remember(answer, surface: source.rawValue, shelf: shelf, rows: rows, defaults: dayStore)
            return (answer, .network)
        }
        do {
            let answer = try await page(source: source, shelf: shelf,
                                        languages: languages, rows: rows, ask: ask)
            failed?.forget(id)
            remember(answer, surface: source.rawValue, shelf: shelf, rows: rows, defaults: dayStore)
            return (answer, .network)
        } catch {
            failed?.note(.init(failure: error), for: id)
            throw error
        }
    }

    /// A DECADE shelf through the day store. Its query is fully determined by
    /// the base query and the decade in the id, so the fingerprint needs no
    /// term list.
    static func decadePreview(source: CatalogSource, decade: String, rows: Int,
                              storedDay: [String: ShelfStock?] = [:]) async throws -> (answer: Answer, way: Way) {
        if let stored = storedDay[decade] {
            return (.archive(docs: stored?.docs ?? [], total: stored?.total), .day)
        }
        let answer = try await decadePage(source: source, decade: decade, rows: rows)
        remember(answer, surface: source.rawValue, shelf: decade, rows: rows)
        return (answer, .network)
    }

    /// The POPULAR row of a music area, through the same day store. The
    /// shellac surface asks it once per area, so a visit is ten queries in
    /// series; stored, it is ten per day.
    /// `slot` separates two rows that ask the SAME area on different pages.
    /// Without it the tab row and the row on the area page would overwrite
    /// each other's day, and one of them would show the other's excerpt.
    static func areaPopular(area: ArchiveMusicArea, rows: Int, page: CatalogPage,
                            slot: String = popularShelf,
                            storedDay: [String: ShelfStock?] = [:]) async throws -> [ArchivePopularDoc] {
        if let stored = storedDay[slot] { return stored?.docs ?? [] }
        let docs = try await ArchiveOrgClient.popularMusic(area: area, rows: rows, page: page)
        remember(.archive(docs: docs, total: nil), surface: area.key, shelf: slot, rows: rows)
        return docs
    }

    /// The shelf name under which an area's popular row is filed. It is not a
    /// genre, so it carries no terms; its fingerprint is the area query
    /// alone, and that is exactly what decides its content.
    static let popularShelf = "popular"

    /// The music surfaces' shelf query. It lived in the view and therefore
    /// had neither the day store nor the cap; here it shares both, and the
    /// term list stays where every other shelf query takes it from.
    static func musicPage(area: ArchiveMusicArea, shelf: String, rows: Int,
                          storedDay: [String: ShelfStock?] = [:],
                          keptStock: CatalogStock? = nil,
                          keptIndex: CatalogStockIndex? = nil,
                          dayStore: UserDefaults = AppStorageKeys.store,
                          ask: ArchiveAsk = { try await ArchiveOrgClient.popularAtWithTotal(query: $0, rows: $1, page: $2) }) async throws -> Answer {
        // The kept stock answers first, exactly as on the book surfaces.
        // archive.org states `downloads` throughout, so the order is the
        // same one the server produced.
        if let keptStock,
           let local = localMusicShelf(shelf: shelf, rows: rows, stock: keptStock,
                                       index: keptIndex) {
            return local
        }
        if let stored = storedDay[shelf] {
            return .archive(docs: stored?.docs ?? [], total: stored?.total)
        }
        let terms = CatalogGenreAxis.musicSubjects(forShelf: shelf)
        guard !terms.isEmpty else { return .unsupported }
        // No cap on the term list: `subject:` matches exactly, so a longer OR
        // is simply more stock (measured: a factor of nine for 0,05 s).
        let clause = terms.map { "subject:\"\($0)\"" }.joined(separator: " OR ")
        let hit = try await ask("\(area.query) AND (\(clause))", rows, 1)
        let answer = Answer.archive(docs: hit.docs, total: hit.total)
        remember(answer, surface: area.key, shelf: shelf, rows: rows, defaults: dayStore)
        return answer
    }

    /// A DECADE shelf. It asks the `year` field as a range instead of
    /// or-joining eleven subject spellings. More exact, shorter, and it also
    /// catches the entries that carry the year only in the year field.
    static func decadePage(source: CatalogSource, decade: String,
                           rows: Int, page: Int = 1) async throws -> Answer {
        guard let base = ArchiveOrgClient.archiveBaseQuery(for: source),
              let start = Int(decade.dropLast()) else { return .unsupported }
        let hit = try await ArchiveOrgClient.popularWithTotal(
            query: "\(base) AND year:[\(start) TO \(start + 9)]", rows: rows, page: page)
        return .archive(docs: hit.docs, total: hit.total)
    }

    /// Which page a shelf's PREVIEW shows. The preview only. Whoever opens
    /// the full page starts from the front.
    static func shelfPage(shelf: String, rows: Int, on date: Date = Date()) -> Int {
        CatalogRotation.dayPage(ask: shelfAsk(shelf: shelf, on: date), remembered: nil, rows: rows)
    }

    /// What a shelf's preview hands its query: 600 as the measured fallback
    /// of the window, the day, and the shelf's own salt.
    static func shelfAsk(shelf: String, on date: Date = Date()) -> CatalogRotation.Ask {
        CatalogRotation.Ask(fixedTotal: 600, day: date, salt: CatalogRotation.salt(forShelf: shelf))
    }

    /// `keptStock`/`keptIndex`: the day's decoded stock and its index, handed
    /// in by the caller that holds them. This layer reaches no view model;
    /// the source watch builds it with Foundation alone.
    static func page(source: CatalogSource, shelf: String, languages: [String],
                     rows: Int, page: Int = 1,
                     keptStock: CatalogStock? = nil,
                     keptIndex: CatalogStockIndex? = nil,
                     askTopic: @escaping TopicAsk = gutendex,
                     ask: ArchiveAsk = { try await ArchiveOrgClient.popularAtWithTotal(query: $0, rows: $1, page: $2) }) async throws -> Answer {
        // A decade shelf runs through the same ONE door as a genre shelf,
        // otherwise its chevron would lead to an empty page.
        if CatalogGenreAxis.decadeShelves.contains(where: { $0.key == shelf }) {
            return try await decadePage(source: source, decade: shelf, rows: rows, page: page)
        }
        // The browse-everything FULL page: plain consecutive slices of the
        // popularity order (the daily rotation belongs to the row preview;
        // an endless page rotating under the reader would repeat itself).
        if shelf == CatalogGenreAxis.browseAllKey {
            // The caller hands the decoded stock in: this runs once per
            // page of an endless list, and a decode per page was the
            // switch cost in miniature.
            guard let stock = keptStock, !stock.entries.isEmpty else { return .archive(docs: [], total: nil) }
            // Same browse gate as the row preview; the page total is the
            // filtered count.
            let ordered = stock.entries
                .filter { CatalogStockRules.browseEligible($0, source: source) }
                .sorted {
                    (stock.downloads(of: $0) ?? 0) > (stock.downloads(of: $1) ?? 0)
                }
            let start = (page - 1) * rows
            guard start < ordered.count else { return .archive(docs: [], total: ordered.count) }
            let docs = ordered[start...].prefix(rows).map {
                ArchivePopularDoc(identifier: $0.id,
                                  title: ArchiveStringList([$0.title]),
                                  creator: $0.creator.map { ArchiveStringList([$0]) },
                                  downloads: $0.downloads,
                                  runtime: nil,
                                  licenseurl: $0.licenseurl,
                                  year: $0.year.map { ArchiveStringList([$0]) },
                                  subject: ArchiveStringList($0.subjects))
            }
            return .archive(docs: Array(docs), total: ordered.count)
        }
        let terms = CatalogGenreAxis.subjects(forShelf: shelf)
        guard !terms.isEmpty else { return .unsupported }
        switch source {
        case .librivox, .archiveBooks, .oldTimeRadio:
            guard let base = ArchiveOrgClient.archiveBaseQuery(for: source) else { return .unsupported }
            // No cap on the term list: `subject:` matches exactly, so a
            // longer OR is simply more stock here. The cap belongs to
            // Jamendo's fuzzy `fuzzytags`, not here. Measured, it costs a
            // factor of nine in stock at the same response time.
            let clause = terms.map { "subject:\"\($0)\"" }.joined(separator: " OR ")
            // The preview reaches into a DIFFERENT place of the stock per
            // shelf. Otherwise two shelves that share a title begin with the
            // same tile.
            // The preview rotates per query, from the number the shelf's last
            // answer named; a deeper page is the page asked.
            let hit = try await ask("\(base) AND (\(clause))", rows,
                                    page == 1 ? .rotating(shelfAsk(shelf: shelf)) : .page(page))
            return .archive(docs: hit.docs, total: hit.total)
        case .gutenberg:
            let found = await topicsPage(terms: terms, page: page, keptStock: keptStock, keptIndex: keptIndex, askTopic: askTopic)
            guard let answer = found.answer else { throw found.failure ?? URLError(.cannotLoadFromNetwork) }
            // The next page begins behind this one, so the books of a topic
            // that failed would never come: the page is asked again.
            if let failure = found.failure {
                guard !failure.isCancellation, case .gutenberg(let books, _) = answer else { throw failure }
                throw PartialPage(books: books, cause: failure)
            }
            return answer
        default:
            return .unsupported
        }
    }

    /// One page of a Gutenberg shelf over its topics, with the first failure
    /// of one; `answer` is nil when no topic brought a book and one failed.
    /// `known`: topics that answered before and are not asked again.
    private static func topicsPage(terms: [String], page: Int, known: [String: TopicAnswer] = [:],
                                   keptStock: CatalogStock?, keptIndex: CatalogStockIndex?,
                                   askTopic: @escaping TopicAsk) async -> (answer: Answer?, topics: [String: TopicAnswer], failure: (any Error)?) {
        guard !terms.isEmpty else { return (.unsupported, [:], nil) }
        // gutendex takes ONE topic per request, so this asks the three
        // richest terms instead of the alphabetically first ones. They
        // run CONCURRENTLY, because sequentially each term cost a full
        // 30 s cold. Three at once therefore cost as much as one, and the
        // cap no longer has to be weighed against reach.
        let topics = Array(terms.prefix(3))
        let results = await withTaskGroup(
            of: (String, Result<TopicAnswer, Error>).self) { group in
            for topic in topics where known[topic] == nil {
                group.addTask {
                    // Shelves show EVERY language (`gutendex`): no path
                    // may empty for language reasons what the stock path
                    // shows.
                    do {
                        // The answer goes into a `let` before the tuple (`ToolSourceFormFenceTests`).
                        let answer = try await askTopic(topic, page)
                        return (topic, .success(answer))
                    } catch {
                        return (topic, .failure(error))
                    }
                }
            }
            var out: [(String, Result<TopicAnswer, Error>)] = []
            for await result in group { out.append(result) }
            return out
        }
        var answered = known
        var firstFailure: (any Error)?
        for (topic, result) in results {
            switch result {
            case .success(let hit): answered[topic] = hit
            case .failure(let error):
                if firstFailure == nil { firstFailure = error }
                if !error.isCancellation {
                    Logger.library.error("FREECAT gutenberg topic FAILED beside \(topics.count - 1) others: \(FailureReason.of(error), privacy: .public)")
                }
            }
        }
        // One topic with books carries the shelf. Without a book and with a
        // failure the shelf fails, and then with its REAL cause: an empty
        // answer beside it says nothing about the topic that failed.
        let hits = topics.compactMap { answered[$0] }
        if firstFailure != nil, hits.allSatisfy({ $0.books.isEmpty }) { return (nil, answered, firstFailure) }
        var seen = Set<Int>()
        var books: [GutenbergClient.Book] = []
        for hit in hits where !hit.books.isEmpty {
            for book in hit.books where seen.insert(book.id).inserted { books.append(book) }
        }
        // Every shelf carries a number: the honest one is the STOCK's
        // matching count, without the music works the shelf leaves out
        // (`localShelf`). Without a kept stock the old rule holds (exactly
        // ONE topic, else no number: a sum over overlapping topics would be
        // invented). Stock and index come from the caller: a count over the
        // stock is a bucket union, and no decode per page.
        let total: Int? = if let keptStock, let keptIndex {
            keptIndex.matching(terms: terms).count(where: { keptStock.entries[$0].music != true })
        } else {
            topics.count == 1 ? hits.first?.total : nil
        }
        return (.gutenberg(books: books, total: total), answered, firstFailure)
    }
}

nonisolated enum ArchiveOrgClient {
    /// The shapes and decoders live with the pure layer (`FreeCatalogDecoders`);
    /// the names stay here for the callers.
    typealias MetadataResponse = ArchiveDecoder.MetadataResponse

    nonisolated static func decodePopular(_ data: Data) throws -> [ArchivePopularDoc] {
        try ArchiveDecoder.decodePopular(data)
    }

    nonisolated static func decodeTotal(_ data: Data) throws -> Int? {
        try ArchiveDecoder.decodeTotal(data)
    }


    /// One page of a popularity query, for the ladders below; the app's
    /// answer is `network`, a witness hands in its own.
    typealias PopularAsk = @Sendable (_ query: String, _ rows: Int, _ page: CatalogPage) async throws -> [ArchivePopularDoc]
    static let network: PopularAsk = { try await popularAt(query: $0, rows: $1, page: $2) }

    /// Most-downloaded LibriVox items (the keyless popularity source).
    /// Language filters SERVER-side (ISO-639-3 clause); an empty
    /// language result falls back to unfiltered (rule unchanged).
    static func popularLibriVox(rows: Int, languageCodes: [String] = [], page: CatalogPage = 1,
                                fetch: PopularAsk = network) async throws -> [ArchivePopularDoc] {
        if let clause = FreeCatalog.archiveLanguageClause(codes: languageCodes) {
            let filtered = try await fetch("collection:librivoxaudio AND \(clause)", rows, page)
            if !filtered.isEmpty { return filtered }
            // Fallback only on the FIRST page. Deeper pages legitimately end.
            guard page.stated == 1 else { return [] }
        }
        return try await fetch("collection:librivoxaudio AND mediatype:(audio)", rows, page)
    }

    /// One page of a popularity query. A rotating one works its page of the
    /// day out per query: the window from the number the query's last answer
    /// named (`CatalogRotation.total`, kept in the memo under `rotation|`),
    /// else from the measured number of its row; a page of the day that came
    /// back empty from a successful answer asks page 1 once
    /// (`CatalogRotation.retriesFirst`); only an answer that named its number
    /// is kept (`CatalogRotation.remembers`). A kept number stays when the
    /// cover cache is cleared (`Artwork.clearCache` leaves the memo); it
    /// leaves only under the memo's ceiling, oldest first, and the fixed
    /// number counts again until the next answer names one.
    static func popularAt(query: String, rows: Int, page: CatalogPage) async throws -> [ArchivePopularDoc] {
        try await popularAtWithTotal(query: query, rows: rows, page: page).docs
    }

    /// `popularAt` with the number the answer named, for a shelf heading.
    /// `memory` keeps the named number and `one` asks one page; a witness
    /// hands in its own.
    static func popularAtWithTotal(query: String, rows: Int, page: CatalogPage,
                                   memory: UserDefaults = AppStorageKeys.store,
                                   one: (_ query: String, _ rows: Int, _ page: Int) async throws
                                       -> (docs: [ArchivePopularDoc], total: Int?) = { try await popularWithTotal(query: $0, rows: $1, page: $2) })
        async throws -> (docs: [ArchivePopularDoc], total: Int?) {
        guard let ask = page.rotation else { return try await one(query, rows, page.stated) }
        let key = "rotation|" + query
        var kept: Int?
        if case .found(let text) = Artwork.Memo.remembered(key, defaults: memory) { kept = Double(text).flatMap(WholeNumber.of) }
        let day = CatalogRotation.dayPage(ask: ask, remembered: kept, rows: rows)
        func keep(_ named: Int?) {
            guard CatalogRotation.remembers(succeeded: true, total: named), let named else { return }
            Artwork.Memo.remember(key, value: String(named), until: nil, defaults: memory)
        }
        var answer = try await one(query, rows, day)
        keep(answer.total)
        if CatalogRotation.retriesFirst(page: day, received: answer.docs.count) {
            answer = try await one(query, rows, 1)
            keep(answer.total)
        }
        return answer
    }

    /// Popularity PER LANGUAGE, then interleaved. One combined
    /// query ranks by absolute download counts, where English buries every
    /// minority language. The measured effect behind "the row only ever
    /// shows English". Queries run concurrently; a failing language drops
    /// out instead of taking the row down with it. `whole`, for a list read
    /// page by page: the next page begins behind this one, so the ranks of a
    /// language that failed would never come; the page fails and is asked again.
    static func popularLibriVoxByLanguage(rowsPerLanguage: Int, languageCodes: [String],
                                          limit: Int, page: CatalogPage = 1, whole: Bool = false,
                                          fetch: @escaping PopularAsk = network) async throws -> [ArchivePopularDoc] {
        let codes = languageCodes.isEmpty ? [""] : languageCodes
        // Per-language errors are collected: if EVERY language fails, that
        // is a row FAILURE and throws instead of collapsing to an empty row
        // with neither content nor error line. A partial failure stays
        // best-effort. The surviving languages fill the row.
        let results: [(Int, Result<[ArchivePopularDoc], Error>)] =
            await withTaskGroup(of: (Int, Result<[ArchivePopularDoc], Error>).self) { group in
                for (index, code) in codes.enumerated() {
                    group.addTask {
                        do {
                            // The answer goes into a `let` before the tuple (`ToolSourceFormFenceTests`).
                            let docs = try await popularLibriVox(
                                rows: rowsPerLanguage,
                                languageCodes: code.isEmpty ? [] : [code], page: page, fetch: fetch)
                            return (index, .success(docs))
                        } catch { return (index, .failure(error)) }
                    }
                }
                var all: [(Int, Result<[ArchivePopularDoc], Error>)] = []
                for await entry in group { all.append(entry) }
                return all
            }
        let byIndex = Dictionary(uniqueKeysWithValues: results)
        let failures = results.compactMap { if case .failure(let e) = $0.1 { e } else { nil } }
        for (index, result) in results {
            guard case .failure(let error) = result, !error.isCancellation else { continue }
            Logger.library.error("FREECAT librivox language=\(codes[index], privacy: .public) FAILED: \(FailureReason.of(error), privacy: .public)")
        }
        if let first = failures.first, whole || failures.count == codes.count { throw first }
        let lists = codes.indices.map { (try? byIndex[$0]?.get()) ?? [] }
        let mixed = FreeCatalog.interleaveByLanguage(lists, limit: limit) { $0.identifier ?? "" }
        // A language preference may ORDER a collection, it may not make it
        // disappear: a German-only device saw this row empty, because the
        // stock is overwhelmingly English. So when the chosen languages
        // carry nothing, the row falls back to the unfiltered popularity
        // instead of standing empty (same decision as for the shelves).
        guard mixed.isEmpty, !languageCodes.isEmpty else { return mixed }
        // On a deeper page empty means the end, once the chosen languages
        // carry a title at all; the fallback goes on only where they never did.
        if page.stated > 1, let clause = FreeCatalog.archiveLanguageClause(codes: languageCodes) {
            if let first = failures.first { throw first }
            let carried = try await fetch("collection:librivoxaudio AND \(clause)", 1, 1)
            if !carried.isEmpty { return [] }
        }
        return try await popularLibriVox(rows: rowsPerLanguage, languageCodes: [], page: page, fetch: fetch)
    }

    /// Old Time Radio. The curated radio-play collection, but ONLY
    /// items with a stated licence (measured: about a quarter of them). We do not suggest anything whose rights
    /// situation is unknown, and "no statement" is not "free".
    /// The DISPLAY path carries no licence filter: what lies there publicly
    /// is shown and streamed, and an entry without a statement visibly
    /// carries the note about its unclear rights situation. Never nothing at
    /// all, never a claim. Filtering happens only where a COPY comes into
    /// being. See `mayDownload`.
    static let oldTimeRadioQuery = "collection:oldtimeradio"

    static func popularOldTimeRadio(rows: Int, page: CatalogPage = 1) async throws -> [ArchivePopularDoc] {
        try await popularAt(query: oldTimeRadioQuery, rows: rows, page: page)
    }

    /// Audiobooks in `audio_bookspoetry` OUTSIDE LibriVox.
    /// The triple filter is not a quality guard but the CORRECT QUERY. The
    /// same class as LibriVox new-arrivals and the genre-less charts:
    /// `mediatype:(audio)` (without it the collection returns TEXT items.
    /// Plato's "Republic" as EPUB, measured), a stated licence (we suggest
    /// nothing whose rights are unknown), and the language.
    ///
    /// The one duplicate: user-made compilations of
    /// LibriVox recordings slip through `NOT collection:librivoxaudio`. The
    /// identifier/creator carries "librivox", so it is excluded here rather
    /// than showing the same content twice.
    /// The language fallback is a SESSION state, not a page property: a
    /// first-page-only guard ends the 4,257-item trove after ~20 titles for
    /// German users, because page 2 queries WITH the filter again, gets
    /// nothing and reads as reachedEnd. The pager passes the returned
    /// `unfiltered` back in, so deeper pages keep browsing the unfiltered
    /// corpus once the fallback happened (one truth, held by the caller).
    /// `fetch` is injectable so the decision chain is unit-testable.
    /// The base query of a source lives in exactly ONE place.
    /// The shelf pages used to REBUILD it and thereby lost three decided
    /// points at once. The LibriVox de-duplication (1.098 of 1.602 hits were
    /// duplicates), the licence clause (178 titles without any rights
    /// statement) and, through `isCuratedArchiveDoc`, the MacLean denylist.
    /// A shelf appends its subject clause to THIS string; it never writes its
    /// own.
    /// `.librivox` is in here too, with the SAME query the popular row falls
    /// back to (`popularLibriVox`), so shelf, chevron and full page count one
    /// stock. No licence clause: LibriVox is public domain by source, and the
    /// popular row carries none either. One here would shrink the shelves.
    static func archiveBaseQuery(for source: CatalogSource) -> String? {
        switch source {
        case .librivox:
            "collection:librivoxaudio AND mediatype:(audio)"
        case .archiveBooks:
            "collection:audio_bookspoetry AND NOT collection:librivoxaudio"
                + " AND mediatype:(audio)"
        case .oldTimeRadio:
            oldTimeRadioQuery + " AND mediatype:(audio)"
        default:
            nil
        }
    }

    /// The source whose switch a search at archive.org hangs on: LibriVox for
    /// its own collection, which archive.org only serves, otherwise the
    /// Internet Archive.
    static func source(ofQuery query: String) -> ExternalSource {
        query.hasPrefix("collection:librivoxaudio") ? ExternalSources.librivox : ExternalSources.internetArchive
    }

    static func audiobooksOutsideLibriVox(
        rows: Int, languageCodes: [String], page: CatalogPage = 1, unfiltered: Bool = false,
        fetch: (String, Int, CatalogPage) async throws -> [ArchivePopularDoc] = { try await popularAt(query: $0, rows: $1, page: $2) }
    ) async throws -> (docs: [ArchivePopularDoc], unfiltered: Bool) {
        let base = archiveBaseQuery(for: .archiveBooks)!
        // Without dropping the NOT clause this row is empty for German
        // users: every German audiobook in the collection is a LibriVox title
        // (measured: (deu OR ger) with the clause ⇒ 0, without ⇒ 844).
        if !unfiltered, let language = FreeCatalog.archiveLanguageClause(codes: languageCodes) {
            // Decide on what SURVIVES, not on the raw answer: a page whose
            // hits are all uncurated returned empty while claiming the
            // language query had carried, so the unfiltered fallback below
            // never ran and the row stood empty on a German-only device.
            let filtered = try await fetch(base + " AND \(language)", rows, page)
                .filter { FreeCatalog.isCuratedArchiveDoc($0) }
            if !filtered.isEmpty { return (filtered, false) }
            // Filtered mode with stock on deeper pages legitimately ends.
            guard page.stated == 1 else { return ([], false) }
        }
        let docs = try await fetch(base, rows, page)
        return (docs.filter { FreeCatalog.isCuratedArchiveDoc($0) }, true)
    }

    /// Popular free classical recordings. Same client, one component.
    /// Netlabels/78s/classical all ride this ONE query path. The area
    /// carries its own `q` (ArchiveMusicCatalog), the client stays generic.
    static func popularMusic(area: ArchiveMusicArea, rows: Int, page: CatalogPage = 1) async throws -> [ArchivePopularDoc] {
        try await popularAt(query: area.query, rows: rows, page: page)
    }

    static func popularArchiveMusic(query: String, rows: Int, page: Int = 1) async throws -> [ArchivePopularDoc] {
        try await popular(query: query, rows: rows, page: page)
    }

    /// Shared advancedsearch (downloads sort). One mechanism for both rows.
    /// `sort` defaults to the popularity ranking; the shuffle gesture passes
    /// "random" (measured: the value works, but archive.org caches it
    /// for a few minutes. The caller varies the PAGE as well).
    /// One page of a query PLUS the stock behind it. `popular` keeps its name
    /// and simply drops the number. One request, one truth, no second query
    /// path that could drift.
    static func popular(query: String, rows: Int, page: Int = 1,
                        sort: String = popularitySort) async throws -> [ArchivePopularDoc] {
        try await popularWithTotal(query: query, rows: rows, page: page, sort: sort).docs
    }

    /// The order of the rows and shelves: the most downloaded first.
    static let popularitySort = "downloads desc"

    static func popularWithTotal(query: String, rows: Int, page: Int = 1,
                                 sort: String = popularitySort,
                                 index: CatalogIndexShelfReader = .shared) async throws
        -> (docs: [ArchivePopularDoc], total: Int?) {
        // The index of Mär Sync answers a row's question when it carries
        // the source; only in the popularity order, which is its order.
        if sort == ArchiveOrgClient.popularitySort,
           let indexed = await index.answer(query: query, rows: rows, page: page) {
            return (indexed.docs, indexed.total)
        }
        var comp = URLComponents(string: "https://archive.org/advancedsearch.php")!
        comp.setQuery([
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "fl[]", value: "identifier"),
            URLQueryItem(name: "fl[]", value: "title"),
            URLQueryItem(name: "fl[]", value: "creator"),
            URLQueryItem(name: "fl[]", value: "downloads"),
            // The licence rides along so the row can SHOW it.
            URLQueryItem(name: "fl[]", value: "licenseurl"),
            // The card's time line (present for most items).
            URLQueryItem(name: "fl[]", value: "runtime"),
            // The recording year is the ONLY hint the user gets for
            // items whose rights status the source does not state (georgeblood
            // carries no licenceurl at all). Present for about a third of them.
            // Measured, not assumed.
            URLQueryItem(name: "fl[]", value: "year"),
            // Subjects ride along so the genre axis has material for
            // the archive.org rows too (they were never requested before).
            URLQueryItem(name: "fl[]", value: "subject"),
            // The collections decide the item's form (work in parts or album
            // of tracks). Requested here, in the one place every archive.org
            // row, shelf and search goes through. So an item carries its form
            // no matter which surface found it.
            URLQueryItem(name: "fl[]", value: "collection"),
            URLQueryItem(name: "sort[]", value: sort),
            URLQueryItem(name: "rows", value: String(rows)),
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "output", value: "json"),
        ])
        guard let url = comp.url else { return ([], nil) }
        // The host's rest after a refusal is kept by the courtesy gate that
        // every way to archive.org passes, this one included.
        // At most four at once, the limit of every host (`HostCourtesyRule`).
        let still = ExternalSources.still(source(ofQuery: query))
        let (data, response) = try await RequestRetryPolicy.fetch(URLRequest(url: url), still: still)
        // Shared artifact filter for BOTH rows (books + classical).
        // Dropped docs are logged upstream via the count difference.
        do {
            let docs = try decodePopular(data).filter {
                !FreeCatalog.isArtifactDoc(identifier: $0.identifier, title: $0.title?.joined)
            }
            return (docs, try? decodeTotal(data))
        } catch let refusal as ArchiveDecoder.SearchRefusal {
            Logger.library.error("ARCHIVE search refused: \(refusal.message, privacy: .public)")
            throw refusal
        } catch {
            // A decode failure stays TELLABLE from transport: archive.org
            // can answer 200 with an HTML challenge. Status and the first
            // bytes ride along (no URLs, so nothing to mask).
            let status = response?.statusCode
            let prefix = String(decoding: data.prefix(80), as: UTF8.self)
            throw FreeCatalog.CatalogDecodeError(status: status, answerPrefix: prefix)
        }
    }

    /// The metadata WITHOUT the file list, over the sub-path archive.org
    /// serves for it: 8,3 kB instead of 1,36 MB (measured. 99 % of the full
    /// answer is the file list, for one OTR bundle 3.966 entries with
    /// checksums plus 66 user reviews).
    ///
    /// Only ONE caller needs this shape: the quick head of the catalogue
    /// page, which wants title, creator and description. Everything else
    /// needs the files, and for those the full
    /// answer IS the point. This is not a cheaper version of that call, it
    /// is a different question.
    static func metadataOnly(identifier: String) async throws -> MetadataResponse.Meta? {
        // A kept answer waits nothing. Otherwise a tile stays a moment
        // before the flight starts (`TileDwell`); a tile that left ends as
        // a cancellation, which no holdback counts.
        if let kept = await metadataOnlyFlights.kept(for: identifier) { return kept }
        guard await TileDwell.stood(TileDwell.lookup) else { throw CancellationError() }
        return try await metadataOnlyFlights.value(for: identifier) {
            let answer = try await fetchMetadata(path: "\(identifier)/metadata", identifier: identifier, question: "metadataOnly")
            // The sub-path wraps its answer in `result`; the decoder knows.
            let meta = try decode(answer, identifier: identifier, question: "metadataOnly", files: { _ in 0 }) {
                try ArchiveDecoder.decodeMetadataSubPath($0)
            }
            return (meta, answer.data.count)
        }
    }

    /// Item metadata (files with lengths → direct stream URLs).
    static func metadata(identifier: String) async throws -> MetadataResponse {
        // As above: the kept answer first, then the stay, then the flight.
        if let kept = await metadataFlights.kept(for: identifier) { return kept }
        guard await TileDwell.stood(TileDwell.lookup) else { throw CancellationError() }
        return try await metadataFlights.value(for: identifier) {
            let answer = try await fetchMetadata(path: identifier, identifier: identifier, question: "metadata")
            // This call is the place that LEARNS whether an item still
            // exists, at its first network fetch per session: later detail
            // opens and playback starts are answered from the session store
            // and learn nothing new (a failed playback forgets the answer, see
            // `forgetMetadata`). The three-way ladder decides what may be
            // remembered; a transport failure throws and remembers nothing
            // (unknown).
            DeadCatalogItems.note(
                DeadCatalogItems.liveness(httpStatus: answer.status, body: answer.data),
                for: identifier)
            let response = try decode(answer, identifier: identifier, question: "metadata", files: { $0.files?.count ?? 0 }) {
                try ArchiveDecoder.decodeMetadata($0)
            }
            return (response, answer.data.count)
        }
    }

    /// The session store's limits. Measured: a scroll run over the catalogue
    /// surfaces asked for 12 different ids, and the largest full answer is
    /// 1,36 MB (one old-time-radio bundle with 3.966 files); most are a few
    /// kilobytes. 64 answers and 24 MB hold such a run several times over
    /// and never more than a handful of the big bundles.
    static let metadataCapacity = FlightCapacity(entries: 64, bytes: 24_000_000)

    /// One flight per id for each of the two questions, so a scrolled-away
    /// cell no longer cancels the fetch, and the answer is kept for the
    /// session. `liveness` does NOT go through here: it has to stay fresh.
    static let metadataFlights = CoalescedFlights<MetadataResponse>(
        capacity: metadataCapacity, holdsBack: true,
        onLeft: { Logger.library.notice("\(waiterLeftLine(identifier: $0, path: "metadata"), privacy: .public)") },
        onHeldBack: { Logger.library.notice("\(heldBackLine(identifier: $0, path: "metadata"), privacy: .public)") })
    static let metadataOnlyFlights = CoalescedFlights<MetadataResponse.Meta?>(
        capacity: metadataCapacity, holdsBack: true,
        onLeft: { Logger.library.notice("\(waiterLeftLine(identifier: $0, path: "metadataOnly"), privacy: .public)") },
        onHeldBack: { Logger.library.notice("\(heldBackLine(identifier: $0, path: "metadataOnly"), privacy: .public)") })

    /// Forgets the kept answers for an item, so its next question asks the
    /// network and learns whether it still exists.
    static func forgetMetadata(identifier: String) async {
        await metadataFlights.forget(identifier)
        await metadataOnlyFlights.forget(identifier)
    }

    /// One line per caller that left before its answer came. The fetch line
    /// stays one per NETWORK fetch; this one keeps the old count, "a caller
    /// gave up", countable next to it.
    nonisolated static func waiterLeftLine(identifier: String, path: String) -> String {
        "FREECAT metadata waiter-left id=\(identifier) path=\(path)"
    }

    /// One line per question refused during the holdback after a failure: no
    /// network fetch, so it is never counted as one.
    nonisolated static func heldBackLine(identifier: String, path: String) -> String {
        "FREECAT metadata held-back id=\(identifier) path=\(path)"
    }

    /// One metadata answer with what the measurement line needs.
    struct MetadataAnswer: Sendable {
        let data: Data
        let status: Int?
        let ms: Int
    }

    /// The one fetch behind both metadata questions, through the HTTP door.
    /// Every exit writes ONE line, `FREECAT metadata id= path= status=
    /// bytes= files= ms= reason=`, so a row of fetches that died in a
    /// recompute reads as `cancelled` and never as a broken source, and a
    /// page that stays empty can be read against the files the answer had.
    private static func fetchMetadata(path: String, identifier: String, question: String) async throws -> MetadataAnswer {
        guard let url = URL(string: "https://archive.org/metadata/\(path)") else {
            throw URLError(.badURL)
        }
        let request = URLRequest(url: url)
        let started = Date()
        do {
            let (data, http) = try await HTTP.data(for: request, lane: .api)
            return MetadataAnswer(data: data, status: http?.statusCode,
                                  ms: Int(Date().timeIntervalSince(started) * 1000))
        } catch {
            Logger.library.notice("\(metadataLine(identifier: identifier, path: question, status: nil, bytes: 0, files: 0, ms: Int(Date().timeIntervalSince(started) * 1000), reason: fetchReason(error)), privacy: .public)")
            throw error
        }
    }

    /// The status is checked BEFORE the decoder sees the body: a 503 page
    /// is a status, not a decode failure. `files` counts what the decoded
    /// answer carries, for the line.
    private static func decode<T>(_ answer: MetadataAnswer, identifier: String, question: String,
                                  files: (T) -> Int, _ body: (Data) throws -> T) throws -> T {
        do {
            try checkStatus(answer.status)
            let value = try body(answer.data)
            let count = files(value)
            Logger.library.notice("\(metadataLine(identifier: identifier, path: question, status: answer.status, bytes: answer.data.count, files: count, ms: answer.ms, reason: "ok"), privacy: .public)")
            return value
        } catch {
            Logger.library.notice("\(metadataLine(identifier: identifier, path: question, status: answer.status, bytes: answer.data.count, files: 0, ms: answer.ms, reason: fetchReason(error)), privacy: .public)")
            throw error
        }
    }

    /// A non-2xx answer is refused as its status.
    nonisolated static func checkStatus(_ status: Int?) throws {
        if let status, !(200...299).contains(status) { throw APIError.http(status, "") }
    }

    /// The reason of a failed metadata fetch, one word each: cancelled,
    /// the URLError code, the HTTP status, or decode.
    nonisolated static func fetchReason(_ error: Error) -> String {
        if error.isCancellation { return "cancelled" }
        if let urlError = error as? URLError { return "urlError=\(urlError.code.rawValue)" }
        if let api = error as? APIError, case .http(let code, _) = api { return "status=\(code)" }
        if error is FreeCatalog.CatalogDecodeError || error is DecodingError { return "decode" }
        return FailureReason.of(error)
    }

    /// The measurement line. Item identifiers are public catalog ids.
    nonisolated static func metadataLine(identifier: String, path: String, status: Int?, bytes: Int, files: Int, ms: Int, reason: String) -> String {
        "FREECAT metadata id=\(identifier) path=\(path) status=\(status.map(String.init) ?? "-") bytes=\(bytes) files=\(files) ms=\(ms) reason=\(reason)"
    }

    /// The cheap liveness probe for the few PICKS a curated row shows. One
    /// metadata GET per pick. Never throws: a service failure answers
    /// `unknown` and leaves the stock untouched.
    static func liveness(identifier: String) async -> DeadCatalogItems.Liveness {
        guard let url = URL(string: "https://archive.org/metadata/\(identifier)") else {
            return .unknown
        }
        let request = URLRequest(url: url)
        // bearable, because unknown is the honest outcome: an item without an answer is not dead.
        guard let (data, http) = try? await HTTP.data(for: request, lane: .api) else {
            return .unknown
        }
        return DeadCatalogItems.liveness(httpStatus: http?.statusCode, body: data)
    }
}

/// Jamendo. Client_id via BUILD INJECTION (never in the repo) or the user's
/// own key from the network-services page. No key → nil → the row silently
/// stays away (documented capability, not an error).
nonisolated enum JamendoClient {
    /// The shapes and decoders live with the pure layer (`FreeCatalogDecoders`);
    /// the names stay here for the callers.
    typealias TracksResponse = JamendoDecoder.TracksResponse
    typealias JamendoFailure = JamendoDecoder.JamendoFailure

    /// The rotation window of the popular row. Hoisted so the day store's
    /// rule can name it: a stored answer only holds while the window and
    /// the ordering that produced it hold.
    static let rotationWindow = 6_000
    /// The cover size is part of it: an answer stored with smaller covers
    /// is not found, so the row asks once more and gets the larger ones.
    static let popularRule = "popularity_week|\(rotationWindow)|\(FreeCatalog.jamendoCoverSize)"

    /// The one surface key of the Jamendo lane in the day store.
    static let daySurface = "jamendo"

    /// Key resolution: user key beats the build-injected one, over the shared
    /// `AppStorageKeys.resolvedAppKey` path (same as PodcastIndex).
    @MainActor
    static func clientId() -> String? {
        let resolved = AppStorageKeys.resolvedAppKey(
            user: AppStorageKeys.string(AppStorageKeys.jamendoClientId) ?? "",
            injected: Bundle.main.object(forInfoDictionaryKey: "JamendoClientId") as? String)
        return resolved.isEmpty ? nil : resolved
    }

    /// A stated failure THROWS instead of decaying to an empty list (the
    /// decoder carries the lesson).
    nonisolated static func decodeTracks(_ data: Data) throws -> [JamendoTrack] {
        try JamendoDecoder.decodeTracks(data)
    }

    /// Weekly popularity chart (CC music; ToS: attribution + backlink per
    /// track. The player and the title's page carry both).
    /// `tags` loads a genre shelf SERVER-side (fuzzytags, +-joined = OR.
    /// Better than filtering a local 200 pool); `offset` pages the shelf
    /// grid.
    /// Mood, tempo and instrumental are FILTERS on a shelf's full page, not
    /// row families of their own.
    ///
    /// Jamendo filters all three SERVER-side, probed at the endpoint
    /// (`vocalinstrumental=instrumental`, `speed=high|low`, mood over
    /// `fuzzytags`). The page throws nothing away afterwards, and the number
    /// at the chevron stays the number of what one gets.
    static func popularTracks(limit: Int, tags: [String] = [], offset: Int = 0,
                              filter: JamendoFilter = .none) async throws -> [JamendoTrack] {
        guard let id = await clientId() else { return [] }
        let allTags = tags + filter.extraTags
        guard let url = popularURL(clientId: id, limit: limit, allTags: allTags, offset: offset, filter: filter) else { return [] }
        let (data, http) = try await RequestRetryPolicy.fetch(URLRequest(url: url), still: ExternalSources.still(ExternalSources.jamendo))
        // The retry policy RETURNS a non-2xx once its ladder is exhausted,
        // it does not throw. Unchecked, a 429 body flowed into the decoder
        // and came out as an empty list; a throttle looked like an empty
        // chart, and nobody could measure it. The status and the throttle
        // header travel in the error, so the caller can log what actually
        // came instead of naming a cause.
        if let status = http?.statusCode, !(200...299).contains(status) {
            throw JamendoFailure(status: status, code: nil, message: nil,
                                 retryAfter: http?.value(forHTTPHeaderField: "Retry-After"))
        }
        let tracks = try decodeTracks(data)
        // Only the number is kept, never a track: Jamendo's tracks are asked
        // anew. An answer that names no number leaves the kept one, and a
        // failed answer threw before this line.
        if let full = JamendoDecoder.decodeFullCount(data) {
            Artwork.Memo.remember(fullCountKey(tags: allTags, filter: filter), value: String(full), until: nil)
        }
        return tracks
    }

    /// The address of a popularity query. `allTags` are the shelf's and the
    /// filter's together.
    static func popularURL(clientId id: String, limit: Int, allTags: [String], offset: Int, filter: JamendoFilter) -> URL? {
        var comp = URLComponents(string: "https://api.jamendo.com/v3.0/tracks/")!
        var items = [
            URLQueryItem(name: "client_id", value: id),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "order", value: "popularity_week"),
            URLQueryItem(name: "audioformat", value: "mp32"),
            URLQueryItem(name: "imagesize", value: String(FreeCatalog.jamendoCoverSize)),
        ]
        if !allTags.isEmpty {
            // Several tags travel separated by a space. Before the one query
            // setter they were joined with a raw `+`, which the server read
            // as a space; now a `+` travels as itself, so the separator says
            // what it meant.
            items.append(URLQueryItem(name: "fuzzytags", value: allTags.joined(separator: " ")))
        }
        items.append(contentsOf: filter.queryItems)
        if offset > 0 {
            items.append(URLQueryItem(name: "offset", value: String(offset)))
        }
        // The answer names every track the query holds, for the window of
        // the row (`CatalogRotation.capped`).
        items.append(URLQueryItem(name: "fullcount", value: "true"))
        comp.setQuery(items)
        return comp.url
    }

    /// Where the number of a popularity query is kept: its tags and filter,
    /// without the key, the page or its size.
    nonisolated static func fullCountKey(tags: [String], filter: JamendoFilter) -> String {
        "rotation|jamendo:" + tags.joined(separator: " ") + "|"
            + filter.queryItems.map { "\($0.name)=\($0.value ?? "")" }.joined(separator: "&")
    }

    /// The number the last answer of the query named, nil when none did.
    static func rememberedFullCount(tags: [String], filter: JamendoFilter) -> Int? {
        guard case .found(let text) = Artwork.Memo.remembered(fullCountKey(tags: tags + filter.extraTags, filter: filter))
        else { return nil }
        return Double(text).flatMap(WholeNumber.of)
    }

    /// The address that asks for one track by its Jamendo id, in the form of
    /// the chart (same audio format and cover size); nil for an id that is
    /// not a number.
    nonisolated static func trackURL(id: String, clientId: String) -> URL? {
        guard !id.isEmpty, id.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        var comp = URLComponents(string: "https://api.jamendo.com/v3.0/tracks/")!
        comp.setQuery([
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "limit", value: "1"),
            URLQueryItem(name: "audioformat", value: "mp32"),
            URLQueryItem(name: "imagesize", value: String(FreeCatalog.jamendoCoverSize)),
        ])
        return comp.url
    }

    /// One track by its Jamendo id, asked live when a link names it; nil
    /// without a key, for an id that is not a number, or when Jamendo knows
    /// no such track. A stated failure throws like the chart's.
    static func track(id: String) async throws -> JamendoTrack? {
        guard let key = await clientId(), let url = trackURL(id: id, clientId: key) else { return nil }
        let (data, http) = try await RequestRetryPolicy.fetch(URLRequest(url: url))
        if let status = http?.statusCode, !(200...299).contains(status) {
            throw JamendoFailure(status: status, code: nil, message: nil,
                                 retryAfter: http?.value(forHTTPHeaderField: "Retry-After"))
        }
        return try decodeTracks(data).first { $0.id == id }
    }
}
