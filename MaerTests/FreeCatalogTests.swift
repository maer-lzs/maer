// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Pure free-catalog mappers. Language filter, duration parsing,
/// track building (cumulative offsets), archive file selection, decoders
/// against the wire corpus contract.
struct FreeCatalogTests {

    @Test("Language filter: mapped codes filter; exotic/no-match keeps everything")
    func languageFilter() {
        func book(_ lang: String) -> LibriVoxBook {
            LibriVoxBook(id: "1", title: "T", language: lang, totaltimesecs: nil,
                         url_iarchive: nil, url_librivox: nil, url_rss: nil,
                         authors: nil, sections: nil, genres: nil)
        }
        let books = [book("German"), book("English"), book("French")]
        #expect(FreeCatalog.filterByLanguages(books, codes: ["de"]).map(\.language) == ["German"])
        #expect(FreeCatalog.filterByLanguages(books, codes: ["de", "en"]).count == 2)
        // Exotic locale (no mapping) → unfiltered, an empty row would be worse.
        #expect(FreeCatalog.filterByLanguages(books, codes: ["xx"]).count == 3)
        // Mapped but zero hits → unfiltered fallback (same principle).
        #expect(FreeCatalog.filterByLanguages(books, codes: ["ja"]).count == 3)
        // `de` with ZERO German hits (LibriVox ships few new German books)
        // must fall back to unfiltered. The row shows English instead of
        // vanishing.
        let noGerman = [book("English"), book("French")]
        #expect(FreeCatalog.filterByLanguages(noGerman, codes: ["de"]).count == 2)
    }

    @Test("Durations: SS / MM:SS / H:MM:SS / plain seconds")
    func durations() {
        #expect(FreeCatalog.seconds("45") == 45)
        #expect(FreeCatalog.seconds("8:26") == 506)
        #expect(FreeCatalog.seconds("1:12:14") == 4334)
        #expect(FreeCatalog.seconds("") == nil)
        #expect(FreeCatalog.seconds(nil) == nil)
    }

    @Test("LibriVox tracks: cumulative offsets, url-less sections skipped")
    func librivoxTracks() {
        let sections: [LibriVoxBook.Section] = [
            .init(title: "One", listen_url: "https://a/1.mp3", playtime: "60"),
            .init(title: "Text only", listen_url: nil, playtime: "999"),
            .init(title: "Two", listen_url: "https://a/2.mp3", playtime: "2:00"),
        ]
        let tracks = FreeCatalog.tracks(from: sections)
        #expect(tracks.count == 2)
        #expect(tracks[0].startOffset == 0)
        #expect(tracks[1].startOffset == 60)
        #expect(tracks[1].duration == 120)
    }

    @Test("Archive tracks: 64kb rendition only, name order, encoded URLs")
    func archiveTracks() {
        let files: [ArchiveFile] = [
            .init(name: "b_02_64kb.mp3", length: "1:00", title: nil, format: nil),
            .init(name: "b_01_64kb.mp3", length: "30", title: nil, format: nil),
            .init(name: "b_01.ogg", length: "30", title: nil, format: nil),
            .init(name: "cover.jpg", length: nil, title: nil, format: nil),
        ]
        let tracks = FreeCatalog.archiveTracks(identifier: "item x", files: files)
        #expect(tracks.count == 2)
        #expect(tracks[0].contentUrl.hasSuffix("/b_01_64kb.mp3"))
        #expect(tracks[0].contentUrl.contains("item%20x"))
        #expect(tracks[1].startOffset == 30)
    }

    @Test("ISO-639-3 clause — variants ORed, unmapped codes drop, none maps → nil")
    func languageClause() {
        #expect(FreeCatalog.archiveLanguageClause(codes: ["de"])
                == "(language:\"deu\" OR language:\"ger\")")
        #expect(FreeCatalog.archiveLanguageClause(codes: ["de", "en"])
                == "(language:\"deu\" OR language:\"ger\" OR language:\"eng\")")
        #expect(FreeCatalog.archiveLanguageClause(codes: ["xx"]) == nil)
        #expect(FreeCatalog.archiveLanguageClause(codes: []) == nil)
    }

    @Test("Identifier + cover derivation from url_iarchive")
    func identifiers() {
        #expect(FreeCatalog.iarchiveIdentifier(from: "https://www.archive.org/details/art_of_war_librivox")
                == "art_of_war_librivox")
        #expect(FreeCatalog.iarchiveIdentifier(from: nil) == nil)
        #expect(FreeCatalog.archiveCoverURL(identifier: "abc")?.absoluteString
                == "https://archive.org/services/img/abc")
    }

    @Test("itunes:image extraction — one tag scan, no full parse")
    func itunesImage() {
        let rss = """
        <?xml version="1.0"?><rss><channel><title>X</title>
        <itunes:image href="https://www.archive.org/download/x/cover.jpg" />
        </channel></rss>
        """
        #expect(FeedArtworkLookup.channelImageURL(fromHead: rss)
                == URL(string: "https://www.archive.org/download/x/cover.jpg"))
        // Missing tag, malformed href, non-http scheme → nil (thumb stays).
        #expect(FeedArtworkLookup.channelImageURL(fromHead: "<rss></rss>") == nil)
        #expect(FeedArtworkLookup.channelImageURL(fromHead: "<itunes:image nohref='x'/>") == nil)
        #expect(FeedArtworkLookup.channelImageURL(fromHead: "<itunes:image href=\"ftp://x\"/>") == nil)
        #expect(FeedArtworkLookup.channelImageURL(fromHead: "<itunes:image href='https://a/c.jpg'/>") == URL(string: "https://a/c.jpg"))
    }

    @Test("artifact deny — meta items drop, real books pass")
    func artifactFilter() {
        #expect(FreeCatalog.isArtifactDoc(identifier: "cdcoverartarchive", title: nil))
        #expect(FreeCatalog.isArtifactDoc(identifier: "librivox_test_item", title: nil))
        #expect(FreeCatalog.isArtifactDoc(identifier: "x", title: "The Complete Collection Vol 1"))
        #expect(FreeCatalog.isArtifactDoc(identifier: "pride_m4b_bundle", title: nil))
        #expect(!FreeCatalog.isArtifactDoc(identifier: "art_of_war_librivox", title: "The Art of War"))
        #expect(!FreeCatalog.isArtifactDoc(identifier: nil, title: nil))
    }

    @Test("track-count plausibility bounds")
    func trackPlausibility() {
        #expect(FreeCatalog.trackCountPlausible(1))
        #expect(FreeCatalog.trackCountPlausible(200))
        #expect(!FreeCatalog.trackCountPlausible(0))
        #expect(!FreeCatalog.trackCountPlausible(201))
    }

    @Test("creator String OR Array — both decode, first leads, join for detail")
    func creatorArray() throws {
        let data = try CorpusFixture.data("creator-array", ext: "json", subdirectory: "WireCorpus")
        let docs = try ArchiveDecoder.decodePopular(data)
        #expect(docs.count == 2)
        // Array case: composer first for rows, everyone joined for the detail.
        #expect(docs[0].creator?.first == "Sergei Rachmaninoff")
        #expect(docs[0].creator?.joined == "Sergei Rachmaninoff, Philadelphia Orchestra, Eugene Ormandy")
        #expect(docs[0].title?.first == "Piano Concerto No. 2")
        // String case unchanged.
        #expect(docs[1].creator?.first == "Sun Tzu")
        // NUMBERS are a tolerated wire form now. Archive.org
        // delivers `year` as int, and the throw on it killed every archive
        // row at once. The old expectation here pinned exactly that bug.
        let numeric = Data("""
        {"response":{"docs":[{"identifier":"x","creator":42}]}}
        """.utf8)
        #expect((try? ArchiveDecoder.decodePopular(numeric))?.first?.creator?.first == "42")
        // Genuinely foreign types (bool/object) still throw. Wire discipline.
        let broken = Data("""
        {"response":{"docs":[{"identifier":"x","creator":{"a":1}}]}}
        """.utf8)
        #expect(throws: (any Error).self) { _ = try ArchiveDecoder.decodePopular(broken) }
    }

    @Test("format chain — VBR-only georgeblood plays, FLAC/thumb skipped, 64kb still first")
    func formatChain() throws {
        let data = try CorpusFixture.data("georgeblood-vbr", ext: "json", subdirectory: "WireCorpus")
        let meta = try JSONDecoder().decode(ArchiveDecoder.MetadataResponse.self, from: data)
        let tracks = FreeCatalog.archiveTracks(identifier: "78_der-rosenkavalier_gbia0000083b",
                                               files: meta.files ?? [])
        // VBR MP3 group wins (no 64/128kb rendition exists); FLAC + thumb drop.
        #expect(tracks.count == 2)
        // Real georgeblood names: spaces, brackets, hyphens. Hard-encoded,
        // nothing but unreserved characters survives raw.
        let url = try #require(tracks.first?.contentUrl)
        #expect(url == "https://archive.org/download/78_der-rosenkavalier_gbia0000083b/Der%20Rosenkavalier%20-%20Richard%20Strauss%20-%20Walzerfolge%20%28Teil%201%29-restored.mp3")
        #expect(URL(string: url) != nil)
        // 64kb stays the FIRST preference when present.
        let mixed = [
            ArchiveFile(name: "a_vbr.mp3", length: "10", title: nil, format: "VBR MP3"),
            ArchiveFile(name: "a_64kb.mp3", length: "10", title: nil, format: "64Kbps MP3"),
        ]
        #expect(FreeCatalog.preferredAudioFiles(mixed).map(\.name) == ["a_64kb.mp3"])
        // No format field at all → legacy 64kb filename fallback.
        let legacy = [ArchiveFile(name: "x_64kb.mp3", length: "5", title: nil, format: nil),
                      ArchiveFile(name: "x.png", length: nil, title: nil, format: nil)]
        #expect(FreeCatalog.preferredAudioFiles(legacy).map(\.name) == ["x_64kb.mp3"])
        // Nothing streamable → empty (plausibility gate at the call site).
        let none = [ArchiveFile(name: "x.flac", length: "5", title: nil, format: "24bit Flac")]
        #expect(FreeCatalog.preferredAudioFiles(none).isEmpty)
    }

    @Test("The shuffle draws only pages the archive search hands out, and a refusal is not an empty page")
    func shuffleStaysInReach() throws {
        // Netlabels: 61,112 measured, 12 a page. Beyond result 10,000 the
        // search refuses, so the draw ends at page 833 (9,996 results).
        #expect(CatalogShuffle.maxPage(total: 61_112, rows: 12) == 833)
        #expect(CatalogShuffle.maxPage(total: 500, rows: 12) == 41)
        #expect(CatalogShuffle.maxPage(total: 5, rows: 12) == 1)
        // The answer archive.org gives past the limit: status 200, an error,
        // no response block.
        let refused = Data(#"{"error":"[DEEP_PAGING] Requested results would exceed the deep paging limit for this service, 10000 results"}"#.utf8)
        #expect(throws: ArchiveDecoder.SearchRefusal.self) { try ArchiveDecoder.decodePopular(refused) }
        let empty = Data(#"{"response":{"numFound":0,"docs":[]}}"#.utf8)
        #expect(try ArchiveDecoder.decodePopular(empty).isEmpty)
    }

    /// Each draw of the menus, asked of a source that fails, that holds
    /// nothing, and that was cancelled: the first two reach the notice
    /// channel with their sentence under the name of what was drawn, the
    /// last says nothing. A Jamendo draw without a key has its own case in
    /// `CatalogAreaShuffleTests`.
    @MainActor
    @Test("A shuffle that starts nothing says why, under the name of what was drawn", arguments: ["music", "jamendo", "books"])
    func shuffleSaysWhy(draw: String) async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        func sentence(_ answer: Error?) async -> (said: String?, title: String?, started: Int, ofServer: Bool?) {
            let notices = PlaybackNotices(expirySeconds: 60, ablage: Ablage(directory: own.file(UUID().uuidString)))
            let coordinator = CoordinatorRig.make(provider: MockProvider(), notices: notices)
            var started = 0
            var ends = CatalogShuffle.Ends()
            ends.context = PlaybackContext()
            ends.archive = { _, _, _ in if let answer { throw answer }; return [] }
            ends.heldTracks = { _ in nil }
            ends.jamendo = { _, _, _ in if let answer { throw answer }; return [] }
            ends.albumSongs = { _ in [] }
            ends.play = { _, _, _ in started += 1 }
            switch draw {
            case "music": await CatalogShuffle.play(area: ArchiveMusicCatalog.netlabels, coordinator: coordinator, ends: ends)
            case "jamendo": await CatalogShuffle.drawJamendo(tags: [], coordinator: coordinator, ends: ends)
            default:
                await CatalogShuffle.playBook(source: .gutenberg, coordinator: coordinator,
                                              draw: { if let answer { throw answer }; return [] })
            }
            return (coordinator.loadError, notices.log.last?.title, started, notices.log.last?.namesATitleOfAudiobookshelf)
        }
        let name = switch draw {
        case "music": ArchiveMusicCatalog.netlabels.title
        case "jamendo": String(localized: "Music (Jamendo)")
        default: CatalogSource.gutenberg.title
        }
        let refused = await sentence(APIError.http(503, ""))
        #expect(refused.said == ErrorSentence.of(APIError.http(503, "")) && refused.started == 0, "a failed draw said \(refused.said ?? "nothing")")
        #expect(refused.title == name, "the notice of a failed draw names \(refused.title ?? "nothing")")
        let empty = await sentence(nil)
        #expect(empty.said == String(localized: "Shuffle found nothing to play this time. Please try again.") && empty.started == 0,
                "an empty draw said \(empty.said ?? "nothing")")
        #expect(empty.title == name, "the notice of an empty draw names \(empty.title ?? "nothing")")
        // Such a line would be hidden once another person signs in there.
        #expect(refused.ofServer == false && empty.ofServer == false, "the line of a catalogue counts as one of Audiobookshelf")
        let left = await sentence(CancellationError())
        #expect(left.said == nil && left.title == nil && left.started == 0, "a draw whose page was left said \(left.said ?? "nothing")")
    }

    @Test("A release with only a high fixed-rate MP3 still has tracks; the lowest rate wins")
    func fixedRateMP3() {
        // The shape of a netlabel release on archive.org: the MP3 original
        // at 320 kbps beside Ogg and pictures, no 64/128/VBR rendition.
        let netlabel = [
            ArchiveFile(name: "01-A.mp3", length: "100", title: nil, format: "320Kbps MP3"),
            ArchiveFile(name: "01-A.ogg", length: "100", title: nil, format: "Ogg Vorbis"),
            ArchiveFile(name: "01-A.png", length: nil, title: nil, format: "PNG"),
            ArchiveFile(name: "02-B.mp3", length: "100", title: nil, format: "320Kbps MP3"),
        ]
        #expect(FreeCatalog.preferredAudioFiles(netlabel).map(\.name) == ["01-A.mp3", "02-B.mp3"])
        let twoRates = [
            ArchiveFile(name: "a_320.mp3", length: "10", title: nil, format: "320Kbps MP3"),
            ArchiveFile(name: "a_192.mp3", length: "10", title: nil, format: "192Kbps MP3"),
        ]
        #expect(FreeCatalog.preferredAudioFiles(twoRates).map(\.name) == ["a_192.mp3"])
        // The named renditions keep their rank above any other rate.
        let withVBR = twoRates + [ArchiveFile(name: "a_vbr.mp3", length: "10", title: nil, format: "VBR MP3")]
        #expect(FreeCatalog.preferredAudioFiles(withVBR).map(\.name) == ["a_vbr.mp3"])
    }

    @Test("path-segment encoding — umlauts, apostrophes, brackets, spaces")
    func pathEncoding() {
        #expect(FreeCatalog.encodedPathSegment("Grieg - Solveig's Lied (Solvejgs sang).mp3")
                == "Grieg%20-%20Solveig%27s%20Lied%20%28Solvejgs%20sang%29.mp3")
        #expect(FreeCatalog.encodedPathSegment("Höhle der Löwen.mp3")
                == "H%C3%B6hle%20der%20L%C3%B6wen.mp3")
        #expect(FreeCatalog.encodedPathSegment("plain_64kb.mp3") == "plain_64kb.mp3")
    }

    /// The old case pinned the three-level hierarchy that the rebuild
    /// abolishes. It MOVED, it was not deleted: the new statement is
    /// that there are exactly TWO questions and no third, overriding
    /// level exists any more. No switch may show „an" and
    /// be without effect.
    @Test("two questions, no third level: source allowed and row visible")
    func activation() throws {
        let suite = "aktivierung-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }

        let quelle = ExternalSources.internetArchive
        let reihe = try #require(AppRows.row(key: "music.netlabels"))

        // Both defaults: on. And each question depends ONLY on its switch.
        #expect(ExternalSources.isAllowed(quelle, defaults: defaults))
        #expect(AppRows.isVisible(reihe, defaults: defaults))
        defaults.set(false, forKey: quelle.storageKey)
        #expect(!ExternalSources.isAllowed(quelle, defaults: defaults))
        #expect(AppRows.isVisible(reihe, defaults: defaults),
                "die Quellen-Frage hat die Reihen-Frage uebersteuert")
        defaults.set(true, forKey: quelle.storageKey)
        defaults.set(false, forKey: try #require(reihe.storageKey))
        #expect(!AppRows.isVisible(reihe, defaults: defaults))
        #expect(ExternalSources.isAllowed(quelle, defaults: defaults),
                "die Reihen-Frage hat die Quellen-Frage uebersteuert")
    }

    @Test("the gap between the two questions is named: row on, all sources off")
    func unsourcedRowIsNamed() throws {
        let reihe = try #require(AppRows.row(key: "music.jamendo"))
        // Every source off: the row stands unsourced and the titles come back.
        #expect(AppRows.unsourcedTitles(reihe, podcastIndexConfigured: false, isAllowed: { _ in false }) == ["Jamendo"])
        // Any feeding source left: no line, fewer tiles are the answer.
        #expect(AppRows.unsourcedTitles(reihe, podcastIndexConfigured: false, isAllowed: { _ in true }) == nil)
        let mehrquellig = try #require(AppRows.row(key: "home.discoverMusic"))
        #expect(AppRows.unsourcedTitles(mehrquellig, podcastIndexConfigured: false, isAllowed: { $0 == "internetArchive" }) == nil,
                "eine verbliebene Quelle traegt die Reihe weiter")
        // A row without foreign sources can never stand unsourced.
        let eigen = try #require(AppRows.row(key: "home.continue"))
        #expect(AppRows.unsourcedTitles(eigen, podcastIndexConfigured: false, isAllowed: { _ in false }) == nil)
    }

    /// The ONE write path really executes the rule: hiding a row
    /// switches off the source that is thereby unused and NAMES it;
    /// showing a row never switches anything on (the opposite direction is forbidden).
    @Test("setVisible executes the clean-up rule and names the result")
    func hidingARowRunsTheCleanupRule() throws {
        let suite = "aufraeumen-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }

        // Jamendo feeds exactly two rows. Hide the first: the source
        // stays (the second is visible). The second too: the source drops,
        // named.
        let reihen = AppRows.rows(feeding: "jamendo").filter(\.toggleable)
        try #require(reihen.count == 2)
        #expect(AppRows.setVisible(reihen[0], false, defaults: defaults, note: { _, _ in }).isEmpty)
        #expect(ExternalSources.isAllowed(ExternalSources.jamendo, defaults: defaults))
        var noted: [String: Bool] = [:]
        let gefallen = AppRows.setVisible(reihen[1], false, defaults: defaults, note: { noted[$1] = $0 })
        #expect(gefallen == ["jamendo"])
        let hidden = try #require(reihen[1].storageKey)
        #expect(noted == [hidden: false, ExternalSources.jamendo.storageKey: false], "the other devices hear: \(noted)")
        #expect(!ExternalSources.isAllowed(ExternalSources.jamendo, defaults: defaults))

        // Opposite direction: showing the row again does NOT switch the source on.
        #expect(AppRows.setVisible(reihen[0], true, defaults: defaults, note: { _, _ in }).isEmpty)
        #expect(!ExternalSources.isAllowed(ExternalSources.jamendo, defaults: defaults),
                "Reihe zeigen hat die Quellen-Wahl ueberschrieben")

        // The search edge keeps the book sources alive: all book rows
        // hidden, and librivox stays allowed, because the search (fixed
        // entry) keeps asking.
        for reihe in AppRows.rows(feeding: "librivox").filter(\.toggleable) {
            _ = AppRows.setVisible(reihe, false, defaults: defaults, note: { _, _ in })
        }
        #expect(ExternalSources.isAllowed(ExternalSources.librivox, defaults: defaults),
                "die Aufraeum-Regel ignoriert die Nicht-Reihen-Nachfrager (Suche)")

        // Radio likewise: hiding the catalog row is a
        // presentation question. The radio scope of the search (fixed entry)
        // keeps radio-browser alive; otherwise a row switch would have cost
        // the recently-heard display two jumps further on.
        if let katalog = AppRows.row(key: "radio.catalog") {
            _ = AppRows.setVisible(katalog, false, defaults: defaults, note: { _, _ in })
        }
        #expect(ExternalSources.isAllowed(ExternalSources.radioBrowser, defaults: defaults),
                "die Katalog-Reihe hat die Radio-Quelle mit abgeraeumt")
    }

    /// The ONE automatic rule: a source that no visible row
    /// needs any more goes off with it. ONLY this direction.
    @Test("a source without a visible row is reported as unused")
    func unusedSourcesAreNamed() {
        // Everything visible: nothing unused.
        #expect(AppRows.sourcesLeftUnused { _ in true }.isEmpty)
        // Nothing visible: every source with a row edge is unused,
        // but a source WITHOUT rows (enrichment like LRCLIB) is never
        // reported, because it hangs on no row.
        let alle = AppRows.sourcesLeftUnused { _ in false }
        #expect(alle.contains("jamendo"))
        #expect(!alle.contains("lrclib"),
                "eine Quelle ohne Reihen-Kante wird faelschlich abgeraeumt")
        // Only the Jamendo rows hidden: exactly Jamendo drops.
        let ohneJamendo = AppRows.sourcesLeftUnused { row in
            !row.sourceKeys.contains("jamendo")
        }
        #expect(ohneJamendo == ["jamendo"])
    }

    @Test("importer state — failed stays at ITS book, cancel is neutral, busy refuses, and a book without audio asks no server")
    @MainActor
    func importerState() async throws {
        var asked: [String] = []
        let importer = LibriVoxImporter(listing: { asked.append($0); return [] })
        #expect(!importer.busy)
        // A book without downloadable sections fails WITHOUT network: the
        // sections are judged before the server is asked for duplicates.
        let empty = LibriVoxBook(id: "42", title: "T", language: nil,
                                 totaltimesecs: nil, url_iarchive: nil,
                                 url_librivox: nil, url_rss: nil,
                                 authors: nil, sections: [], genres: nil)
        importer.start(book: empty, itemId: "lv:42", libraryId: "L", folderId: "F")
        #expect(importer.busy, "an import that has begun is not busy")
        // A second import while one runs is refused.
        importer.start(book: empty, itemId: "lv:43", libraryId: "L", folderId: "F")
        #expect(importer.activeBookId == "lv:42", "a second import took the place of the first")
        await eventually("the import of a book without audio ends") { !importer.busy }
        #expect(asked.isEmpty, "a book without audio asked the server")
        #expect(importer.phase == .failed(String(localized: "This book has no downloadable audio.")))
        #expect(importer.activeBookId == "lv:42")
        #expect(!importer.busy)
        // Retry path: reset returns to a clean idle.
        importer.reset()
        #expect(importer.activeBookId == nil)
        #expect(importer.phase == .idle, "reset must yield idle")
        // Cancel is ALWAYS neutral, never an error, also in the middle of an import.
        importer.start(book: empty, itemId: "lv:42", libraryId: "L", folderId: "F")
        importer.cancel()
        #expect(importer.phase == .idle && importer.activeBookId == nil, "cancel must yield idle")
    }

    /// The duplicate check could not list the library: no answer, so nothing
    /// is downloaded or uploaded, and the failure says so. Imported anyway,
    /// a short outage put the book on the server twice.
    @Test("if the library cannot be read, the import loads nothing and says so")
    @MainActor
    func aFailedDuplicateCheckImportsNothing() async throws {
        var asked: [String] = []
        let importer = LibriVoxImporter(listing: { asked.append($0); throw APIError.http(503, "") })
        let audio = try await BulkImportTests.Stand.start(.silent)
        defer { audio.stop(); importer.cancel() }
        let book = LibriVoxBook(id: "43", title: "Witness Book", language: nil,
                                totaltimesecs: nil, url_iarchive: nil, url_librivox: nil, url_rss: nil,
                                authors: nil,
                                sections: [LibriVoxBook.Section(title: "1",
                                                                listen_url: "http://127.0.0.1:\(audio.port)/1.mp3",
                                                                playtime: nil)],
                                genres: nil)
        importer.start(book: book, itemId: "lv:43", libraryId: "L", folderId: "F")
        await eventually("the import ends or asks for the audio") { !importer.busy || audio.requestCount > 0 }
        #expect(asked == ["L"], "the duplicate check asked \(asked)")
        #expect(audio.requestCount == 0, "a section was downloaded although the library could not be listed")
        guard case .failed(let sentence) = importer.phase else {
            Issue.record("expected .failed, got \(importer.phase)"); return
        }
        #expect(sentence == String(localized: "The library could not be reached. Check the server and try again."),
                "the failure names another cause: \(sentence)")
    }

    @Test("another user signs in while an import runs: nothing is loaded for them, and the page says why", .ownStores)
    @MainActor
    func anImportEndsWithItsAccount() async throws {
        AppStorageKeys.set("https://abs.example", for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set("anna", for: AppStorageKeys.absSignedInUser)
        let importer = LibriVoxImporter(listing: { _ in
            AppStorageKeys.set("ben", for: AppStorageKeys.absSignedInUser)
            return []
        })
        let audio = try await BulkImportTests.Stand.start(.silent)
        defer { audio.stop(); importer.cancel() }
        let book = LibriVoxBook(id: "44", title: "Witness Book", language: nil,
                                totaltimesecs: nil, url_iarchive: nil, url_librivox: nil, url_rss: nil,
                                authors: nil,
                                sections: [LibriVoxBook.Section(title: "1",
                                                                listen_url: "http://127.0.0.1:\(audio.port)/1.mp3",
                                                                playtime: nil)],
                                genres: nil)
        importer.start(book: book, itemId: "lv:44", libraryId: "L", folderId: "F")
        await eventually("the import ends or asks for the audio") { !importer.busy || audio.requestCount > 0 }
        #expect(audio.requestCount == 0, "the import goes on for the next user")
        #expect(importer.phase == .failed(ErrorSentence.of(SignInLeft())))
    }

    @Test("Fence: the import asks whose it is before the upload and before it keeps a library, a load before it shows the kept books", .needsTheSources)
    func whatWaitsAsksItsAccount() throws {
        let importer = try FetchAnswerTests.squeezedSource("Sources/Providers/LibriVoxImporter.swift")
        #expect(importer.contains("guard holds(account) else { return } phase = .uploading"))
        #expect(importer.contains("guard self.holds(account) else { return } AppStorageKeys.set(library.id"))
        let library = try FetchAnswerTests.squeezedSource("Sources/ViewModels/LibraryViewModel.swift")
        #expect(library.contains("await DownloadManager.shared.ensureScanned() guard turn == serverTurn else { return isLoadingMore = false }"),
                "the books of the server before are shown")
    }

    /// The genre axis was DEAD WOOD: the API
    /// delivers genres, but LibriVoxBook did not decode them, the provider
    /// set nil in seven places, the filter bar never rendered. A field
    /// that is set to nil everywhere drops out again at the next rebuild
    /// without anything turning red. This test proves on the REAL corpus
    /// that at least one genre makes it through to the LibraryItem.
    @MainActor
    @Test("Genres come through to the LibraryItem (LibriVox corpus)")
    func genresReachTheItem() throws {
        let data = try CorpusFixture.data("librivox-genres", ext: "json", subdirectory: "WireCorpus")
        let books = try LibriVoxDecoder.decodeFeed(data)
        let withGenres = books.first { !($0.genres ?? []).isEmpty }
        let book = try #require(withGenres, "corpus must contain a book with genres")

        let own = try OwnFolder()
        defer { own.remove() }
        let item = FreeCatalogProvider(ablage: Ablage(directory: own.url)).remember(book: book)
        let genres = try #require(item.media?.metadata?.genres)
        #expect(!genres.isEmpty)
        // The epoch entry stays in. The axis filters it, not the transport.
        #expect(genres.allSatisfy { !$0.isEmpty })
    }

    /// archive.org delivers
    /// `year` as a NUMBER; the string-only tolerance threw typeMismatch and
    /// killed ALL archive rows at once. Live fixture, not hand-built.
    @Test("Numeric year decodes (the type that killed every archive row)")
    func numericYearDecodes() throws {
        let data = try CorpusFixture.data("archive-year-numeric", ext: "json", subdirectory: "WireCorpus")
        let docs = try ArchiveDecoder.decodePopular(data)
        #expect(!docs.isEmpty)
        // At least one year comes through as a string value.
        #expect(docs.contains { !($0.year?.values.isEmpty ?? true) })
        // And the term scale can calculate with it.
        if let year = docs.compactMap({ $0.year?.first }).first {
            #expect(Int(year.prefix(4)) != nil)
        }
    }

    @Test("Decoders throw on the wire corpus (no silent empty rows)")
    func decodersThrow() throws {
        for (name, ext) in [("portal", "html"), ("half", "json"), ("empty", "json")] {
            let data = try CorpusFixture.data(name, ext: ext, subdirectory: "WireCorpus")
            #expect(throws: (any Error).self) { _ = try LibriVoxDecoder.decodeFeed(data) }
            #expect(throws: (any Error).self) { _ = try ArchiveDecoder.decodePopular(data) }
            #expect(throws: (any Error).self) { _ = try JamendoDecoder.decodeTracks(data) }
        }
    }

    @Test("a catalog title without a title from the source is called „Ohne Titel“, never its id")
    func anUntitledTitleIsNeverItsIdentifier() {
        let untitled = String(localized: "Untitled")
        #expect(FreeCatalog.shownTitle(nil, itemId: "lva:x") == untitled)
        #expect(FreeCatalog.shownTitle("  ", itemId: "jam:1") == untitled)
        // Measured at archive.org: the item titled with the code its identifier ends in.
        #expect(FreeCatalog.shownTitle("HeiadV6YHLI", itemId: "lva:truyenmp3-HeiadV6YHLI") == untitled)
        #expect(FreeCatalog.shownTitle("truyenmp3-HeiadV6YHLI", itemId: "lva:truyenmp3-HeiadV6YHLI") == untitled)
        #expect(FreeCatalog.shownTitle("HeiadV6YHLI", itemId: "lva:truyenmp3-HeiadV6YHLI#2") == untitled, "a song of it")
        #expect(FreeCatalog.shownTitle("1342", itemId: "gut:1342") == untitled)
        // Titles that only resemble their identifier stay.
        #expect(FreeCatalog.shownTitle("Hamlet", itemId: "lva:hamlet_1603") == "Hamlet")
        #expect(FreeCatalog.shownTitle("1984", itemId: "lva:orwell-1984") == "1984")
        #expect(FreeCatalog.shownTitle("Side A2", itemId: "lva:record-A2") == "Side A2")
        #expect(FreeCatalog.shownTitle(" Struwwelpeter ", itemId: "lv:42") == "Struwwelpeter")
    }

    @Test("every path into the catalog gives a title without a title the same replacement, and it does not travel along")
    @MainActor func everyIntakeNamesTheUntitled() async throws {
        let untitled = String(localized: "Untitled")
        let own = try OwnFolder()
        defer { own.remove() }
        let provider = FreeCatalogProvider(ablage: Ablage(directory: own.url))
        func doc(_ identifier: String, _ title: String?) -> ArchivePopularDoc {
            ArchivePopularDoc(identifier: identifier, title: title.map { ArchiveStringList([$0]) }, creator: nil,
                              downloads: nil, runtime: nil, licenseurl: nil, year: nil, subject: nil)
        }
        #expect(provider.remember(popular: doc("truyenmp3-HeiadV6YHLI", "HeiadV6YHLI"))?.title == untitled)
        #expect(provider.remember(popular: doc("witness-untitled-archive", nil))?.title == untitled)
        #expect(provider.remember(popular: doc("gut:777002", nil))?.title == untitled, "a stock title")
        #expect(provider.remember(popular: doc("witness-titled", "Der Zauberlehrling"))?.title == "Der Zauberlehrling")
        let book = LibriVoxBook(id: "witness-untitled", title: nil, language: nil, totaltimesecs: nil,
                                url_iarchive: nil, url_librivox: nil, url_rss: nil,
                                authors: nil, sections: nil, genres: nil)
        #expect(provider.remember(book: book).title == untitled)
        let gutenberg = GutenbergDecoder.Book(id: 777_003, title: nil, authors: nil, languages: nil,
                                              formats: ["audio/mpeg": "https://www.gutenberg.org/files/777003/mp3/777003-01.mp3"], subjects: nil)
        #expect(provider.remember(gutenberg: gutenberg, includingMusic: true)?.title == untitled, "a work of the live list")
        let music = CatalogStockEntry(id: "gut:777004", title: "777004", creator: nil, subjects: [], downloads: nil,
                                      licenseurl: nil, year: nil, music: true)
        #expect(provider.remember(gutenbergMusic: music)?.title == untitled, "a music work of the stock")
        let recording = MusopenCatalog.Recording(pageId: 777_005, title: " ", artistHTML: nil, duration: 60, licence: .publicDomain,
                                                 audioURL: URL(string: "https://upload.example.invalid/a.ogg")!, pageURL: nil)
        #expect(provider.remember(recording: recording)?.title == untitled, "a recording of Musopen")
        let track = JamendoTrack(id: "777006", name: nil, artist_name: nil, image: nil,
                                 audio: "https://x.example.invalid/a.mp3", shareurl: nil, duration: 60)
        #expect(provider.remember(track: track)?.title == untitled, "a track of Jamendo")
        provider.fetchJamendoTrack = { _ in track }
        #expect(try await provider.fetchItemDetail(itemId: "jam:777006").media.metadata?.title == untitled, "the opened title")
        // Each device names it in its own language; the snapshot carries no name.
        #expect(SyncCarried.usableTitle(untitled, for: "lva:truyenmp3-HeiadV6YHLI") == nil)
        #expect(SyncCarried.usableTitle("Untitled", for: "lva:truyenmp3-HeiadV6YHLI") == nil)
    }

    /// The head a series page shows before its parts are read. That the page
    /// takes it is a fence over the tree.
    @Test("the quick head of a series page names a title without a title the same, and keeps what the source states")
    func theQuickHeadNamesTheUntitled() throws {
        func head(_ json: String, itemId: String) throws -> LibraryItemMetadata? {
            let meta = try JSONDecoder().decode(ArchiveDecoder.MetadataResponse.Meta.self, from: Data(json.utf8))
            let head = ArchiveSeriesPage.quickHead(meta, itemId: itemId)
            #expect(head.id == itemId)
            return head.media.metadata
        }
        let untitled = String(localized: "Untitled")
        #expect(try head("{}", itemId: "lva:witness")?.title == untitled)
        #expect(try head(#"{"title":"HeiadV6YHLI"}"#, itemId: "lva:truyenmp3-HeiadV6YHLI")?.title == untitled, "an identifier shown as a title")
        let stated = try head(#"{"title":"Der Zauberlehrling","creator":"Goethe","description":"Ein Gedicht"}"#, itemId: "lva:witness")
        #expect(stated?.title == "Der Zauberlehrling" && stated?.authorName == "Goethe" && stated?.description == "Ein Gedicht")
        #expect(try head(#"{"title":"Yours Truly, Johnny Dollar - Single Episodes"}"#, itemId: "lva:witness")?.title == "Yours Truly, Johnny Dollar",
                "the head names the collection, the page the work")
        // The detail that replaces the head takes the first title and repairs the creator.
        let doubled = try head(#"{"title":["Der Zauberlehrling","The Apprentice"],"creator":"GÃ¶the"}"#, itemId: "lva:witness")
        #expect(doubled?.title == "Der Zauberlehrling" && doubled?.authorName == "Göthe",
                "the head shows \(doubled?.title ?? "nothing") by \(doubled?.authorName ?? "nobody") until its parts are read")
    }
}

/// The free-audiobook row's SELECTION (per-language
/// popularity, interleaved) and the card's runtime line.
struct FreeCatalogSelectionTests {
    @Test("runtime strings parse tolerantly; nonsense stays nil")
    func runtimeParsing() {
        #expect(FreeCatalog.runtimeSeconds("4:55:03") == Double(4 * 3600 + 55 * 60 + 3))
        #expect(FreeCatalog.runtimeSeconds("2:50") == Double(2 * 60 + 50))
        // Measured on archive.org: a dot instead of the last colon occurs.
        #expect(FreeCatalog.runtimeSeconds("16:31.09") == Double(16 * 3600 + 31 * 60 + 9))
        // A wrong duration is worse than none.
        #expect(FreeCatalog.runtimeSeconds(nil) == nil)
        #expect(FreeCatalog.runtimeSeconds("") == nil)
        #expect(FreeCatalog.runtimeSeconds("unknown") == nil)
        #expect(FreeCatalog.runtimeSeconds("1:75:00") == nil)   // minutes > 59
        #expect(FreeCatalog.runtimeSeconds("12") == nil)        // no separator
        #expect(FreeCatalog.runtimeSeconds("0:00") == nil)      // zero is no runtime
    }

    @Test("per-language results interleave fairly, dedupe, and respect the limit")
    func interleave() {
        let de = ["de1", "de2", "de3"]
        let en = ["en1", "en2", "en3", "en4"]
        let out = FreeCatalog.interleaveByLanguage([de, en], limit: 6) { $0 }
        // Fair round-robin: no language may open the row alone.
        #expect(out == ["de1", "en1", "de2", "en2", "de3", "en3"])
        // The limit caps, the leftovers of the longer list trail.
        #expect(FreeCatalog.interleaveByLanguage([de, en], limit: 8) { $0 }.count == 7)
        // Same identifier in two languages appears once.
        #expect(FreeCatalog.interleaveByLanguage([["x", "a"], ["x", "b"]], limit: 4) { $0 }
                == ["x", "a", "b"])
        // An empty language never blocks the round.
        #expect(FreeCatalog.interleaveByLanguage([[], en], limit: 2) { $0 } == ["en1", "en2"])
        #expect(FreeCatalog.interleaveByLanguage([[String]](), limit: 3) { $0 }.isEmpty)
    }

    @Test("the ring reads the import phase; terminal states end it")
    func ringFraction() {
        #expect(LibriVoxImporter.ringFraction(.downloading(section: 1, of: 4)) == 0.25)
        #expect(LibriVoxImporter.ringFraction(.downloading(section: 4, of: 4)) == 1)
        // Guard against a nonsense total instead of dividing by zero.
        #expect(LibriVoxImporter.ringFraction(.downloading(section: 1, of: 0)) == -1)
        // Indeterminate phases keep the ring spinning honestly.
        #expect(LibriVoxImporter.ringFraction(.checking) == -1)
        #expect(LibriVoxImporter.ringFraction(.uploading) == -1)
        // No frozen ring: cancel/idle and every terminal state end it.
        #expect(LibriVoxImporter.ringFraction(.idle) == nil)
        #expect(LibriVoxImporter.ringFraction(.done) == nil)
        #expect(LibriVoxImporter.ringFraction(.duplicate(existingTitle: "X")) == nil)
        #expect(LibriVoxImporter.ringFraction(.failed("x")) == nil)
    }

    @Test("runtime from the item file list — largest format group wins")
    func runtimeFromFiles() {
        // The measured shape: only ONE derivative set carries lengths, the
        // others ship without. Ogg and MP3 both complete ⇒ same total.
        let files: [(format: String?, length: String?)] = [
            (format: "128Kbps MP3", length: "1573.21"),
            (format: "128Kbps MP3", length: "1573.00"),
            (format: "VBR MP3", length: nil),
            (format: "64Kbps MP3", length: nil),
            (format: "JPEG", length: nil),
        ]
        #expect(FreeCatalog.runtimeSeconds(fromFiles: files) == 3146.21)
        // Nothing usable ⇒ nil (and the caller must not book that as a
        // finding if the fetch itself failed).
        #expect(FreeCatalog.runtimeSeconds(fromFiles: [(format: "JPEG", length: nil)]) == nil)
        #expect(FreeCatalog.runtimeSeconds(fromFiles: []) == nil)
        // "MM:SS" lengths occur on some derivatives.
        #expect(FreeCatalog.fileLength("2:30") == 150)
        #expect(FreeCatalog.fileLength("1573.21") == 1573.21)
        #expect(FreeCatalog.fileLength("nonsense") == nil)
    }

    /// The raw values of archive.org's `length` as measured on three items
    /// (a LibriVox book, a 78 rpm record): plain seconds with a fraction and
    /// "MM:SS". A dot is the fraction of the last place, so the track list
    /// and the runtime of the card read one file the same.
    @Test("the length of an archive.org file: measured raw values, the dot is a fraction, both paths read the same")
    func oneReaderOfAFileLength() throws {
        #expect(FreeCatalog.fileLength("640.61") == 640.61)
        #expect(FreeCatalog.fileLength("10:40") == 640)
        #expect(FreeCatalog.fileLength("195.44") == 195.44)
        #expect(FreeCatalog.fileLength("03:15") == 195)
        #expect(FreeCatalog.fileLength("1:02:03") == 3723)
        let dotted = try #require(FreeCatalog.fileLength("16:31.09"))
        #expect(abs(dotted - 991.09) < 0.001, "a dot read as a separator: \(dotted)")
        #expect(FreeCatalog.fileLength("0") == nil && FreeCatalog.fileLength(nil) == nil && FreeCatalog.fileLength("") == nil)
        #expect(FreeCatalog.fileLength("10:75") == nil && FreeCatalog.fileLength("1:75:00") == nil, "a place above 59 is no duration")
        // The runtime of the whole item keeps its own reading of a typed text.
        #expect(FreeCatalog.runtimeSeconds("16:31.09") == Double(16 * 3600 + 31 * 60 + 9))
        let card = FreeCatalog.runtimeSeconds(fromFiles: [(format: "VBR MP3", length: "16:31.09")]) ?? 0
        #expect(abs(card - 991.09) < 0.001, "the card reads the file length another way: \(card)")
        // The track list reads it the same, and the next part starts there.
        let tracks = FreeCatalog.archiveTracks(identifier: "record", files: [
            ArchiveFile(name: "a1.mp3", length: "16:31.09", title: nil, format: "VBR MP3"),
            ArchiveFile(name: "a2.mp3", length: "640.61", title: nil, format: "VBR MP3"),
        ])
        try #require(tracks.count == 2)
        #expect(abs((tracks[0].duration ?? 0) - 991.09) < 0.001, "the track list reads the file length another way: \(tracks[0].duration ?? 0)")
        #expect(abs((tracks[1].startOffset ?? 0) - 991.09) < 0.001 && tracks[1].duration == 640.61)
    }

    @Test("a write leaves out what no longer answers, with a rolling span too: an entry past its span goes")
    func aWriteDropsWhatNoLongerAnswers() throws {
        let suite = "resolution-prune-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ResolutionCacheStore<Double>(key: "pruneRuntimes")
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        store.store(.found(1), for: "old", defaults: defaults, now: start)
        store.store(.absent, for: "none", defaults: defaults, now: start)
        store.store(.found(2), for: "ruled", rule: "rule-1", defaults: defaults, now: start)
        store.store(.found(3), for: "new", rule: "rule-2", defaults: defaults, now: start.addingTimeInterval(31 * 24 * 3600))
        let raw = try #require(defaults.data(forKey: "pruneRuntimes"))
        let kept = try JSONDecoder().decode([String: ResolutionCacheStore<Double>.Stored].self, from: raw)
        #expect(kept["old"] == nil, "an entry past its span stayed in the blob for good")
        #expect(kept["none"] == nil)
        #expect(kept["ruled"] == nil)
        #expect(kept["new"] != nil)
    }

    @Test("the shared resolution cache never stores a FAILED lookup")
    func resolutionCacheRule() {
        let suite = "resolution-cache-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ResolutionCacheStore<Double>(key: "testRuntimes")

        #expect(store.store(.found(1234), for: "a", defaults: defaults))
        #expect(store.store(.absent, for: "b", defaults: defaults))
        // The rule that cost every radio logo once: a failure is not a finding.
        #expect(!store.store(.failed, for: "c", defaults: defaults))

        let loaded = store.load(defaults: defaults)
        #expect(loaded["a"] == 1234)
        #expect(loaded["b"] == Double?.none)   // known-absent, cached
        #expect(loaded["c"] == nil)            // never stored at all
        #expect(loaded.count == 2)

        // TTLs: the negative expires earlier than the positive.
        let later = Date().addingTimeInterval(8 * 24 * 3600)
        let afterNegativeTTL = store.load(defaults: defaults, now: later)
        #expect(afterNegativeTTL["a"] == 1234)
        #expect(afterNegativeTTL.keys.contains("b") == false)
    }

    @Test("the cover-cache cap adapts to free space, within bounds")
    func adaptiveCacheCap() {
        let mb: Int64 = 1024 * 1024
        // Roomy device: 5 % of 40 GB = 2 GB ⇒ clamped to the 500 MB ceiling.
        #expect(ImageCache.cacheCapBytes(freeBytes: 40 * 1024 * mb) == 500 * mb)
        // Middle ground: 5 % of 6 GB ≈ 307 MB. Used as is.
        let sixGB = 6 * 1024 * mb
        #expect(ImageCache.cacheCapBytes(freeBytes: sixGB) == Int64(Double(sixGB) * 0.05))
        // Nearly full device: the floor keeps the cache usable.
        #expect(ImageCache.cacheCapBytes(freeBytes: 500 * mb) == 150 * mb)
        #expect(ImageCache.cacheCapBytes(freeBytes: 0) == 150 * mb)
        // Nonsense input cannot produce a negative cap.
        #expect(ImageCache.cacheCapBytes(freeBytes: -1) == 150 * mb)
        // The old fixed value sits between floor and ceiling. The change is
        // an ADJUSTMENT, not a new regime.
        #expect(ImageCache.cacheCapBytes(freeBytes: 40 * 1024 * mb) > 200 * mb)
    }

    @Test("the junk meta item stays filtered (Librivox M4b collection)")
    func junkStaysFiltered() {
        #expect(FreeCatalog.isArtifactDoc(identifier: "librivox_m4b_collection",
                                          title: "Librivox M4b Collection Audiobooks Main"))
    }
}

/// The feed's CHANNEL artwork. Read from the head, never from an
/// episode (the first episode's cover must not masquerade as the show's).
struct FeedArtworkLookupTests {
    @Test("itunes:image on channel level wins; the episode image never does")
    func channelBeatsEpisode() {
        let head = """
        <rss><channel><title>hr2 Hörspiel</title>
        <itunes:image href="https://static.hr.de/podcast_bilder/hr2_Hoerspiel.jpg"/>
        <item><title>Folge</title>
        <itunes:image href="https://cdn.example/episode-cover.jpg"/></item>
        """
        #expect(FeedArtworkLookup.channelImageURL(fromHead: head)?.absoluteString
                == "https://static.hr.de/podcast_bilder/hr2_Hoerspiel.jpg")
    }

    @Test("an EPISODE-only image is not the show's artwork")
    func episodeOnlyIsNoHit() {
        let head = """
        <rss><channel><title>Feed</title>
        <item><itunes:image href="https://cdn.example/episode.jpg"/></item>
        """
        #expect(FeedArtworkLookup.channelImageURL(fromHead: head) == nil)
    }

    @Test("plain RSS <image><url> is accepted; escaped ampersands survive")
    func rssImageAndEscaping() {
        let rss = """
        <rss><channel><image><url>https://img.br.de/cover.jpeg?fm=jpg&amp;w=1800</url></image>
        <item></item>
        """
        #expect(FeedArtworkLookup.channelImageURL(fromHead: rss)?.absoluteString
                == "https://img.br.de/cover.jpeg?fm=jpg&w=1800")
        // Single quotes and attribute order vary between broadcasters.
        let single = "<channel><itunes:image type='image/jpeg' href='https://orf.at/c.jpg'/>"
        #expect(FeedArtworkLookup.channelImageURL(fromHead: single)?.absoluteString
                == "https://orf.at/c.jpg")
    }

    @Test("no image, non-http and junk stay nil (a wrong cover is worse than none)")
    func misses() {
        #expect(FeedArtworkLookup.channelImageURL(fromHead: "<rss><channel><title>x</title>") == nil)
        #expect(FeedArtworkLookup.channelImageURL(fromHead: "") == nil)
        #expect(FeedArtworkLookup.channelImageURL(
            fromHead: "<channel><itunes:image href=\"javascript:alert(1)\"/>") == nil)
        #expect(FeedArtworkLookup.channelImageURL(
            fromHead: "<channel><itunes:image/>") == nil)
    }
}

/// Container feeds in work order. Pure recognition, contiguous
/// blocks, ascending inside, single pieces untouched.
struct PodcastWorkOrderTests {
    /// The cases live in `Fixtures/Shared/abos/work-order.json`, read by
    /// Swift and Kotlin alike: part patterns of the real feeds, the folded
    /// stem, blocks ascending at the block's own place, the density gate,
    /// oldest-first, and the eyebrow.
    nonisolated static let order = SharedCases.cases("work-order")

    @Test("shared cases: work-order carries nineteen cases")
    func orderCasesLoaded() {
        #expect(Self.order.count == 19)
    }

    @Test("a show that numbers its own episodes is no container: its list keeps the order it came in", arguments: [
        ["Name Folge 412: C", "Name Folge 411: B", "Name Folge 410: A"],
        ["Name Folge 3: C", "Trailer", "Name Folge 2: B", "Name Folge 1: A"],
    ])
    func aNumberedShowKeepsItsOrder(titles: [String]) {
        #expect(PodcastWorkOrder.ordered(titles) { $0 } == titles)
        #expect(PodcastWorkOrder.ordered(titles.reversed()) { $0 } == titles.reversed())
    }

    @Test("a feed that is one work in parts stands in the order of the work, also without a total")
    func oneWorkAloneStandsInItsOrder() {
        #expect(PodcastWorkOrder.ordered(["Buch Teil 3", "Buch Teil 2: Das Meer", "Buch Teil 1"]) { $0 }
                == ["Buch Teil 1", "Buch Teil 2: Das Meer", "Buch Teil 3"])
    }

    @Test("two works without a total are still two works, each in its order")
    func worksWithoutATotalStayWorks() {
        #expect(PodcastWorkOrder.ordered(["A Teil 2", "B Teil 2", "A Teil 1", "B Teil 1"]) { $0 }
                == ["A Teil 1", "A Teil 2", "B Teil 1", "B Teil 2"])
    }

    @Test("shared cases: PodcastWorkOrder answers per case as the file says", arguments: order)
    func order(_ c: SharedCase) throws {
        switch c.ask {
        case "part":
            let part = PodcastWorkOrder.part(fromTitle: try #require(c.value("input").string))
            if let expect = c["expect"], !expect.isNull {
                #expect(part?.index == expect["index"]?.int && part?.total == expect["total"]?.int, "\(c.slug)")
            } else {
                #expect(part == nil, "\(c.slug)")
            }
        case "sameStem":
            let titles = try #require(c.value("input").strings)
            try #require(titles.count == 2)
            // Two titles that are no part share no work: nil against nil is
            // not "the same stem".
            let same: Bool
            if let a = PodcastWorkOrder.part(fromTitle: titles[0]), let b = PodcastWorkOrder.part(fromTitle: titles[1]) {
                same = a.stem == b.stem
            } else {
                same = false
            }
            #expect(same == c["expect"]?.bool, "\(c.slug)")
        case "ordered":
            let titles = try #require(c.value("input").strings)
            let newestFirst = try #require(c.value("newestFirst").bool)
            #expect(PodcastWorkOrder.ordered(titles) { $0 } == c["expect"]?.strings, "\(c.slug)")
        case "density":
            let density = PodcastWorkOrder.partDensity(titles: try #require(c.value("input").strings))
            let side = density < PodcastWorkOrder.containerThreshold ? "below" : "above"
            #expect(side == c["expect"]?.string, "\(c.slug)")
        case "eyebrow":
            let input = try c.value("input")
            #expect(PodcastWorkOrder.eyebrow(author: input["author"]?.string, showTitle: input["showTitle"]?.string)
                    == c["expect"]?.string, "\(c.slug)")
        default:
            Issue.record("\(c.slug): unknown ask \(c.ask)")
        }
    }
}

/// The two catalog pages' genre axes. Chip → chart ids (derived
/// from what the charts CONTAIN) and LibriVox genres → browsable shelves.
struct CatalogGenreAxisTests {
    @Test("radio-play chips map to the measured charts; True Crime stays out")
    func hoerspielChips() {
        let byKey = Dictionary(uniqueKeysWithValues:
            CatalogGenreAxis.hoerspielChips.map { ($0.key, $0.genreIds) })
        // Krimi rides DRAMA: that chart is headed by ARD Radio Tatort and
        // Kriminalhörspiel. True Crime (1488) is documentary. Including it
        // would fill the chip with the wrong genre.
        #expect(byKey["krimi"] == [1484])
        #expect(!CatalogGenreAxis.hoerspielChips.contains { $0.genreIds.contains(1488) })
        #expect(byKey["scifi"] == [1485])
        #expect(byKey["komoedie"] == [1486])
        // Literature bundles two charts (plays in Fiction, readings in Books).
        #expect(byKey["literatur"] == [1483, 1482])
        #expect(byKey["kinder"] == [1305])
        // Every chip has at least one chart, keys are unique.
        #expect(CatalogGenreAxis.hoerspielChips.allSatisfy { !$0.genreIds.isEmpty })
        #expect(Set(CatalogGenreAxis.hoerspielChips.map(\.key)).count
                == CatalogGenreAxis.hoerspielChips.count)
    }

    /// The LibriVox genre path has fallen (two identifiers for
    /// the same titles would be two truths). The BEHAVIOR lives on in the
    /// ONE subject axis, and that covers both spelling families. The
    /// case therefore moves along, instead of vanishing with the function.
    @Test("Genres fold onto shelves; EPOCHS never become one")
    func genresFoldOntoShelves() {
        #expect(CatalogGenreAxis.shelves(forSubjects: ["Literary Fiction"]) == ["fiction"])
        #expect(CatalogGenreAxis.shelves(forSubjects: ["Detective Fiction"]) == ["crime"])
        // The measured mix: genre AND epoch in one field. The epoch drops,
        // so no year ends up between the shelves.
        #expect(CatalogGenreAxis.shelves(forSubjects: ["Published 1800-1900"]).isEmpty)
        #expect(CatalogGenreAxis.shelves(
            forSubjects: ["Published 1800-1900", "Science Fiction"]) == ["scifi"])
        // Unknown stays unknown. No guessing.
        #expect(CatalogGenreAxis.shelves(forSubjects: ["Völlig Unbekannt"]).isEmpty)
        #expect(CatalogGenreAxis.shelves(forSubjects: []).isEmpty)
        // Several genres → several shelves, deduped and in BROWSE order
        // (not in the order the source happened to list them).
        let many = CatalogGenreAxis.shelves(
            forSubjects: ["Poetry", "Detective Fiction", "Literary Fiction", "Poetry"])
        #expect(many == ["fiction", "crime", "poetry"])
        // Case and whitespace tolerance (sources are inconsistent).
        #expect(CatalogGenreAxis.shelves(forSubjects: ["  SCIENCE FICTION "]) == ["scifi"])
    }

    @Test("licence labels stay honest — no blanket 'public domain'")
    func licenceLabels() {
        #expect(FreeCatalog.licenceLabel("http://creativecommons.org/licenses/by-nc-nd/2.5/")
                == "CC BY-NC-ND")
        #expect(FreeCatalog.licenceLabel("http://creativecommons.org/licenses/by-nc-sa/3.0/us/")
                == "CC BY-NC-SA")
        // An uploader's PD DECLARATION names its source. The plain
        // "Public domain" stays reserved for our term-based derivation.
        #expect(FreeCatalog.licenceLabel("http://creativecommons.org/licenses/publicdomain/")
                == String(localized: "Public domain (per source)"))
        // A form that we cannot READ is not shown raw:
        // the capsule carried "https://truyendo…" as a rights statement on the device.
        // It now says the same as a missing statement, because for the
        // reader it is the same. Neither a URL nor "frei".
        #expect(FreeCatalog.licenceLabel("https://example.org/some-licence")
                == FreeCatalog.unstatedRights)
        // Mojibake that the SOURCE stored (30 archive titles
        // carry it themselves): reversed exactly, never guessed.
        #expect(FreeCatalog.repairedMojibake("FranÃ§ois le Champi") == "François le Champi")
        #expect(FreeCatalog.repairedMojibake("FranÃ§ois IÃ«r & les chÃ¢teaux")
                == "François Iër & les châteaux")
        // Clean text stays untouched, even with a real Ã in it.
        #expect(FreeCatalog.repairedMojibake("François le Champi") == "François le Champi")
        #expect(FreeCatalog.repairedMojibake("Ã") == "Ã")
        #expect(FreeCatalog.repairedMojibake("Plain Title") == "Plain Title")
        // And the author twin of the same class: a URL is no name.
        #expect(FreeCatalog.displayableAuthor("http://sites.google.com/x") == nil)
        #expect(FreeCatalog.displayableAuthor("www.truyendocviet.com") == nil)
        #expect(FreeCatalog.displayableAuthor("  Jules Verne ") == "Jules Verne")
        #expect(FreeCatalog.displayableAuthor("") == nil)
        // A missing statement no longer stays silent. It is itself a
        // piece of information. And explicitly no claim about the rights.
        #expect(FreeCatalog.licenceLabel(nil) == FreeCatalog.unstatedRights)
        #expect(FreeCatalog.licenceLabel("") == FreeCatalog.unstatedRights)
    }

    @Test("the track bound is a parameter — series bundles are the unit there")
    func trackCaps() {
        // The measured reality: Gunsmoke 487, Suspense 911 episodes per item.
        #expect(!FreeCatalog.trackCountPlausible(487))
        #expect(FreeCatalog.trackCountPlausible(487, cap: FreeCatalog.seriesTrackCap))
        #expect(FreeCatalog.trackCountPlausible(911, cap: FreeCatalog.seriesTrackCap))
        // The default guard against ACCIDENTAL bundles is unchanged…
        #expect(FreeCatalog.trackCountPlausible(200))
        #expect(!FreeCatalog.trackCountPlausible(201))
        // …and even the higher bound is not unlimited.
        #expect(!FreeCatalog.trackCountPlausible(1_001, cap: FreeCatalog.seriesTrackCap))
        #expect(!FreeCatalog.trackCountPlausible(0, cap: FreeCatalog.seriesTrackCap))
    }

    @Test("the bound of an archive title from its own collections: one answer for the detail and the songs of an album")
    func anArchiveTitlesBoundComesFromItsCollections() {
        let series = ["oldtimeradio", "radioprograms"], plain = ["librivoxaudio"]
        for (count, inSeries, elsewhere) in [(0, false, false), (1, true, true), (200, true, true), (201, true, false),
                                             (1_000, true, false), (1_001, false, false)] {
            #expect(FreeCatalog.archiveTrackCountPlausible(count, collections: series) == inSeries, "\(count) in a series")
            #expect(FreeCatalog.archiveTrackCountPlausible(count, collections: plain) == elsewhere, "\(count) elsewhere")
            #expect(FreeCatalog.archiveTrackCountPlausible(count, collections: []) == elsewhere, "\(count) without collections")
        }
    }

    @Test("Gutenberg path filter — readings in, music examples out")
    func gutenbergAudiobookFilter() {
        // Measured on the full stock: readings live under /mp3/ (885) and
        // /<id>-m/ (184); music examples inside scholarly texts under
        // /<id>-h/audio/ (the 6 outliers) would go wrong in a book row.
        #expect(FreeCatalog.isGutenbergAudiobook("https://www.gutenberg.org/files/26471/mp3/26471-01.mp3"))
        #expect(FreeCatalog.isGutenbergAudiobook("https://www.gutenberg.org/files/19942/19942-m/19942-m-01.mp3"))
        #expect(!FreeCatalog.isGutenbergAudiobook("https://www.gutenberg.org/files/68074/68074-h/audio/mus196.mp3"))
        #expect(!FreeCatalog.isGutenbergAudiobook("https://www.gutenberg.org/files/60165/60165-h/audio/p0288.mp3"))
    }

    /// Broadcaster rule AND form category. The cases below are
    /// real measurements. On the left four shows that all carry `Drama`/`Fiction`,
    /// on the right four broadcaster hits of the same rule that are NOT
    /// radio plays. Without the form gate a sports show would stand in the
    /// radio-play row.
    @Test("the form gate keeps the broadcaster's news out of the radio-play row")
    func oerrFormGate() {
        // Real radio-play shows (measured, gb storefront):
        for real in [["Drama", "Podcasts", "Fiction"], ["Fiction"], ["Drama"]] {
            #expect(OERRCuration.isFiction(categories: real))
        }
        // Real false hits of the broadcaster rule (measured, au/ca/nz):
        for wrong in [["Sport", "Podcasts"],                  // ABC AFL Daily
                      ["News", "Podcasts"],                   // Checkpoint, Front Burner
                      ["Society & Culture", "Podcasts"],      // Q with Tom Power
                      ["Religion & Spirituality", "Podcasts"],// Soul Search
                      ["Kids & Family", "Podcasts"],          // It Takes A Village
                      ["Podcasts"]] {                         // Best of ABC Sport Podcast
            #expect(!OERRCuration.isFiction(categories: wrong))
        }
        // No categories ⇒ form UNKNOWN ⇒ do not take in (the same
        // line as for an unknown rights situation).
        #expect(!OERRCuration.isFiction(categories: nil))
        #expect(!OERRCuration.isFiction(categories: []))
    }

    @Test("broadcasters carry their own search terms, others keep the language term")
    func oerrBroadcasterSearchTerms() {
        let all = OERRCuration.broadcasters
        let abc = all.first { $0.country == .australia }
        #expect(!(abc?.searchTerms.isEmpty ?? true),
                "au/ca/nz need own terms - the language term drama finds only the BBC there")
        // German broadcasters are found by the language term and must NOT
        // have been touched by the per-country terms.
        let de = all.filter { $0.language == "de" }
        #expect(!de.isEmpty)
        #expect(de.allSatisfy { $0.searchTerms.isEmpty })
    }

    @Test("LibriVox compilations are excluded — no content twice")
    func libriVoxDuplicateFilter() {
        func doc(_ id: String, title: String = "T", creator: String = "C") -> ArchivePopularDoc {
            ArchivePopularDoc(identifier: id, title: ArchiveStringList([title]),
                              creator: ArchiveStringList([creator]), downloads: 1,
                              runtime: nil, licenseurl: "http://creativecommons.org/licenses/by/4.0/",
                              year: nil, subject: nil)
        }
        // The measured example that slips through NOT collection:librivoxaudio.
        #expect(!FreeCatalog.isNotLibriVoxDuplicate(doc("LibriVoxHorror_2007-2017")))
        #expect(!FreeCatalog.isNotLibriVoxDuplicate(doc("x", title: "Masters of Horror, as read by LibriVox Volunteers")))
        #expect(!FreeCatalog.isNotLibriVoxDuplicate(doc("x", creator: "LibriVox Volunteers")))
        // A genuinely different recording stays.
        #expect(FreeCatalog.isNotLibriVoxDuplicate(doc("weird-tales-lovecraft", title: "Weird Tales from H. P. Lovecraft")))
    }

    @Test("every shelf key in the axis has a display title")
    func shelvesAreComplete() {
        let titles = Set(CatalogGenreAxis.librivoxShelves.map(\.key))
        #expect(!CatalogGenreAxis.librivoxAxis.isEmpty, "an empty axis has no shelf to ask")
        #expect(CatalogGenreAxis.librivoxShelves.allSatisfy { !$0.title.isEmpty } == true)
        for shelf in Set(CatalogGenreAxis.librivoxAxis.values) {
            #expect(titles.contains(shelf), "shelf without title: \(shelf)")
        }
    }
    // MARK: - Cancellation is no failure

    /// `try?` under `async let` ate the distinction. A
    /// cancelled .task was booked as four broken sources. The pure
    /// classification is the fence: cancellation ⇒ nil (no failure entry),
    /// everything else ⇒ a plain sentence for the page and the measured
    /// reason for the log (the page shows no code).
    @Test("Cancellation classifies as nil; a page reads a plain sentence, the log the measured reason")
    func failureClassification() {
        #expect(FreeCatalog.failureReason(CancellationError(), online: true) == nil)
        #expect(FreeCatalog.failureReason(URLError(.cancelled), online: false) == nil)
        // The log tells 429 / HTML answer / transport apart at ONE glance.
        #expect(FreeCatalog.logReason(APIError.http(429, "slow down")) == "HTTP 429")
        #expect(FreeCatalog.logReason(URLError(.timedOut)) == "URLError \(URLError.Code.timedOut.rawValue)")
        let decode = FreeCatalog.CatalogDecodeError(status: 200, answerPrefix: "<html><head>challenge")
        #expect(FreeCatalog.logReason(decode) == "decode (HTTP 200): <html><head>challenge")
        #expect(FreeCatalog.logReason(FreeCatalog.CatalogDecodeError(status: nil, answerPrefix: "x"))
                == "decode (HTTP ?): x")
        // The page reads a sentence that the catalog already has, with the
        // code the server or the system reported, never the log's form.
        let unreachable = String(localized: "The source did not answer.")
        #expect(FreeCatalog.failureReason(APIError.http(500, ""), online: true) == unreachable + " (500)")
        #expect(FreeCatalog.failureReason(APIError.http(404, ""), online: true) == String(localized: "No longer available at the source"))
        #expect(FreeCatalog.failureReason(URLError(.badServerResponse), online: true)
                == unreachable + " (\(URLError.Code.badServerResponse.rawValue))")
        #expect(FreeCatalog.failureReason(decode, online: true) == String(localized: "The server response could not be read."))
        for error: Error in [APIError.http(429, "slow down"), URLError(.timedOut), URLError(.notConnectedToInternet), decode] {
            for online in [true, false] {
                let sentence = FreeCatalog.failureReason(error, online: online) ?? ""
                #expect(!sentence.contains("HTTP") && !sentence.contains("URLError") && !sentence.contains("429"),
                        "a page shows a code: \(sentence)")
            }
        }
    }

    // MARK: - ONE axis for two spelling families

    /// Gutenberg's LCSH subjects land on the SAME shelves as the
    /// LibriVox genres. Extended, not built alongside. The cases come
    /// from measuring the 1,124 audio titles.
    @Test("LCSH subjects map onto the shared shelves")
    func lcshShelves() {
        #expect(CatalogGenreAxis.shelves(forSubjects: ["Domestic fiction"]) == ["fiction"])
        #expect(CatalogGenreAxis.shelves(forSubjects: ["Adventure stories"]) == ["adventure"])
        #expect(CatalogGenreAxis.shelves(forSubjects: ["Bildungsromans"]) == ["fiction"])
        // Four already stood verbatim in librivoxAxis. The same axis carries.
        #expect(CatalogGenreAxis.shelves(forSubjects: ["Love stories"]) == ["romance"])
        #expect(CatalogGenreAxis.shelves(forSubjects: ["Satire"]) == ["comedy"])
        // Facet cut: the qualifier carries the genre.
        #expect(CatalogGenreAxis.shelves(forSubjects: ["England -- Fiction"]) == ["fiction"])
        #expect(CatalogGenreAxis.shelves(forSubjects: ["Paris (France) -- History -- Fiction"])
                == ["fiction", "history"])
        // Curation lists (bookshelves class) are no genres: no shelf.
        #expect(CatalogGenreAxis.shelves(forSubjects: ["Best Books Ever Listings"]).isEmpty)
        #expect(CatalogGenreAxis.shelves(forSubjects: []).isEmpty)
    }

    // MARK: - Mirror diff + OPML chain

    /// The server is the source of truth. Mirrored, not
    /// imported. The diff is the place where a silent fault would eat
    /// subscriptions; that is why it is pure and tested on the fixture.
    @Test("Pinchflat mirror diff: new in, orphaned out, hidden stays out")
    func pinchflatMirrorDiff() {
        let server = ["https://s/a.xml", "https://s/b.xml", "https://s/c.xml"]
        // b is already there, d is orphaned, c is hidden.
        let diff = PinchflatMirror.diff(
            serverFeeds: server,
            mirrored: ["https://s/b.xml", "https://s/d.xml"],
            own: [], hidden: ["https://s/c.xml"])
        #expect(diff.toSubscribe == ["https://s/a.xml"])
        #expect(diff.toUnsubscribe == ["https://s/d.xml"])
        // A hidden channel is NEVER re-subscribed. Even if the
        // server keeps listing it (the opt-out exception of the tightening).
        let again = PinchflatMirror.diff(serverFeeds: server,
                                         mirrored: ["https://s/a.xml", "https://s/b.xml"],
                                         own: [], hidden: ["https://s/c.xml"])
        #expect(again.toSubscribe.isEmpty)
        #expect(again.toUnsubscribe.isEmpty)
        // Empty server ⇒ everything orphaned (progress stays, rule as for
        // unsubscribing). But ONLY the group, hidden untouched.
        let empty = PinchflatMirror.diff(serverFeeds: [], mirrored: ["https://s/a.xml"], own: [], hidden: [])
        #expect(empty.toUnsubscribe == ["https://s/a.xml"])
    }

    /// The frozen real OPML answer runs through the SAME parser as
    /// the import. The chain server → feed URLs is the fence.
    @Test("Pinchflat OPML fixture parses via the shared parser")
    func pinchflatOPMLParses() throws {
        let data = try CorpusFixture.data("pinchflat-sources", ext: "opml", subdirectory: "WireCorpus")
        let urls = try #require(PodcastImport.parseOPML(data))
        #expect(urls.count == 2)
        #expect(urls.allSatisfy { $0.contains("/sources/") && $0.hasSuffix("/feed.xml") })
        // Verified on the test bench: the xmlUrls come WITHOUT route_token.
        #expect(urls.allSatisfy { !$0.contains("route_token") })
    }

    // MARK: - Source split

    /// The condition "no tile appears in both tabs" holds
    /// STRUCTURALLY: feed-based and catalog-based sources are disjoint sets
    /// of ONE enum, and the curation assigns every feed to exactly one row.
    @Test("Catalog sources split disjointly; every curated feed lands exactly once")
    @MainActor
    func catalogSourceSplit() {
        let feed = CatalogSource.allCases.filter(\.isFeedBased)
        let catalog = CatalogSource.allCases.filter { !$0.isFeedBased }
        #expect(!feed.isEmpty && !catalog.isEmpty)
        #expect(Set(feed).isDisjoint(with: Set(catalog)))

        // Every curated feed belongs to EXACTLY one feed row (en active,
        // so the English entries are distributed too).
        let codes = ["de", "en"]
        let all = HoerspielCuration.feeds(forLanguages: codes)
        var seen: [String: Int] = [:]
        for source in feed {
            for entry in source.curatedFeeds(forLanguages: codes) {
                seen[entry.feedURL, default: 0] += 1
            }
        }
        #expect(seen.count == all.count, "every feed must land in a row")
        #expect(seen.values.allSatisfy { $0 == 1 }, "no feed in two rows")

        // Without en, OERR is left over. The other rows are empty, not broken.
        #expect(!CatalogSource.oerr.curatedFeeds(forLanguages: ["de"]).isEmpty)
        // The fused row keeps its GERMAN entries without en active.
        // The community additions, not the English stock.
        let deOnly = CatalogSource.independents.curatedFeeds(forLanguages: ["de"])
        #expect(!deOnly.isEmpty)
        #expect(deOnly.allSatisfy { $0.language == nil })
        // Catalog sources never deliver feeds.
        #expect(CatalogSource.librivox.curatedFeeds(forLanguages: codes).isEmpty)
    }

    // MARK: - The fence against the namespace fault

    /// A namespace bug locked the user out of their own server:
    /// `gut:` ids went to Audiobookshelf, 41 × 404, CrowdSec read that as an
    /// attack. These tests turn red as soon as a source does not register
    /// its namespace.
    @Test("Every catalog prefix is a known namespace")
    func catalogPrefixesRegistered() {
        for prefix in FreeCatalog.allPrefixes {
            #expect(ItemNamespace.known.contains(prefix),
                    "Namensraum \(prefix) fehlt in ItemNamespace.known")
            let id = prefix + "12345"
            #expect(ItemNamespace.isKnown(id))
            #expect(!ItemNamespace.mayReachLibraryServer(id),
                    "\(prefix) wuerde an den Server gehen — der Ausloeser von c3ab12e")
        }
        // Gutenberg by name, because exactly it was forgotten.
        #expect(ItemNamespace.known.contains("gut:"))
    }

    @Test("Namespace is only a LEADING scheme")
    func namespaceExtraction() {
        #expect(ItemNamespace.of("gut:26471") == "gut:")
        #expect(ItemNamespace.of("sub:album:1") == "sub:")
        #expect(ItemNamespace.of("abc123") == nil)
        #expect(ItemNamespace.of("li_9f3a") == nil)
        // A colon IN THE MIDDLE of the path is no namespace.
        #expect(ItemNamespace.of("/Users/x/a:b.mp3") == nil)
        #expect(ItemNamespace.of(":leer") == nil)
    }

    /// The previous fence checks the RULE. This one checks the PATH.
    /// `mayReachLibraryServer` was read only by tests, while
    /// `provider(for:)` kept delivering the library
    /// provider for an unknown namespace (11 callers, among them the stored lastId in
    /// PlayerCoordinator). A green fence around nothing.
    @MainActor
    @Test("The ROUTER itself does not hand foreign namespaces to the library")
    func routerRefusesUnknownNamespace() {
        let session = AppSession.shared
        // Unknown source: neither library nor catalog.
        let unknown = session.provider(for: "neuequelle:42")
        #expect(unknown is UnknownSourceProvider)
        #expect(unknown.coverURL(forItemId: "neuequelle:42") == nil)
        #expect(!unknown.isAvailable)

        // Known namespaces go on to their source …
        #expect(session.provider(for: "gut:26471") is FreeCatalogProvider)
        // … and an id without a marker to the library (NOT refused).
        #expect(!(session.provider(for: "li_9f3a") is UnknownSourceProvider))
    }

    @Test("Only ids without a marker may go to the library server")
    func libraryServerGuard() {
        #expect(ItemNamespace.mayReachLibraryServer("li_9f3a"))
        #expect(!ItemNamespace.mayReachLibraryServer("gut:1"))
        #expect(!ItemNamespace.mayReachLibraryServer("sub:1"))
        // A future source that nobody has registered yet: UNKNOWN and
        // still no server call. That is the difference between
        // "Liste gepflegt" and "strukturell dicht".
        #expect(!ItemNamespace.isKnown("neuequelle:42"))
        #expect(!ItemNamespace.mayReachLibraryServer("neuequelle:42"))
    }

    // MARK: - The rights situation is not guessed

    /// The meta line shows ONLY what the source delivers. If the year is missing, none
    /// is shown. Georgeblood carries none for about two thirds of the titles,
    /// and a guessed year would be, for a collection without a license field, the
    /// second false statement after the capsule.
    /// Protection terms depend on the place. Switzerland 50, EU 70, USA 100
    /// years for sound recordings. So gemeinfrei may only be shown where even
    /// the LONGEST term has expired (publication up to 1925); in between
    /// we name the terms and pass no judgment on the title.
    /// Measured on the classical row: 408 titles up to 1925, 1021 later, 2842
    /// without any year.
    @Test("Rights situation: gemeinfrei only when the LONGEST term has expired, otherwise terms instead of a judgment")
    func rightsNote() {
        #expect(FreeCatalog.rightsNote(year: "1925", currentYear: 2026) == .publicDomain)
        #expect(FreeCatalog.rightsNote(year: "1900", currentYear: 2026) == .publicDomain)
        // 1926 is, in 2026, the first year for which the US term is still running.
        #expect(FreeCatalog.rightsNote(year: "1926", currentYear: 2026) == .termsApply(year: "1926"))
        // The boundary AGES ALONG. On 1.1.2027 1926 becomes free. The
        // old constant would have stayed a year too shy forever.
        #expect(FreeCatalog.rightsNote(year: "1926", currentYear: 2027) == .publicDomain)
        // 1947s do NOT jump after 100 years (110-year band of the MMA) …
        #expect(FreeCatalog.rightsNote(year: "1947", currentYear: 2048) == .termsApply(year: "1947"))
        // … but only in 2058.
        #expect(FreeCatalog.rightsNote(year: "1947", currentYear: 2058) == .publicDomain)
        // 1957 to 1972 wait for the 2067 sunset …
        #expect(FreeCatalog.rightsNote(year: "1970", currentYear: 2067) == .termsApply(year: "1970"))
        #expect(FreeCatalog.rightsNote(year: "1970", currentYear: 2068) == .publicDomain)
        // … but AFTER 1972 regular copyright applies. 1980 is NOT free
        // in 2068 (the old default would have claimed it), but only in 2076.
        #expect(FreeCatalog.rightsNote(year: "1980", currentYear: 2068) == .termsApply(year: "1980"))
        #expect(FreeCatalog.rightsNote(year: "1980", currentYear: 2076) == .publicDomain)
        // Examples: free in Switzerland, protected in the USA.
        // Exactly why terms instead of a judgment.
        #expect(FreeCatalog.rightsNote(year: "1945", currentYear: 2026) == .termsApply(year: "1945"))
        #expect(FreeCatalog.rightsNote(year: "1953", currentYear: 2026) == .termsApply(year: "1953"))
        // Full date: the leading four digits count.
        #expect(FreeCatalog.rightsNote(year: "1945-06-01", currentYear: 2026) == .termsApply(year: "1945"))
        // No year, unreadable year: claim nothing, do not guess.
        #expect(FreeCatalog.rightsNote(year: nil) == .unknown)
        #expect(FreeCatalog.rightsNote(year: "") == .unknown)
        #expect(FreeCatalog.rightsNote(year: "circa") == .unknown)
        #expect(FreeCatalog.rightsNote(year: "45") == .unknown)
    }

    /// The detail enriches the remembered metadata instead of
    /// losing it. Year and genres had each been forgotten here once.
    @MainActor
    @Test("Detail keeps year and genres from the remembered item")
    func detailKeepsRememberedMetadata() async throws {
        let doc = ArchivePopularDoc(
            identifier: "detailtest-1", title: ArchiveStringList(["T"]),
            creator: ArchiveStringList(["C"]), downloads: 1,
            runtime: "1:00:00", licenseurl: nil,
            year: ArchiveStringList(["1927"]),
            subject: ArchiveStringList(["Opera"]))
        let own = try OwnFolder()
        defer { own.remove() }
        let provider = FreeCatalogProvider(ablage: Ablage(directory: own.url))
        let item = try #require(provider.remember(popular: doc))
        #expect(item.media?.metadata?.publishedYear?.value == "1927")
        #expect(item.media?.metadata?.genres == ["Opera"])
        // The detail path itself needs the network for lva:; the shared helper
        // is exercised through the gut: branch, with the record from a
        // stand-in (the live one would ask gutenberg.org from a unit test).
        let gut = GutenbergDecoder.Book(
            id: 9999, title: "G", authors: nil, languages: ["de"],
            formats: ["audio/mpeg": "https://x/a.mp3",
                      "image/jpeg": "https://x/c.jpg"],
            subjects: ["Satire"])
        let gutItem = try #require(provider.remember(gutenberg: gut))
        let stand = GutenbergWitness.wire5884()
        stand.fixture = 5884
        let works = GutenbergWorks(wire: stand.wire, suiteName: GutenbergWitness.defaults())
        let detail = try await provider.gutenbergDetail(itemId: gutItem.id, works: works)
        #expect(detail.media.metadata?.genres == ["Satire"])
        #expect(detail.media.tracks?.isEmpty == false)
    }

    @Test("Catalog mixed row: fairly interleaved, capped, no empty lanes")
    func catalogMixRow() {
        func feed(_ n: Int) -> HoerspielCuration.Entry {
            .init(title: "F\(n)", author: "A", feedURL: "https://f/\(n)")
        }
        func item(_ id: String) -> LibraryItem {
            LibraryItem(id: id, media: nil, addedAt: nil)
        }
        // The row is seeded now. With single-element lanes the
        // shuffle has nothing to move, so the fair interleave stays exactly
        // observable; multi-element lane ORDER is covered by the mix tests.
        let tiles = CatalogMix.row(feedGroups: [[feed(1)]],
                                   itemGroups: [[item("a")]], limit: 10,
                                   seed: 7, previous: [])
        #expect(tiles.map(\.id) == ["feed:https://f/1", "item:a"])
        // Cap applies across the mix.
        let capped = CatalogMix.row(feedGroups: [[feed(1), feed(2), feed(3)]],
                                    itemGroups: [[item("a"), item("b"), item("c")]],
                                    limit: 3, seed: 7, previous: [])
        #expect(capped.count == 3)
        // An empty lane never starves the merge (filtered before the merge).
        let sparse = CatalogMix.row(feedGroups: [[]],
                                    itemGroups: [[item("a")], [], [item("b")]],
                                    limit: 10, seed: 7, previous: [])
        #expect(Set(sparse.map(\.id)) == ["item:a", "item:b"])
        // All empty: empty row (the section hides on the surface).
        #expect(CatalogMix.row(feedGroups: [], itemGroups: [[]], limit: 5,
                               seed: 7, previous: []).isEmpty)

        // The mixing rules, each as its own claim:
        let lane = (1...8).map { CatalogMix.Tile.feed(feed($0)) }
        // Same seed ⇒ same row: nothing re-sorts within a session.
        #expect(CatalogMix.shuffle(lane, seed: 42, previous: []).map(\.id)
                == CatalogMix.shuffle(lane, seed: 42, previous: []).map(\.id))
        // A different seed moves things (eight elements. A collision of all
        // positions is astronomically unlikely, and the claim is "not static").
        #expect(CatalogMix.shuffle(lane, seed: 1, previous: []).map(\.id)
                != CatalogMix.shuffle(lane, seed: 2, previous: []).map(\.id))
        // The malus: last round's tiles sort BEHIND everything fresh, so the
        // shuffle cannot deal the same trio again.
        let previous: Set<String> = ["feed:https://f/1", "feed:https://f/2", "feed:https://f/3"]
        let mixed = CatalogMix.shuffle(lane, seed: 9, previous: previous)
        let freshCount = lane.count - previous.count
        #expect(Set(mixed.prefix(freshCount).map(\.id)).isDisjoint(with: previous),
                "die letzte Runde muss hinter allem Frischen stehen")
        // Nothing is LOST to the malus. It re-orders, it never drops.
        #expect(Set(mixed.map(\.id)) == Set(lane.map(\.id)))
    }

    @Test("Track titles from the file name, position -> episode index")
    func archiveSeriesHelpers() {
        // File name is the episode title: percent-decoded, extension dropped,
        // underscores become spaces.
        #expect(FreeCatalog.trackDisplayTitle(
            contentUrl: "https://archive.org/download/x/Ep%2001_The_Thing.mp3")
            == "Ep 01 The Thing")
        #expect(FreeCatalog.trackDisplayTitle(contentUrl: "https://a/b/no-extension")
            == "no-extension")
        // The ONE item position falls into exactly one episode.
        func track(_ i: Int, start: Double, dur: Double) -> ABSAudioTrack {
            ABSAudioTrack(index: i, startOffset: start, duration: dur,
                          contentUrl: "https://x/\(i).mp3", metadata: nil)
        }
        let tracks = [track(0, start: 0, dur: 100), track(1, start: 100, dur: 50)]
        #expect(FreeCatalog.trackIndex(at: 0, tracks: tracks) == nil)     // no position
        #expect(FreeCatalog.trackIndex(at: 42, tracks: tracks) == 0)
        #expect(FreeCatalog.trackIndex(at: 100, tracks: tracks) == 1)
        #expect(FreeCatalog.trackIndex(at: 999, tracks: tracks) == 1)     // past end: last
        #expect(FreeCatalog.trackIndex(at: 42, tracks: []) == nil)
    }

    @Test("Language fallback is session state: page 2 pages on unfiltered")
    func archiveFallbackPagesOn() async throws {
        // Page 1: the language-filtered query is empty, the base query has
        // stock. The call reports the fallback.
        func doc(_ id: String) -> ArchivePopularDoc {
            ArchivePopularDoc(identifier: id, title: nil, creator: nil,
                              downloads: nil, runtime: nil, licenseurl: nil,
                              year: nil, subject: nil)
        }
        let page1 = try await ArchiveOrgClient.audiobooksOutsideLibriVox(
            rows: 20, languageCodes: ["de"], page: 1,
            fetch: { query, _, _ in query.contains("language:") ? [] : [doc("a")] })
        #expect(page1.docs.map(\.identifier) == ["a"])
        #expect(page1.unfiltered)
        // Page 2 WITH the session flag: no filtered query fires at all.
        var queries: [String] = []
        let page2 = try await ArchiveOrgClient.audiobooksOutsideLibriVox(
            rows: 20, languageCodes: ["de"], page: 2, unfiltered: true,
            fetch: { query, _, _ in queries.append(query); return [doc("b")] })
        #expect(page2.docs.map(\.identifier) == ["b"])
        #expect(queries.count == 1 && !queries[0].contains("language:"))
        // Filtered mode with stock: deeper empty pages legitimately end.
        let end = try await ArchiveOrgClient.audiobooksOutsideLibriVox(
            rows: 20, languageCodes: ["de"], page: 3,
            fetch: { _, _, _ in [] })
        #expect(end.docs.isEmpty && !end.unfiltered)
    }

    @Test("Block list: the six ids drop, neighbors stay")
    func curatedExclusions() {
        func doc(_ id: String) -> ArchivePopularDoc {
            ArchivePopularDoc(identifier: id, title: nil, creator: nil,
                              downloads: nil, runtime: nil, licenseurl: nil,
                              year: nil, subject: nil)
        }
        #expect(!FreeCatalog.isCuratedArchiveDoc(doc("HMSUlyssesAM")))
        #expect(!FreeCatalog.isCuratedArchiveDoc(doc("BearislandAM")))
        #expect(FreeCatalog.isCuratedArchiveDoc(doc("art_of_war_full")))
    }

    @Test("P5/P7: new shelves: IA-Religion, OTR-Western/Suspense/Variete")
    func newShelves() {
        #expect(CatalogGenreAxis.shelves(forSubjects: ["Religion"]) == ["religion"])
        #expect(CatalogGenreAxis.shelves(forSubjects: ["western"]) == ["western"])
        #expect(CatalogGenreAxis.shelves(forSubjects: ["Suspense"]) == ["horror"])
        #expect(CatalogGenreAxis.shelves(forSubjects: ["variety"]) == ["music"])
        // Boilerplate stays unmapped. The axis is conservative.
        #expect(CatalogGenreAxis.shelves(forSubjects: ["old time radio", "otrr set"]).isEmpty)
    }

    @Test("Jamendo names decode HTML entities at the read-in point")
    func jamendoEntitiesDecode() throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let track = JamendoTrack(id: "w1", name: "Song &quot;Alpha&quot;",
                                 artist_name: "Bessonn&amp;sa", image: nil,
                                 audio: "https://x/a.mp3", shareurl: nil, duration: 60)
        let item = FreeCatalogProvider(ablage: Ablage(directory: own.url)).remember(track: track)
        #expect(item?.title == "Song \"Alpha\"")
        #expect(item?.author == "Bessonn&sa")
    }

    @Test("Music axis: folding onto the parent shelf, server tags per shelf")
    func musicAxisFolding() {
        // The folded axis: the name of the compartment LEADS, the rest follows
        // alphabetically and capped. (A purely alphabetical cut would have thrown
        // `electronic` out of the electronic compartment. 8bit to dance
        // fill the first eight.)
        #expect(CatalogGenreAxis.musicTags(forShelf: "pop").first == "pop")
        #expect(CatalogGenreAxis.musicTags(forShelf: "pop").contains("electropop"))
        #expect(CatalogGenreAxis.musicTags(forShelf: "folk").contains("singersongwriter"))
        #expect(CatalogGenreAxis.musicTags(forShelf: "hiphop").contains("rap"))
        #expect(CatalogGenreAxis.musicTags(forShelf: "unknown").isEmpty)
        // Every shelf resolves at least its own tag. And first.
        for shelf in CatalogGenreAxis.musicShelves {
            #expect(CatalogGenreAxis.musicTags(forShelf: shelf.key).first == shelf.key,
                    "\(shelf.key) fuehrt seine eigene Abfrage nicht an")
            #expect(CatalogGenreAxis.musicTags(forShelf: shelf.key).count <= 8)
        }
    }

    @Test("Title normalization: article moved back, by suffix dropped, version as a field")
    func titleNormalization() {
        let full = FreeCatalog.normalizedTitle("Struwwelpeter, Der by Heinrich Hoffmann (1809 - 1894)")
        #expect(full.title == "Der Struwwelpeter")
        #expect(full.version == nil)
        let versioned = FreeCatalog.normalizedTitle("Art of War, The by Sun Tzu (554 - 496), version 2")
        #expect(versioned.title == "The Art of War")
        #expect(versioned.version == 2)
        let paren = FreeCatalog.normalizedTitle("Faust (version 3)")
        #expect(paren.title == "Faust")
        #expect(paren.version == 3)
        // Conservative: a mid-title "by" without a dated tail survives.
        #expect(FreeCatalog.normalizedTitle("Death by Chocolate").title == "Death by Chocolate")
        // French articles too; plain titles pass through untouched.
        #expect(FreeCatalog.normalizedTitle("Misérables, Les by Victor Hugo (1802 - 1885)").title
                == "Les Misérables")
        #expect(FreeCatalog.normalizedTitle("Dracula").title == "Dracula")
    }

    @Test("Meta line carries the reading discreetly")
    func metaLineCarriesReading() {
        #expect(FreeCatalog.catalogMetaLine(year: "1927", runtime: "42 min", readingVersion: 2)
                == "1927 · 42 min · " + String(localized: "Reading \(2)"))
        #expect(FreeCatalog.catalogMetaLine(year: nil, runtime: nil, readingVersion: nil) == " ")
    }

    @Test("X²·3: allow-list rule: token-exact, no substring mismatches")
    func oerrRule() {
        // Word-boundary precision: "hr" the broadcaster matches, "Uhr" not.
        #expect(OERRCuration.matches(artistName: "hr")?.country == .germany)
        #expect(OERRCuration.matches(artistName: "Die Uhr GmbH") == nil)
        #expect(OERRCuration.matches(artistName: "WDR")?.country == .germany)
        #expect(OERRCuration.matches(artistName: "Schweizer Radio und Fernsehen (SRF)")?.country == .switzerland)
        #expect(OERRCuration.matches(artistName: "BBC Radio 4")?.country == .uk)
        #expect(OERRCuration.matches(artistName: "Rundfunk Berlin-Brandenburg")?.country == .germany)
        // Not on the list: missing without remark (the whole rule).
        #expect(OERRCuration.matches(artistName: "NPR") == nil)
        #expect(OERRCuration.matches(artistName: nil) == nil)
        // Language gating drives visibility.
        #expect(OERRCuration.active(forLanguages: ["de"]).allSatisfy { $0.language == "de" })
        #expect(OERRCuration.active(forLanguages: []).isEmpty)
    }

    @Test("Catalog meta line invents neither year nor runtime")
    func catalogMetaLine() {
        #expect(FreeCatalog.catalogMetaLine(year: "1927", runtime: "42 min") == "1927 · 42 min")
        // Year leads, because it is the only aid for classification.
        #expect(FreeCatalog.catalogMetaLine(year: "1927", runtime: nil) == "1927")
        #expect(FreeCatalog.catalogMetaLine(year: nil, runtime: "42 min") == "42 min")
        // Nothing known: reserved empty line, no invention.
        #expect(FreeCatalog.catalogMetaLine(year: nil, runtime: nil) == " ")
        #expect(FreeCatalog.catalogMetaLine(year: "  ", runtime: "") == " ")
    }


    // MARK: - Track titles from the source

    private func archiveFile(name: String, title: String? = nil, track: String? = nil,
                             length: String = "180") -> ArchiveFile {
        ArchiveFile(name: name, length: length, title: title, track: track, format: "VBR MP3")
    }

    @Test("the source's own track title wins over the file name")
    func statedTitleWins() {
        let file = archiveFile(name: "01 - dwk123_01_april_showers.mp3", title: "April Showers")
        #expect(FreeCatalog.trackTitle(file) == "April Showers")
        // Without a stated title the file name stays the fallback.
        let bare = archiveFile(name: "gunsmoke_52-04-26.mp3")
        #expect(FreeCatalog.trackTitle(bare) == FreeCatalog.trackDisplayTitle(contentUrl: "gunsmoke_52-04-26.mp3"))
        // A blank title is not a title.
        #expect(FreeCatalog.trackTitle(archiveFile(name: "x.mp3", title: "   ")).isEmpty == false)
    }

    @Test("track numbers order the release, in both spellings")
    func trackNumbersOrderTheRelease() {
        #expect(FreeCatalog.trackNumber(archiveFile(name: "a", track: "7")) == 7)
        #expect(FreeCatalog.trackNumber(archiveFile(name: "a", track: "7/15")) == 7)
        #expect(FreeCatalog.trackNumber(archiveFile(name: "a", track: nil)) == nil)
        // Numbered files sort by number, not by name (10 after 9).
        let nine = FreeCatalog.orderKey(archiveFile(name: "z_nine.mp3", track: "9"))
        let ten = FreeCatalog.orderKey(archiveFile(name: "a_ten.mp3", track: "10"))
        #expect(nine < ten)
        // Without numbers the file name keeps the order it always had.
        let a = FreeCatalog.orderKey(archiveFile(name: "a.mp3"))
        let b = FreeCatalog.orderKey(archiveFile(name: "b.mp3"))
        #expect(a < b)
    }

    @Test("the built tracks carry their title")
    func builtTracksCarryTheirTitle() {
        let files = [archiveFile(name: "02.mp3", title: "Downtown Irony", track: "2"),
                     archiveFile(name: "01.mp3", title: "April Showers", track: "1")]
        let tracks = FreeCatalog.archiveTracks(identifier: "DWK123", files: files)
        #expect(tracks.count == 2)
        #expect(tracks.first?.metadata?.title == "April Showers", "track 1 comes first")
        #expect(tracks.last?.metadata?.title == "Downtown Irony")
    }

    private func list(_ json: String) -> [String]? {
        try? JSONDecoder().decode(ArchiveStringList.self, from: Data(json.utf8)).values
    }

    @Test("a list of text and numbers reads as text")
    func aMixedListReadsAsText() {
        #expect(list(#"["Bach", 1720]"#) == ["Bach", "1720"])
        #expect(list(#"[1.5, "x"]"#) == ["1.5", "x"])
    }

    @Test("a decimal number reads as text, a whole one without its point")
    func aWholeDecimalReadsAsWholeNumber() {
        #expect(list("1999.0") == ["1999"])
        #expect(list("1999.5") == ["1999.5"])
    }

    @Test("one odd entry does not empty the whole answer")
    func oneOddDocDoesNotEmptyTheAnswer() throws {
        let data = Data("""
        {"response":{"numFound":3,"docs":[
          {"identifier":"a","title":"A"},
          {"identifier":"b","title":"B","creator":["Bach", 1720]},
          {"identifier":"c","title":"C"}]}}
        """.utf8)
        let docs = try? ArchiveDecoder.decodePopular(data)
        #expect(docs?.map(\.identifier) == ["a", "b", "c"])
    }

    @Test("an object or a truth value still throws")
    func otherShapesStillThrow() {
        #expect(list(#"{"a": 1}"#) == nil)
        #expect(list("true") == nil)
        #expect(list(#"["a", {"b": 1}]"#) == nil)
    }
}
#endif
