// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// How a kept stock is fetched: over the MASS routes only, never over the
/// paging APIs the surfaces use.
///
/// archive.org has a scrape endpoint with a cursor. Measured: 10.000
/// entries in 3,6 s, so the largest collection (187.031) takes 19 calls and
/// about 69 s, and all five together 38 calls in 2,3 minutes. The paging
/// search would be hundreds of calls for the same thing.
///
/// Gutenberg has an official catalogue dump. Measured: it does NOT carry the
/// download counts, so the popularity ORDER stays with the service; what the
/// dump gives is the stock itself, 1.114 audio works in 0,23 MB.
nonisolated enum CatalogStockFetch {
    /// Exactly the fields the stock keeps. Asking for more would be paid for
    /// on every entry of every collection.
    static let scrapeFields = "identifier,title,creator,subject,downloads,licenseurl,year,collection"

    /// The endpoint caps a call at 10.000, and that is what we ask for: the
    /// call costs the same either way, and fewer calls is politer.
    static let scrapeCount = 10_000

    struct Slice: Sendable {
        var entries: [CatalogStockEntry]
        var cursor: String?
        var total: Int
    }

    private struct ScrapeResponse: Decodable {
        struct Item: Decodable {
            let identifier: String?
            let title: ArchiveStringList?
            let creator: ArchiveStringList?
            let subject: ArchiveStringList?
            let downloads: Int?
            let licenseurl: ArchiveStringList?
            let year: ArchiveStringList?
            let collection: ArchiveStringList?
        }
        let items: [Item]
        let cursor: String?
        let total: Int?
    }

    static func scrapeURL(query: String, cursor: String?) -> URL? {
        var comp = URLComponents(string: "https://archive.org/services/search/v1/scrape")
        comp?.setQuery([
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "fields", value: scrapeFields),
            URLQueryItem(name: "count", value: String(scrapeCount)),
        ] + (cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? []))
        return comp?.url
    }

    /// ONE slice. The caller loops on the cursor, so it can publish progress
    /// between slices instead of going dark for two minutes.
    static func archiveSlice(query: String, cursor: String? = nil) async throws -> Slice {
        guard let url = scrapeURL(query: query, cursor: cursor) else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        // A mass route answers in seconds, not in the app's usual window.
        request.timeoutInterval = 60
        let (data, http) = try await HTTP.data(for: request, lane: .mass)
        if let http, http.statusCode >= 400 {
            throw APIError.http(http.statusCode, "")
        }
        return try slice(from: data, query: query)
    }

    /// The slice an answer of the endpoint carries.
    static func slice(from data: Data, query: String) throws -> Slice {
        let decoded = try JSONDecoder().decode(ScrapeResponse.self, from: data)
        // archive.org has answered another query's results (measured): an
        // answer whose entries do not belong to this query is refused as a
        // whole, and the stock keeps what it had.
        if ScrapeAnswerCheck.foreign(query: query, items: decoded.items.map {
            (collections: $0.collection?.values ?? [], subjects: $0.subject?.values ?? [])
        }) {
            Logger.library.error("CATALOGSTOCK answer refused: its entries belong to another query (items=\(decoded.items.count))")
            throw URLError(.cannotParseResponse)
        }
        return Slice(entries: decoded.items.compactMap(entry(from:)),
                     cursor: decoded.cursor,
                     total: decoded.total ?? decoded.items.count)
    }

    private static func entry(from item: ScrapeResponse.Item) -> CatalogStockEntry? {
        guard let id = item.identifier, let rawTitle = item.title?.first else { return nil }
        // Mojibake the SOURCE stored (measured: 30 archive items carry it
        // in the title itself) is repaired ONCE, here at the door into the
        // stock, so every surface reading the stock is right at once.
        let title = FreeCatalog.repairedMojibake(rawTitle)
        return CatalogStockEntry(id: id,
                                 title: title,
                                 // The creator field carries the SAME stored
                                 // mojibake, and far more of it than the
                                 // title (measured at the source: 30 titles
                                 // against 514 creators over three patterns
                                 // alone). One door, both fields.
                                 creator: item.creator?.first.map(FreeCatalog.repairedMojibake),
                                 subjects: item.subject?.values ?? [],
                                 downloads: item.downloads,
                                 // Absent stays absent. The capsule says
                                 // "rights not stated" and the download path
                                 // stays closed; nothing is guessed here.
                                 licenseurl: item.licenseurl?.first,
                                 year: item.year?.first)
    }

    /// What came in AFTER the watermark. One query per day and collection,
    /// not a second full pull.
    /// Every slice, following the cursor to the end: more new items than
    /// one slice left a rest that the mark, moved to today, never asked
    /// again. `slice` asks one slice; a witness answers in its place.
    static func archiveSince(query: String, watermark: String,
                             mayGoOn: @Sendable () async -> Bool = { true },
                             slice: (String, String?) async throws -> Slice = { try await archiveSlice(query: $0, cursor: $1) })
    async throws -> Slice {
        let since = "\(query) AND publicdate:[\(watermark) TO 9999-12-31]"
        var whole = Slice(entries: [], cursor: nil, total: 0)
        var cursor: String?
        repeat {
            let next = try await slice(since, cursor)
            whole.entries += next.entries
            whole.total = max(whole.total, next.total)
            cursor = next.cursor
            try Task.checkCancellation()
        } while cursor != nil
        return whole
    }

    /// The newest publication date in a slice. It becomes the watermark, so
    /// the next fetch asks for what came after it.
    static func watermark(from entries: [CatalogStockEntry], previous: String?) -> String? {
        // The scrape fields do not carry `publicdate` (it would be a field
        // per entry for a value only the newest one needs). The day of the
        // fetch is the honest mark: everything published before it is in.
        let today = ISO8601DateFormatter()
        today.formatOptions = [.withFullDate]
        return entries.isEmpty ? previous : today.string(from: Date())
    }

    // MARK: - Gutenberg

    static let gutenbergDump = URL(string: "https://www.gutenberg.org/cache/epub/feeds/pg_catalog.csv")!

    /// The dump, as the stock. Measured on 29.08.: 21,19 MB in 29,5 s
    /// unpacked, against 5,57 MB in 22,3 s packed.
    ///
    /// The packed form would save 15 MB on the wire and cost a gzip decoder
    /// with its header cases. Behind the Wi-Fi gate the seven seconds are
    /// not worth that; if the size ever matters, the packed URL is one line
    /// away and the decoder is the work.
    /// The catalogue dump is ONE 21 MB file, and the host drops the
    /// transfer mid-stream: measured three times in a row on a fast line,
    /// two runs died after 2,3 and 7,4 MB ("transferred a partial file").
    /// One shot therefore fails on a phone more often than it succeeds,
    /// and it fails ALL-OR-NOTHING, which is exactly what the device
    /// reported as "could not be indexed".
    ///
    /// The host states `accept-ranges: bytes`, so the fetch takes the
    /// file in SLICES and resumes at the byte it already holds. gzip was
    /// measured as no help (the host serves the dump uncompressed either
    /// way, and asking for it cost five times the wall clock).
    static let gutenbergSliceBytes = 4 * 1024 * 1024
    static let gutenbergSliceAttempts = 4

    /// What one slice answered, as a VALUE: the bytes and what the
    /// server said about the whole file. Pure, so the completeness rule
    /// below is testable without a network (the first version decided
    /// on the slice LENGTH and had three holes: a legally short 206
    /// booked a torso as the whole stock, a file sized an exact multiple
    /// of the slice ran one request past EOF into a 416, and a host that
    /// ignores Range never ended).
    struct DumpSlice {
        let bytes: Int
        /// Total file size as stated in `content-range: a-b/TOTAL`.
        let statedTotal: Int?
    }

    /// Does this answer REPLACE the body instead of extending it?
    ///
    /// The request always carries a Range header, so a plain 200 is the
    /// host saying "I ignored it, here is the whole file". Appending such
    /// an answer multiplies the file once per round: it carries no
    /// `Content-Range`, so no total is stated, and it is far longer than
    /// a slice, so the short-answer rule never fires either. The body
    /// grew without bound between the two rules that were supposed to
    /// cover it, one of them ending only at a 416 the host never sends.
    ///
    /// Kept apart from the completeness rule on purpose: this answers
    /// "append or replace", that one answers "are we done". One rule
    /// serving two questions is how the previous hole opened.
    static func dumpAnswerReplacesBody(status: Int?) -> Bool { status == 200 }

    /// Is the body complete? The ANSWER decides, never the slice
    /// length: with a stated total, complete means "we hold it all";
    /// without one (a host that ignores Range) a short answer is the
    /// only honest end signal that remains.
    static func dumpIsComplete(held: Int, slice: DumpSlice, sliceSize: Int) -> Bool {
        if let total = slice.statedTotal { return held >= total }
        return slice.bytes < sliceSize
    }

    /// Parses `bytes 0-4194303/21196613`. nil when the header is absent
    /// or unparseable; the caller then falls back to the length rule.
    static func statedTotal(fromContentRange raw: String?) -> Int? {
        guard let raw, let slash = raw.lastIndex(of: "/") else { return nil }
        return Int(raw[raw.index(after: slash)...].trimmingCharacters(in: .whitespaces))
    }

    /// The file suffix of an unfinished dump beside the stocks.
    static let partialSuffix = ".dump.partial"

    /// A run may not ask its next slice (`DumpPartial.mayGoOn`): it left
    /// Wi-Fi, or its source was switched off. What it has stays.
    struct MayNotGoOn: Error {}

    /// An unfinished dump ON THE DISK, beside the stock files, so an app
    /// that is suspended, killed or updated mid-run continues where it was
    /// (slices held only in memory made a run that did not finish in one
    /// piece lose everything without a line). It keeps the
    /// total the slices named: a dump that changed upstream in between is
    /// started over instead of spliced from two versions.
    struct DumpPartial: Sendable {
        /// Through the seam (`Ablage`), like every file of the app.
        let ablage: Ablage
        let name: String
        /// Told the name of every small document written beside the file,
        /// for a witness that counts the writes.
        var onSave: (@Sendable (String) -> Void)?
        /// Whether the next slice may still be asked: the run may have left
        /// Wi-Fi since the last one.
        var mayGoOn: @Sendable () async -> Bool = { true }
        var totalName: String { name + ".total" }
        var data: URL { ablage.url(for: name) }

        init(surface: String, directory: URL = CatalogStockStore.directory) {
            ablage = Ablage(directory: directory)
            name = surface.replacingOccurrences(of: "/", with: "_") + CatalogStockFetch.partialSuffix
        }

        func load() -> (body: Data, total: Int?) {
            let total: Int?
            if case .loaded(let held) = ablage.loadNow(Int.self, name: totalName) { total = held } else { total = nil }
            return (ablage.grownBytes(name: name) ?? Data(), total)
        }

        /// The version each server named (`ETag`, by host): a run after a
        /// restart that meets another one from the same server starts over
        /// instead of splicing two versions. A tag is the server's mark, not
        /// the file's, so www and pglaf each keep their own.
        var tagName: String { name + ".etag" }
        func loadTags() -> [String: String] {
            if case .loaded(let held) = ablage.loadNow([String: String].self, name: tagName) { return held }
            return [:]
        }

        /// Appends a slice that follows `held` bytes of the run. When the
        /// file on the disk is not those bytes (the lever emptied the stocks
        /// while the run went on), the slice is not kept: the run goes on
        /// from memory, and the disk never holds the tail of the file
        /// without its head, which a run after a restart would splice.
        /// Answers whether the slice was kept.
        @discardableResult
        func append(_ slice: Data, after held: Int, total stated: Int?, tags: [String: String] = [:]) throws -> Bool {
            guard ablage.grownCount(name: name) == held else {
                reset()
                return false
            }
            try ablage.append(slice, name: name)
            if let stated {
                try ablage.saveNow(stated, name: totalName)
                onSave?(totalName)
            }
            if !tags.isEmpty {
                try ablage.saveNow(tags, name: tagName)
                onSave?(tagName)
            }
            return true
        }

        /// How often the whole file was read and gave no work. Kept beside
        /// the file, so the count survives the app between two runs.
        var emptyName: String { name + ".empty" }
        func emptyReads() -> Int {
            if case .loaded(let held) = ablage.loadNow(Int.self, name: emptyName) { return held }
            return 0
        }
        func noteEmptyRead() throws -> Int {
            let reads = emptyReads() + 1
            try ablage.saveNow(reads, name: emptyName)
            return reads
        }

        func reset() {
            ablage.removeNow(name: name)
            ablage.removeNow(name: totalName)
            ablage.removeNow(name: tagName)
            ablage.removeNow(name: emptyName)
        }
    }

    /// A whole file that gave no work is read once more (the reader may have
    /// changed with an update); a second empty read means the file itself is
    /// broken, and it goes, so the next run fetches it anew. Otherwise a
    /// truncated or foreign file would hold the stock back for good.
    static let emptyReadsBeforeRefetch = 2
    static func dumpGivesUp(emptyReads: Int) -> Bool { emptyReads >= emptyReadsBeforeRefetch }

    /// One answer of the service: its head, then its bytes in chunks as
    /// they arrive. A tear ends the chunks with an error, after the chunks
    /// that did arrive.
    struct DumpAnswer: Sendable {
        let response: HTTPURLResponse?
        let chunks: AsyncThrowingStream<Data, Error>

        /// An answer whose bytes are all there at once.
        static func whole(_ data: Data, _ response: HTTPURLResponse?) -> DumpAnswer {
            DumpAnswer(response: response, chunks: AsyncThrowingStream { continuation in
                continuation.yield(data)
                continuation.finish()
            })
        }
    }
    typealias DumpOpen = @Sendable (URLRequest) async throws -> DumpAnswer
    /// A wait of the run; a cancellation ends it with an error.
    typealias DumpPause = @Sendable (Duration) async throws -> Void
    static let dumpPause: DumpPause = { try await Task.sleep(for: $0) }

    /// The door, chunk by chunk: the mirror as for every file of www, and
    /// the bytes of a slice as they arrive, so a tear keeps them.
    static let dumpOpen: DumpOpen = { request in
        let (response, chunks) = try await HTTP.chunks(for: request, lane: .mass)
        return DumpAnswer(response: response, chunks: chunks)
    }

    /// The dump through `open`, the door by default, waiting through
    /// `pause`; a witness answers the slices itself, chunk by chunk, and
    /// counts the waits.
    static func gutenbergStock(partial: DumpPartial? = nil, url: URL = gutenbergDump,
                               open: DumpOpen = dumpOpen, pause: DumpPause = dumpPause) async throws -> [CatalogStockEntry] {
        try await gutenbergRun(partial: partial, url: url, open: open, pause: pause)
    }

    /// A witness that answers each slice whole.
    static func gutenbergStock(
        partial: DumpPartial? = nil, url: URL = gutenbergDump,
        wire: (URLRequest) async throws -> (Data, HTTPURLResponse?),
        pause: DumpPause = dumpPause
    ) async throws -> [CatalogStockEntry] {
        try await gutenbergRun(partial: partial, url: url, open: { request in
            let (data, response) = try await wire(request)
            return .whole(data, response)
        }, pause: pause)
    }

    /// How often one run starts over for another version, before another
    /// version costs an attempt like a tear without bytes. A server that
    /// names another tag on every answer would otherwise never end.
    static let gutenbergStartsOver = 3

    /// The chunks of a slice go onto the file as they arrive: a slice that
    /// tears keeps what came, and the next question asks from there. pglaf
    /// tears every slice of 4 MiB after two to five minutes (measured on
    /// 28.11.2026: 0,7 to 7 KB/s, no slice whole), so a slice read whole
    /// never came in and the run made no progress at all.
    private static func gutenbergRun(partial: DumpPartial?, url: URL,
                                     open: (URLRequest) async throws -> DumpAnswer,
                                     pause: DumpPause) async throws -> [CatalogStockEntry] {
        // The file on the disk for this run; it falls away once a slice was
        // refused, and the run goes on from memory alone.
        var partial = partial
        var (body, knownTotal) = partial?.load() ?? (Data(), nil)
        // Each server's own tag; across servers the total carries.
        var knownTags = partial?.loadTags() ?? [:]
        // What was held came from the disk and has not met the service yet.
        var resumed = !body.isEmpty
        if resumed {
            Logger.library.notice("STOCK gutenberg dump resumes held=\(body.count)")
        }
        let mayGoOn = partial?.mayGoOn
        var attemptsLeft = gutenbergSliceAttempts
        var startsOver = 0
        // What lies beside the file now: the total and the tags are written
        // only when they change, not once per chunk.
        var writtenTotal = knownTotal
        var writtenTags = knownTags
        /// Drops what is held: the next question asks from the first byte.
        func startOver() {
            partial?.reset()
            body = Data()
            knownTotal = nil
            knownTags = [:]
            writtenTotal = nil
            writtenTags = [:]
            resumed = false
        }
        /// The same for a file that is not the one its total names, at most
        /// `gutenbergStartsOver` times a run: every slice restores the
        /// attempts, so they alone never ended it.
        func startOverOrFail(_ reason: String) throws {
            guard startsOver < gutenbergStartsOver else { throw APIError.decoding(reason) }
            startsOver += 1
            startOver()
            attemptsLeft = gutenbergSliceAttempts
        }
        /// One chunk onto the bytes held and onto the disk.
        func keep(_ chunk: Data) {
            let held = body.count
            body.append(chunk)
            let total = knownTotal == writtenTotal ? nil : knownTotal
            let tags = knownTags == writtenTags ? [:] : knownTags
            do {
                if let disk = partial {
                    if try disk.append(chunk, after: held, total: total, tags: tags) {
                        writtenTotal = knownTotal
                        writtenTags = knownTags
                    } else {
                        // Once is enough: every later chunk would find the same
                        // file, empty it again and say so again.
                        Logger.library.notice("STOCK gutenberg dump slice not kept: the file on the disk is not the run's head held=\(held); the run goes on without it")
                        partial = nil
                    }
                }
            } catch {
                // The run goes on from memory; only its resumability is lost.
                Logger.library.error("STOCK gutenberg dump slice not kept reason=\(FailureReason.of(error), privacy: .public)")
            }
        }
        while true {
            if let mayGoOn, await !mayGoOn() { throw MayNotGoOn() }
            var request = URLRequest(url: url)
            request.setValue("bytes=\(body.count)-\(body.count + gutenbergSliceBytes - 1)",
                             forHTTPHeaderField: "Range")
            request.timeoutInterval = 120
            let answer: DumpAnswer
            do {
                answer = try await open(request)
            } catch {
                // A slice that did not open costs one of the budget, never
                // the run: the budget is restored by every slice that
                // brought bytes.
                attemptsLeft -= 1
                guard attemptsLeft > 0, !error.isCancellation else { throw error }
                try await pause(DumpRetry.spacingAfterTransport(retry: gutenbergSliceAttempts - attemptsLeft))
                continue
            }
            let http = answer.response
            if let http, http.statusCode >= 400 {
                // 416 means we asked past the end: whatever we hold IS
                // the file (a file sized an exact multiple of the slice
                // lands here), so this is an end, not a failure.
                if http.statusCode == 416, !body.isEmpty {
                    // Unless it is less than the total named, or came from
                    // the disk and is not the whole file it named: then the
                    // dump shrank upstream, and the bytes held are the head
                    // of an OLD file.
                    if body.count < knownTotal ?? 0 || dumpShrankUnderResume(resumed: resumed, held: body.count, known: knownTotal) {
                        Logger.library.notice("STOCK gutenberg dump shorter than held=\(body.count) total=\(knownTotal ?? 0); starting over")
                        try startOverOrFail("catalogue dump ends before its total")
                        continue
                    }
                    break
                }
                // A 429 or a server error, after the mirror was asked, costs
                // one attempt like a tear without bytes: the bytes held stay.
                // A 429 and a 503 rest the host at the door: the answer went
                // through its courtesy (`HostCourtesy`), which rests the host
                // for its `Retry-After`, so the next question waits there (up
                // to 30 s; a longer rest ends the question, and that costs an
                // attempt too), and a wait here as well would wait twice. The
                // door does not rest a host after 500, 502 or 504, so the run
                // waits its own growing gap here (`DumpRetry.spacing`), or the
                // next questions would follow at once.
                if DumpRetry.retries(status: http.statusCode) {
                    attemptsLeft -= 1
                    Logger.library.notice("STOCK gutenberg dump status=\(http.statusCode) held=\(body.count) attemptsLeft=\(attemptsLeft)")
                    guard attemptsLeft > 0 else { throw APIError.http(http.statusCode, "") }
                    try Task.checkCancellation()
                    if let gap = DumpRetry.spacing(status: http.statusCode, retry: gutenbergSliceAttempts - attemptsLeft) {
                        try await pause(gap)
                    }
                    continue
                }
                throw APIError.http(http.statusCode, "")
            }
            // A host that ignored the Range answered with everything, so
            // what arrived IS the file and the loop is over; but only whole:
            // a torn 200 keeps nothing, it is no slice of the file held.
            if dumpAnswerReplacesBody(status: http?.statusCode) {
                do {
                    var whole = Data()
                    for try await chunk in answer.chunks { whole.append(chunk) }
                    body = whole
                } catch {
                    attemptsLeft -= 1
                    guard attemptsLeft > 0, !error.isCancellation else { throw error }
                    Logger.library.notice("STOCK gutenberg dump whole answer torn attemptsLeft=\(attemptsLeft) reason=\(FailureReason.of(error), privacy: .public)")
                    continue
                }
                break
            }
            let contentRange = http?.value(forHTTPHeaderField: "Content-Range")
            let stated = statedTotal(fromContentRange: contentRange)
            let tag = http?.value(forHTTPHeaderField: "ETag")
            // The tag is compared with the one the same server named: www
            // and pglaf mark the same bytes differently.
            let server = http?.url?.host() ?? "-"
            let tagChanged = dumpTagChanged(held: body.count, known: knownTags[server], stated: tag)
            // Another version between two slices, or between a tear and the
            // next question: its bytes never go onto the old ones.
            if dumpChangedUpstream(held: body.count, known: knownTotal, stated: stated) || tagChanged {
                // At most three starts over in a run; after them another
                // version costs an attempt, so a run never goes on forever.
                guard startsOver < gutenbergStartsOver else {
                    attemptsLeft -= 1
                    Logger.library.notice("STOCK gutenberg dump changed upstream again after \(startsOver) starts over host=\(server, privacy: .public) attemptsLeft=\(attemptsLeft)")
                    guard attemptsLeft > 0 else { throw APIError.decoding("catalogue dump changed upstream too often") }
                    continue
                }
                startsOver += 1
                Logger.library.notice("STOCK gutenberg dump changed upstream total=\(knownTotal ?? 0)->\(stated ?? 0) tagChanged=\(tagChanged, privacy: .public) host=\(server, privacy: .public); starting over \(startsOver)")
                startOver()
                attemptsLeft = gutenbergSliceAttempts
                continue
            }
            guard DumpSliceAppend.appends(status: http?.statusCode, contentRange: contentRange, held: body.count) else {
                Logger.library.notice("STOCK gutenberg dump answer not added status=\(http?.statusCode ?? 0) range=\(contentRange ?? "-", privacy: .public) held=\(body.count)")
                attemptsLeft -= 1
                guard attemptsLeft > 0 else { throw APIError.decoding("catalogue dump answered another range") }
                continue
            }
            knownTotal = stated ?? knownTotal
            if let tag { knownTags[server] = tag }
            resumed = false
            var brought = 0
            var tear: Error?
            do {
                for try await chunk in answer.chunks {
                    keep(chunk)
                    brought += chunk.count
                }
            } catch {
                tear = error
            }
            // A slice that brought bytes, torn or not, restores the budget:
            // the run moves on, however often the host tears.
            if brought > 0 { attemptsLeft = gutenbergSliceAttempts }
            // The file is taken only at the size its total names; more is
            // no version of it.
            if let total = knownTotal, body.count > total {
                Logger.library.notice("STOCK gutenberg dump longer than its total held=\(body.count) total=\(total); starting over")
                try startOverOrFail("catalogue dump longer than its total")
                continue
            }
            if let tear {
                if tear.isCancellation { throw tear }
                Logger.library.notice("STOCK gutenberg dump slice torn held=\(body.count) brought=\(brought) reason=\(FailureReason.of(tear), privacy: .public)")
                if brought == 0 {
                    attemptsLeft -= 1
                    guard attemptsLeft > 0 else { throw tear }
                }
                continue
            }
            let slice = DumpSlice(bytes: brought, statedTotal: stated)
            if dumpIsComplete(held: body.count, slice: slice, sliceSize: gutenbergSliceBytes) {
                break
            }
            // An answer that brought NOTHING and claims no completeness
            // would spin forever; treat it as a tear instead.
            if brought == 0 {
                attemptsLeft -= 1
                guard attemptsLeft > 0 else { throw APIError.decoding("catalogue dump stalled") }
            }
            try Task.checkCancellation()
        }
        guard let text = String(data: body, encoding: .utf8) else {
            // A broken file must not be resumed forever.
            partial?.reset()
            throw APIError.decoding("catalogue dump is not UTF-8")
        }
        // The unfinished file stays until the stock it makes is written: the
        // caller clears it after `persist`. A run that ends while the file is
        // read continues from the disk without fetching it again.
        let entries = await parsedGutenberg(text)
        Logger.library.notice("STOCK gutenberg dump read bytes=\(body.count) works=\(entries.count)")
        // A whole file without one work is not a stock. It fails with a line.
        // The first time the file stays, so the next run reads it again
        // instead of fetching the same bytes; the second time it goes.
        guard !entries.isEmpty else {
            // bearable, because an uncounted failure only means the file is read once more
            let reads = (try? partial?.noteEmptyRead()) ?? CatalogStockFetch.emptyReadsBeforeRefetch
            if dumpGivesUp(emptyReads: reads) {
                partial?.reset()
                Logger.library.notice("STOCK gutenberg dump empty \(reads) times; dropped, the next run fetches it anew")
            }
            throw APIError.decoding("catalogue dump has no audio work")
        }
        return entries
    }

    /// Whether the dump changed between two slices: a total was held and
    /// the service now names another one. Pure.
    static func dumpChangedUpstream(held: Int, known: Int?, stated: Int?) -> Bool {
        guard held > 0, let known, let stated else { return false }
        return known != stated
    }

    /// Whether a 416 ("asked past the end") on a resumed dump means the file
    /// SHRANK upstream rather than that we hold all of it: held bytes that
    /// came from the disk and are not the total they were fetched under. An
    /// unfinished dump from an app that died after its last slice is whole
    /// (held equals its total) and ends as before. Pure.
    static func dumpShrankUnderResume(resumed: Bool, held: Int, known: Int?) -> Bool {
        resumed && held > 0 && held != known
    }

    /// Whether two tags name the same version: the mark `W/` says how the
    /// server compares, not which version, so `W/"x"` and `"x"` are one.
    /// Pure.
    enum DumpTag {
        static func same(_ one: String, _ other: String) -> Bool { bare(one) == bare(other) }

        private static func bare(_ tag: String) -> Substring {
            let trimmed = tag.trimmingCharacters(in: .whitespaces)
            return trimmed.hasPrefix("W/") ? trimmed.dropFirst(2) : Substring(trimmed)
        }
    }

    /// Which answers of a slice cost an attempt instead of ending the run.
    /// Pure.
    enum DumpRetry {
        static func retries(status: Int) -> Bool { status == 429 || (500...599).contains(status) }

        /// The gap before the next question after `status`, the `retry`th
        /// in a row: 2, 4, then 8 s at most, after a server error the door
        /// does not rest the host for. Nil where the door rests it (429,
        /// 503, `HostCourtesyRule.asksToRest`) and where the answer costs no
        /// attempt.
        static func spacing(status: Int, retry: Int) -> Duration? {
            guard retries(status: status), !HostCourtesyRule.asksToRest(status: status) else { return nil }
            return gap(retry: retry)
        }

        /// The gap after a slice whose request failed on the line (a
        /// timeout, a lost connection): the same ladder as a server error.
        /// Asked again at once, four such failures ended the run in seconds.
        static func spacingAfterTransport(retry: Int) -> Duration {
            gap(retry: retry)
        }

        private static func gap(retry: Int) -> Duration {
            .seconds(1 << min(max(retry, 1), 3))
        }
    }

    /// Whether the version changed between two slices: a tag was held and
    /// the service now names another one. Pure.
    static func dumpTagChanged(held: Int, known: String?, stated: String?) -> Bool {
        guard held > 0, let known, let stated else { return false }
        return !DumpTag.same(known, stated)
    }

    /// Whether the chunks of an answer go onto the bytes held: only a 206
    /// whose `Content-Range` starts at the byte held. Another status,
    /// another start or no range adds nothing. Pure.
    enum DumpSliceAppend {
        static func appends(status: Int?, contentRange: String?, held: Int) -> Bool {
            status == 206 && start(fromContentRange: contentRange) == held
        }

        /// `bytes 400-999/1000` → 400; nil for `bytes */1000` or no header.
        static func start(fromContentRange raw: String?) -> Int? {
            guard let raw, raw.hasPrefix("bytes "), let dash = raw.firstIndex(of: "-") else { return nil }
            return Int(raw[raw.index(raw.startIndex, offsetBy: 6)..<dash])
        }
    }

    /// What a collection COSTS on the wire, in megabytes. Measured, not
    /// estimated: a scrape call with exactly the fields the stock keeps
    /// answered 262.981 B for 1.000 entries, so 263 B per entry, and the
    /// totals are the ones the endpoint states (`numFound`, measured again
    /// on 25.09.2026; archiveBooks had fallen from 75.549 to 53.707). A
    /// music shelf carries its own measured total.
    ///
    /// The number is shown to someone who is about to spend their data
    /// plan, so it may not be a guess.
    static func transferMegabytes(surface: String) -> Int? {
        let perEntry = 263.0
        let totals: [String: Int] = [
            "oldTimeRadio": 8_792,
            "librivox": 21_805,
            "archiveBooks": 53_707,
            "netlabels": 77_047,
        ]
        let shelfTotal = ArchiveMusicCatalog.shelf(key: surface)?.measuredTotal
        if let total = totals[surface] ?? shelfTotal.flatMap({ $0 > 0 ? $0 : nil }) {
            return max(1, Int((Double(total) * perEntry / 1_000_000).rounded()))
        }
        // The Gutenberg dump is ONE file, and its size is the measurement.
        if surface == "gutenberg" { return 21 }
        return nil
    }

    // MARK: - The popularity the dump does not carry

    private struct GutendexPage: Decodable {
        struct Book: Decodable {
            let id: Int
            let download_count: Int?
        }
        let next: String?
        let results: [Book]
    }

    /// ONE page of the popularity enumeration. The caller writes the result
    /// down before asking for the next, so an interruption costs one page
    /// and not the whole run.
    ///
    /// Measured: 32 books per page, 36 pages for the whole holding, a warm
    /// page 0,35 s and a cold one up to 74 s. That is why this runs in the
    /// background and page by page, and never while a surface waits.
    static func gutenbergPopularityPage(_ page: Int) async throws -> (counts: [String: Int],
                                                                      hasMore: Bool) {
        var comp = URLComponents(string: "https://gutendex.com/books/")!
        comp.setQuery([URLQueryItem(name: "mime_type", value: "audio/mpeg"),
                           URLQueryItem(name: "page", value: String(page))])
        var request = URLRequest(url: comp.url!)
        // A cold page is the service COMPUTING, not the wire being slow.
        request.timeoutInterval = 120
        let (data, http) = try await HTTP.data(for: request, lane: .mass)
        if let http, http.statusCode >= 400 {
            throw APIError.http(http.statusCode, "")
        }
        let decoded = try JSONDecoder().decode(GutendexPage.self, from: data)
        var counts: [String: Int] = [:]
        for book in decoded.results {
            if let count = book.download_count { counts["gut:\(book.id)"] = count }
        }
        return (counts, decoded.next != nil)
    }

    /// Pure, so the parse is testable against a literal of the REAL shape.
    ///
    /// Only `Type == Sound`: that is the media type of the work. gutendex
    /// filters over the FORMATS instead, which is why it also lists text
    /// works with an audio file attached. The order that the surface asks
    /// from the service carries those with it, so nothing is lost.
    /// The parse of the catalogue file, the heavy part of the run, off the
    /// caller's actor: the run is asked from the main actor, and a
    /// nonisolated async function runs where its caller runs.
    @concurrent static func parsedGutenberg(_ text: String) async -> [CatalogStockEntry] {
        OffMainProbe.note("parsedGutenberg")
        return gutenbergEntries(fromCSV: text)
    }

    static func gutenbergEntries(fromCSV text: String) -> [CatalogStockEntry] {
        var out: [CatalogStockEntry] = []
        var rows = csvRows(text)
        guard !rows.isEmpty else { return [] }
        let header = rows.removeFirst()
        func index(_ name: String) -> Int? { header.firstIndex(of: name) }
        guard let idIndex = index("Text#"), let typeIndex = index("Type"),
              let titleIndex = index("Title") else { return [] }
        let authorIndex = index("Authors")
        let subjectIndex = index("Subjects")
        let shelfIndex = index("Bookshelves")
        // The class of the Library of Congress (`GutenbergMusic`).
        let classIndex = index("LoCC")
        for row in rows where row.count > typeIndex && row[typeIndex] == "Sound" {
            guard row.count > idIndex, row.count > titleIndex else { continue }
            var subjects: [String] = []
            if let subjectIndex, row.count > subjectIndex {
                subjects += row[subjectIndex].split(separator: ";")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
            }
            if let shelfIndex, row.count > shelfIndex {
                subjects += row[shelfIndex].split(separator: ";")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
            }
            out.append(CatalogStockEntry(
                id: "gut:\(row[idIndex])",
                title: row[titleIndex],
                creator: authorIndex.flatMap { row.count > $0 ? row[$0] : nil },
                subjects: subjects.filter { !$0.isEmpty },
                // The dump does not carry the download counts. Measured, and
                // the reason the popularity order stays with the service.
                downloads: nil,
                licenseurl: nil,
                year: nil,
                music: GutenbergMusic.isMusic(loCC: classIndex.flatMap { row.count > $0 ? row[$0] : nil })))
        }
        return out
    }

    /// A CSV reader that honours quotes and embedded newlines. The
    /// catalogue has both: titles with commas, subjects with quotes.
    static func csvRows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var iterator = text.makeIterator()
        var pending: Character?
        while let character = pending ?? iterator.next() {
            pending = nil
            if inQuotes {
                if character == "\"" {
                    if let next = iterator.next() {
                        if next == "\"" { field.append("\"") } else { inQuotes = false; pending = next }
                    } else { inQuotes = false }
                } else { field.append(character) }
                continue
            }
            switch character {
            case "\"": inQuotes = true
            case ",": row.append(field); field = ""
            // The dump ends its rows with CRLF, and a Swift Character reads
            // "\r\n" as ONE grapheme that matches neither "\n" nor "\r". Without
            // this case the whole file was one row.
            case "\n", "\r\n":
                row.append(field); field = ""
                rows.append(row); row = []
            case "\r": break
            default: field.append(character)
            }
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }
}

/// Whether an archive.org answer belongs to another query: every entry
/// must stand in the collection the query names, and where the query names
/// subjects (a shelf), carry one of them as a whole word. An empty answer
/// is a clean answer.
nonisolated enum ScrapeAnswerCheck {
    static func foreign(query: String, items: [(collections: [String], subjects: [String])]) -> Bool {
        let collection = term(after: "collection:", in: query)
        let subjects = quoted(term(after: "subject:", in: query) ?? "")
        return items.contains { item in
            if let collection, !item.collections.contains(where: { $0.caseInsensitiveCompare(collection) == .orderedSame }) {
                return true
            }
            if !subjects.isEmpty, !subjects.contains(where: { subject in item.subjects.contains { hasWord(subject, in: $0) } }) {
                return true
            }
            return false
        }
    }

    /// What follows a field name in the query: a bracketed group, a quoted
    /// phrase or a bare word.
    private static func term(after field: String, in query: String) -> String? {
        guard let at = query.range(of: field) else { return nil }
        let rest = query[at.upperBound...]
        if rest.hasPrefix("("), let close = rest.firstIndex(of: ")") { return String(rest[...close]) }
        if rest.hasPrefix("\""), let close = rest.dropFirst().firstIndex(of: "\"") { return String(rest[...close]) }
        return rest.split(separator: " ").first.map(String.init)
    }

    /// The quoted phrases of a term.
    private static func quoted(_ term: String) -> [String] {
        term.split(separator: "\"", omittingEmptySubsequences: false).enumerated()
            .filter { $0.offset % 2 == 1 }.map { String($0.element) }
    }

    /// The subject as a whole word of the value, case aside.
    private static func hasWord(_ word: String, in value: String) -> Bool {
        var from = value.startIndex
        while let found = value.range(of: word, options: .caseInsensitive, range: from..<value.endIndex) {
            let before = found.lowerBound == value.startIndex ? nil : value[value.index(before: found.lowerBound)]
            let after = found.upperBound == value.endIndex ? nil : value[found.upperBound]
            if !(before?.isLetter ?? false || before?.isNumber ?? false), !(after?.isLetter ?? false || after?.isNumber ?? false) {
                return true
            }
            from = found.upperBound
        }
        return false
    }
}
