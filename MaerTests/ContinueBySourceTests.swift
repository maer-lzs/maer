// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The rows of the large and medium "Continue": the source of a title, the
/// rows the app keeps (`ContinueBySource`) and the rows a widget shows
/// (`WidgetRows`).
struct ContinueBySourceTests {
    private func row(_ id: String, _ source: WidgetSource, at playedAt: Double) -> WidgetSourceRow {
        WidgetSourceRow(source: source, itemId: id, title: id, subtitle: nil, fraction: 0.5, remainingText: nil,
                        isLive: false, kindSymbol: "waveform", cover: nil, playedAt: playedAt)
    }

    @Test("the source of a row is the app's tab, per prefix and form")
    func theSourceIsTheTab() {
        let lvaAlbum = FreeCatalog.archivePrefix + "concert"
        let table: [(String, ProgressMark.StartedForm?, WidgetSource?)] = [
            ("li_book-1", nil, .audiobooks),
            ("local:file-1", nil, .audiobooks),
            ("jf:book:1", nil, .audiobooks),
            ("rss:feed#ep-1", nil, .podcasts),
            ("abspod:show:ep-1", nil, .podcasts),
            ("sub:song:1", nil, .music),
            ("sub:album:1", nil, .music),
            ("jf:song:1", nil, .music),
            ("radio:station-1", nil, .radio),
            (FreeCatalog.librivoxPrefix + "1", nil, .audiobooks),
            (FreeCatalog.gutenbergPrefix + "1", nil, .audiobooks),
            (FreeCatalog.jamendoPrefix + "1", nil, .music),
            (lvaAlbum, nil, .audiobooks),
            (lvaAlbum, .album, .music),
            (CatalogSongID.make(album: lvaAlbum, index: 2), nil, .music),
            ("other:1", nil, nil),
        ]
        for (id, form, expected) in table {
            #expect(ContinueBySource.source(for: id, markedForm: form) == expected, "\(id) \(String(describing: form))")
            let tab = MediaFamily.kind(for: id, markedForm: form)
            #expect(ContinueBySource.source(for: id, markedForm: form)?.rawValue == tab?.rawValue,
                    "\(id) has another source than its tab \(String(describing: tab))")
        }
    }

    @Test("every source is a tab of the app and every tab except Start is a source")
    func everySourceIsATab() {
        #expect(Set(WidgetSource.allCases.map(\.rawValue)) == Set(MediaType.allCases.filter { $0 != .home }.map(\.rawValue)))
    }

    @Test("a new title: once in the rows, per source the newest and the two most recently listened stay")
    func aNewTitleReplacesWhatNoWidgetShows() {
        var rows: [WidgetSourceRow] = []
        rows = WidgetRows.merged(row("book-a", .audiobooks, at: 1), into: rows)
        rows = WidgetRows.merged(row("book-b", .audiobooks, at: 2), into: rows)
        #expect(rows.map(\.itemId) == ["book-b", "book-a"], "two titles heard last stay, even of one source")
        rows = WidgetRows.merged(row("ep", .podcasts, at: 3), into: rows)
        #expect(rows.map(\.itemId) == ["ep", "book-b"], "the older book is neither the newest of its source nor among the two last")
        rows = WidgetRows.merged(row("song", .music, at: 4), into: rows)
        rows = WidgetRows.merged(row("station", .radio, at: 5), into: rows)
        #expect(rows.map(\.itemId) == ["station", "song", "ep", "book-b"], "the newest of every source stays")
        rows = WidgetRows.merged(row("book-b", .audiobooks, at: 6), into: rows)
        #expect(rows.map(\.itemId) == ["book-b", "station", "song", "ep"], "a title heard again stands once, with its new moment")
    }

    private func progress(_ fraction: Double, at ms: Double, time: Double? = nil) -> BookProgress {
        BookProgress(fraction: fraction, isFinished: false, lastUpdate: ms, currentTime: time)
    }

    @Test("a pass of the home page becomes rows, per kind from what the home page reads")
    func theHomePassBecomesRows() {
        let song = CatalogSongID.make(album: FreeCatalog.archivePrefix + "album", index: 1)
        let cards: [String: ContinueBySource.Card] = [
            "li_book": .init(title: "Buch", subtitle: "Autorin", kindSymbol: "book.closed", markedForm: nil, isLive: false,
                             local: progress(0.1, at: 1_000), server: progress(0.5, at: 2_000, time: 1_800), duration: 3_600),
            "rss:feed#ep": .init(title: "Folge", subtitle: "Sendung", kindSymbol: "mic", markedForm: nil, isLive: false,
                                 local: progress(0.75, at: 9_000, time: 900), server: progress(0.2, at: 3_000), duration: 1_200),
            "sub:album:1": .init(title: "Album", subtitle: "Band", kindSymbol: "music.note", markedForm: nil, isLive: false),
            "radio:station": .init(title: "Sender", subtitle: nil, kindSymbol: "antenna.radiowaves.left.and.right",
                                   markedForm: nil, isLive: true, local: progress(0.9, at: 9_999)),
            song: .init(title: "Spur", subtitle: nil, kindSymbol: "music.note", markedForm: nil, isLive: false),
        ]
        let moments: [(id: String, ms: Double)] = [("li_book", 5), ("rss:feed#ep", 4), ("sub:album:1", 3),
                                                   ("radio:station", 2), (song, 1), ("unknown:x", 9)]
        let rows = ContinueBySource.rows(of: moments) { cards[$0] }
        let byId = Dictionary(uniqueKeysWithValues: rows.map { ($0.itemId, $0) })
        #expect(byId["li_book"]?.source == .audiobooks && byId["li_book"]?.fraction == 0.5,
                "the book shows the newer progress, the server's")
        #expect(byId["li_book"]?.remainingText == DurationText.remaining(seconds: 1_800))
        #expect(byId["rss:feed#ep"]?.source == .podcasts && byId["rss:feed#ep"]?.fraction == 0.75,
                "the episode shows the newer progress, this device's")
        #expect(byId["sub:album:1"]?.source == .music && byId["sub:album:1"]?.fraction == nil
                    && byId["sub:album:1"]?.remainingText == nil, "an album without a position has no bar")
        #expect(byId["radio:station"]?.isLive == true && byId["radio:station"]?.fraction == nil)
        #expect(byId[song] == nil || byId[song]?.source == .music, "a catalogue track is music")
        #expect(byId["unknown:x"] == nil, "a title without a card has no row")
        #expect(rows.allSatisfy { $0.cover == WidgetCoverStore.continueRows.name(for: $0.itemId) })
        #expect(rows.map(\.playedAt) == rows.map(\.playedAt).sorted(by: >), "heard last first")
    }

    @Test("an album without started progress shows no bar and no remaining time, without a stand as with 0 from the server")
    func anAlbumNobodyStartedShowsNoProgress() {
        let cards: [String: ContinueBySource.Card] = [
            "sub:album:none": .init(title: "Album", subtitle: "Band", kindSymbol: "music.note", markedForm: nil, isLive: false,
                                    duration: 2_400),
            "sub:album:zero": .init(title: "Album", subtitle: "Band", kindSymbol: "music.note", markedForm: nil, isLive: false,
                                    server: progress(0, at: 2_000), duration: 2_400),
            "sub:album:begun": .init(title: "Album", subtitle: "Band", kindSymbol: "music.note", markedForm: nil, isLive: false,
                                     server: progress(0.25, at: 2_000), duration: 2_400),
            "radio:station": .init(title: "Sender", subtitle: nil, kindSymbol: "antenna.radiowaves.left.and.right",
                                   markedForm: nil, isLive: true),
        ]
        // One source keeps one row, so every case gets its own pass.
        let rows = cards.keys.compactMap { id in ContinueBySource.rows(of: [(id, 1)]) { cards[$0] }.first }
        let shows = Dictionary(uniqueKeysWithValues: rows.map { ($0.itemId, $0.showsProgress) })
        #expect(shows == ["sub:album:none": false, "sub:album:zero": false, "sub:album:begun": true, "radio:station": false],
                "only a started title shows a bar and its time")
        #expect(rows.first { $0.itemId == "sub:album:zero" }?.subtitle == "Band", "the row keeps who made it")
    }

    @Test("the writer's card: a station is live, a book carries title, author, length and the server's stand")
    @MainActor
    func theWritersCard() throws {
        let stationId = "radio:rb:card-\(UUID().uuidString)"
        let station = RadioStation(id: stationId, name: "Sender", streamURL: "https://stream.example/live")
        let live = try #require(ContinueRowsWriter.card(for: stationId, entry: nil, item: nil, station: station, serverProgress: nil))
        #expect(live.isLive && live.title == "Sender" && live.local == nil && live.server == nil)
        let raw = RadioStation(id: stationId, name: "Deutschlandfunk AAC 192k | DLF", streamURL: "https://stream.example/live")
        #expect(ContinueRowsWriter.card(for: stationId, entry: nil, item: nil, station: raw, serverProgress: nil)?.title
                == "Deutschlandfunk", "the widget names a station otherwise than the app")
        let bookId = "li_card-\(UUID().uuidString)"
        let metadata = try JSONDecoder().decode(LibraryItemMetadata.self,
                                                from: Data(#"{"title":"Buch","authorName":"Autorin"}"#.utf8))
        let item = LibraryItem(id: bookId, media: LibraryItemMedia(metadata: metadata, duration: 3_600, chapters: nil, tracks: nil),
                               addedAt: nil)
        let server = progress(0.5, at: 2_000, time: 1_800)
        let book = try #require(ContinueRowsWriter.card(for: bookId, entry: LibraryEntry(item: item, progress: server),
                                                        item: nil, station: nil, serverProgress: nil))
        #expect(!book.isLive && book.title == "Buch" && book.subtitle == "Autorin" && book.duration == 3_600)
        #expect(book.server == server && book.local == nil, "the book's progress is the library entry's")
        #expect(ContinueRowsWriter.card(for: "li_none-\(UUID().uuidString)", entry: nil, item: nil, station: nil,
                                        serverProgress: nil) == nil, "a title nothing resolves has no card")
    }

    @Test("nothing of an earlier pass stays: a title the home page no longer shows goes")
    func aTitleTheHomeNoLongerShowsLeaves() {
        let card = ContinueBySource.Card(title: "t", subtitle: nil, kindSymbol: "book.closed", markedForm: nil, isLive: false)
        let first = ContinueBySource.rows(of: [("li_a", 2), ("li_gone", 1)]) { _ in card }
        #expect(first.map(\.itemId) == ["li_a", "li_gone"])
        let second = ContinueBySource.rows(of: [("li_a", 3)]) { _ in card }
        #expect(second.map(\.itemId) == ["li_a"], "a title of a removed server or another account stayed")
    }

    @Test("large: per enabled source the newest title in the order of the tabs, in accessibility sizes likewise four")
    func theLargeWidget() {
        let rows = [row("station", .radio, at: 9), row("book-b", .audiobooks, at: 8), row("book-a", .audiobooks, at: 7),
                    row("song", .music, at: 6), row("ep", .podcasts, at: 5)]
        let all = Set(WidgetSource.allCases)
        #expect(WidgetRows.shown(rows, layout: .large(all), accessibilitySize: false).map(\.itemId)
                == ["book-b", "ep", "song", "station"])
        #expect(WidgetRows.shown(rows, layout: .large(all.subtracting([.radio])), accessibilitySize: false).map(\.itemId)
                == ["book-b", "ep", "song"], "a source switched off has no row")
        #expect(WidgetRows.shown(rows.filter { $0.source != .music }, layout: .large(all), accessibilitySize: false).map(\.itemId)
                == ["book-b", "ep", "station"], "a source without a title has no row")
        #expect(WidgetRows.shown(rows, layout: .large(all), accessibilitySize: true).map(\.itemId)
                == ["book-b", "ep", "song", "station"], "the system caps the type, four whole rows stand at every size")
        #expect(WidgetRows.limit(large: true, accessibilitySize: true) == WidgetRows.limit(large: true, accessibilitySize: false))
    }

    @Test("medium: the two most recently listened titles or one each of two sources, in accessibility sizes one row")
    func theMediumWidget() {
        let rows = [row("book-a", .audiobooks, at: 7), row("station", .radio, at: 5), row("book-b", .audiobooks, at: 8),
                    row("ep", .podcasts, at: 6)]
        #expect(WidgetRows.shown(rows, layout: .mediumRecent, accessibilitySize: false).map(\.itemId) == ["book-b", "book-a"])
        #expect(WidgetRows.shown(rows, layout: .mediumRecent, accessibilitySize: true).map(\.itemId) == ["book-b"])
        #expect(WidgetRows.shown(rows, layout: .mediumSources(.radio, .podcasts), accessibilitySize: false).map(\.itemId)
                == ["station", "ep"], "in the order chosen")
        #expect(WidgetRows.shown(rows, layout: .mediumSources(.audiobooks, .audiobooks), accessibilitySize: false).map(\.itemId)
                == ["book-b"], "one source chosen twice is one row")
        #expect(WidgetRows.shown(rows, layout: .mediumSources(.music, .podcasts), accessibilitySize: false).map(\.itemId)
                == ["ep"], "a source without a title has no row")
    }

    @Test("the setting per size: large the enabled sources, medium most recently listened or two sources")
    @MainActor
    func theSettingsAskForTheirRows() {
        var settings = ContinueWidgetSettings()
        #expect(settings.layout(large: true) == .large(Set(WidgetSource.allCases)), "a new large widget shows every source")
        #expect(settings.layout(large: false) == .mediumRecent, "a new medium widget shows the titles heard last")
        settings.music = false
        settings.radio = false
        #expect(settings.layout(large: true) == .large([.audiobooks, .podcasts]))
        settings.mediumContent = .twoSources
        settings.firstSource = .radio
        settings.secondSource = .audiobooks
        #expect(settings.layout(large: false) == .mediumSources(.radio, .audiobooks))
        #expect(settings.layout(large: true) == .large([.audiobooks, .podcasts]), "the medium choice leaves the large one alone")
    }

    @Test("the snapshot carries the source of its title, no rows; a snapshot without a source reads as before")
    func theSnapshotCarriesItsSource() throws {
        let old = Data(#"{"itemId":"li_1","title":"Buch","fraction":0.5,"isPlaying":false}"#.utf8)
        let read = try JSONDecoder().decode(WidgetSnapshot.self, from: old)
        #expect(read.title == "Buch" && read.source == nil)
        var snapshot = read
        snapshot.source = .audiobooks
        let encoded = try JSONEncoder().encode(snapshot)
        #expect(try JSONDecoder().decode(WidgetSnapshot.self, from: encoded).source == .audiobooks)
        let object = try JSONSerialization.jsonObject(with: encoded)
        let keys = try #require(object as? [String: Any]).keys
        #expect(!keys.contains("rows") && !keys.contains("bySource"), "the player's snapshot carries rows again: \(keys.sorted())")
        let rows = ContinueRows(rows: [row("ep", .podcasts, at: 2), row("station", .radio, at: 1)], passAtMs: 5)
        #expect(try JSONDecoder().decode(ContinueRows.self, from: JSONEncoder().encode(rows)) == rows)
    }

    @Test("a row of another form drops out, the others read")
    func aRowOfAnotherFormIsLeftOut() throws {
        let file = Data("""
            {"rows":[
              {"source":"podcasts","itemId":"ep","title":"Folge","isLive":false,"kindSymbol":"mic","playedAt":2,"later":"field"},
              {"source":"audiobooks","itemId":"no-title","isLive":false,"kindSymbol":"book","playedAt":1},
              {"source":"television","itemId":"tv","title":"TV","isLive":false,"kindSymbol":"tv","playedAt":3}
            ]}
            """.utf8)
        let read = try JSONDecoder().decode(ContinueRows.self, from: file)
        #expect(read.rows.map(\.itemId) == ["ep"], "a row of another form took the others with it, or was read")
        #expect(try JSONDecoder().decode(ContinueRows.self, from: Data("{}".utf8)).rows.isEmpty)
    }

    private func snapshot(_ id: String, _ source: WidgetSource?, savedAt seconds: Double, heardAtMs: Double? = nil,
                          playing: Bool = false) -> WidgetSnapshot {
        WidgetSnapshot(itemId: id, title: id, author: nil, fraction: 0.4, remainingText: "x", isPlaying: playing,
                       steps: nil, savedAt: seconds, kindSymbol: "waveform", isLive: false, source: source,
                       heardAtMs: heardAtMs ?? seconds * 1000)
    }

    @Test("listened is the last position, not the writing: a snapshot rewritten without listening stays out")
    func writtenIsNotHeard() {
        let pass = [row("book-before", .audiobooks, at: 4_000)]
        let restored = snapshot("hidden", .audiobooks, savedAt: 20, heardAtMs: 6_000)
        #expect(WidgetRows.withTitle(of: restored, at: Date(timeIntervalSince1970: 21), in: pass, passAtMs: 10_000) == pass,
                "a title written anew after the pass, but heard before it, came back")
        var station = snapshot("radio:x", .radio, savedAt: 12, playing: true)
        station.heardAtMs = nil
        #expect(station.heardMs == 12_000, "a playing station without a position is heard while it plays")
        station.isPlaying = false
        #expect(station.heardMs == nil)
        #expect(snapshot("again", .audiobooks, savedAt: 20, heardAtMs: 6_000, playing: true).heardMs == 20_000,
                "a title playing again counts from this write, not from its older position")
        #expect(WidgetRows.withTitle(of: station, at: Date(), in: pass, passAtMs: 10_000) == pass)
    }

    @Test("through the real player: a title the pass left out and that plays again is in its row while listening", .needsAudio, .ownStores, .ownWidgetFiles)
    func aTitleHeardAgainStandsInItsRow() async throws {
        let ticks = TickWorkTests()
        let file = try ticks.tone(seconds: 12)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "widget-again-\(UUID().uuidString)"
        let heard = Date().timeIntervalSince1970 * 1000 - 3_600_000
        ListeningStore.record(id, position: 3, duration: 12, atMs: heard)
        ContinueHiddenStore.hide(id: id, lastUpdate: heard)
        defer { ContinueHiddenStore.show(id: id) }
        let pass = [row("book-before", .audiobooks, at: heard - 60_000)]
        let passAt = Date().timeIntervalSince1970 * 1000
        let model = PlayerViewModel(provider: TrackFileSizeTests.SizedProvider(original: false),
                                    localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: TrackFileSizeTests.book(id, path: file.path, size: 1, seconds: 12))
        model.play()
        let written = try #require(WidgetSnapshot.load(), "the precondition: the play wrote a snapshot")
        #expect(written.itemId == id && written.isPlaying, "the precondition: the snapshot of the play")
        let shown = WidgetRows.withTitle(of: written, at: Date(), in: pass, passAtMs: passAt)
        let large = WidgetRows.shown(shown, layout: .large(Set(WidgetSource.allCases)), accessibilitySize: false)
        #expect(large.first?.itemId == id, "the title playing again is missing from its row: \(large.map(\.itemId))")
        #expect(written.source == .audiobooks, "the player's title carries no source, so it joins no row")
        #expect(ContinueRows.load() == nil, "the player writes the home pass's rows")
        model.stop()
    }

    @Test("through the real player: a title the restore loads without listening does not lie back over the pass", .needsAudio, .ownStores, .ownWidgetFiles)
    func aRestoredTitleStaysOut() async throws {
        let ticks = TickWorkTests()
        let file = try ticks.tone(seconds: 12)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "widget-restore-\(UUID().uuidString)"
        let heard = Date().timeIntervalSince1970 * 1000 - 3_600_000
        ListeningStore.record(id, position: 3, duration: 12, atMs: heard)
        ContinueHiddenStore.hide(id: id, lastUpdate: heard)
        defer { ContinueHiddenStore.show(id: id) }
        let pass = [row("book-before", .audiobooks, at: heard - 60_000)]
        let passBefore = Date().timeIntervalSince1970 * 1000
        // The restore at start: the title opens without playing, and the load writes the snapshot.
        let model = PlayerViewModel(provider: TrackFileSizeTests.SizedProvider(original: false),
                                    localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: TrackFileSizeTests.book(id, path: file.path, size: 1, seconds: 12))
        let written = try #require(WidgetSnapshot.load(), "the precondition: the load wrote a snapshot")
        #expect(written.itemId == id && written.source != nil && !written.isPlaying)
        #expect(written.heardAtMs == heard, "the load counts as heard: \(String(describing: written.heardAtMs))")
        #expect(WidgetRows.withTitle(of: written, at: Date(), in: pass, passAtMs: passBefore) == pass,
                "pass before the restore: the hidden title came back")
        let passAfter = Date().timeIntervalSince1970 * 1000
        #expect(WidgetRows.withTitle(of: written, at: Date(), in: pass, passAtMs: passAfter) == pass,
                "pass after the restore: the hidden title came back")
        model.stop()
    }

    @Test("same rows, but the new pass leaves out the snapshot's title: the widget reloads")
    func aPassThatLeavesTheTitleOutReloads() {
        let heard = snapshot("x", .audiobooks, savedAt: 30, heardAtMs: 15_000)
        #expect(WidgetRows.passMovesTitle(oldPassAtMs: 10_000, newPassAtMs: 20_000, snapshot: heard))
        #expect(!WidgetRows.passMovesTitle(oldPassAtMs: 16_000, newPassAtMs: 20_000, snapshot: heard), "already out before")
        #expect(!WidgetRows.passMovesTitle(oldPassAtMs: 10_000, newPassAtMs: 14_000, snapshot: heard), "still in after")
        #expect(WidgetRows.passMovesTitle(oldPassAtMs: nil, newPassAtMs: 20_000, snapshot: heard))
        #expect(!WidgetRows.passMovesTitle(oldPassAtMs: 10_000, newPassAtMs: 20_000, snapshot: nil))
    }

    @Test("a changed source takes only the rows of its titles, without waiting for a pass", .ownWidgetFiles)
    @MainActor
    func aSourceChangeKeepsWhatIsStillThere() async {
        let track = FreeCatalog.jamendoPrefix + "t1"
        let freeBook = FreeCatalog.librivoxPrefix + "b1"
        // The session's answers with every source off but Subsonic: the
        // catalogue says false always, RSS without a subscription too.
        let onlySubsonic: (String) -> Bool = { ItemNamespace.isSubsonic($0) }
        let table: [(id: String, stands: Bool, what: String)] = [
            (track, true, "a catalogue track"),
            (freeBook, true, "a free audiobook"),
            ("rss:feed:ep", true, "an episode of a browsed show"),
            ("radio:rb:x", true, "a station with the radio off"),
            ("sub:album:1", true, "an album of a source still on"),
            ("li_book", false, "a book with the server signed out"),
            ("jf:album:2", false, "an album of a music server switched off"),
            ("abspod:ep", false, "an episode of the server's podcasts switched off"),
        ]
        for entry in table {
            #expect(ContinueBySource.standsAfterSwitch(entry.id, sourceRead: onlySubsonic) == entry.stands,
                    "\(entry.what)")
        }
        let stored = ContinueRows(rows: table.enumerated().map { row($1.id, .audiobooks, at: Double(8 - $0) * 1_000) },
                                  passAtMs: 9_000)
        let kept = ContinueBySource.keepingStanding(stored, snapshotItemId: track, nowMs: 20_000, sourceRead: onlySubsonic)
        #expect(kept.rows.map(\.itemId) == table.filter(\.stands).map(\.id), "a row that stands went, or one that went stayed")
        #expect(kept.passAtMs == 9_000, "a title heard after the last pass would no longer join")
        let gone = ContinueBySource.keepingStanding(stored, snapshotItemId: "li_book", nowMs: 20_000, sourceRead: onlySubsonic)
        #expect(gone.passAtMs == 20_000, "the snapshot's title lost its source and would join again")
        let none = ContinueBySource.keepingStanding(nil, snapshotItemId: nil, nowMs: 20_000, sourceRead: onlySubsonic)
        #expect(none.rows.isEmpty && none.passAtMs == 20_000)
        // The same cut on the file the widget reads.
        #expect(stored.save())
        await ContinueRowsWriter.keepStanding(onlySubsonic)
        #expect(ContinueRows.load()?.rows.map(\.itemId) == table.filter(\.stands).map(\.id),
                "a change of sources no longer cuts the rows the widget reads")
        // The same with the sources themselves, as the session asks it.
        #expect(stored.save())
        let signedIn = MockProvider(), signedOut = MockProvider(), unread = MockProvider()
        signedOut.available = false
        unread.available = false
        unread.unknownAccess = true
        await ContinueRowsWriter.keepStanding(provider: { id in
            ItemNamespace.isSubsonic(id) ? signedIn : ItemNamespace.isJellyfin(id) ? unread : signedOut
        })
        #expect(ContinueRows.load()?.rows.map(\.itemId) == table.filter { $0.stands || $0.id == "jf:album:2" }.map(\.id),
                "a title of a source signed in or not read yet went, or one of a source signed out stayed")
        #expect(ContinueBySource.sourceStands(available: false, accessUnknown: true),
                "a source whose access is not read yet counts as signed out")
        #expect(ContinueBySource.sourceStands(available: true, accessUnknown: false))
        #expect(!ContinueBySource.sourceStands(available: false, accessUnknown: false))
    }

    /// The one place a sign out calls (`theFormerServerIsForgottenInOnePlace`
    /// holds that `logout` calls it), with a player of its own.
    @Test("after signing out of the server no rows remain, through the one place that the sign out calls", .ownWidgetFiles)
    @MainActor
    func aSignOutForgetsTheRows() async throws {
        // A pass of now: an older one than the stored would be refused (`takesPass`).
        await ContinueRowsWriter.write([row("li_old-server", .audiobooks, at: 1_000)],
                                       passAtMs: Date().timeIntervalSince1970 * 1000)
        #expect(ContinueRows.load()?.rows.isEmpty == false, "the precondition: rows of the server")
        let signedOutAt = Date().timeIntervalSince1970 * 1000
        await AuthViewModel.forgetFormerServer(player: CoordinatorRig.make(provider: MockProvider()))
        let after = try #require(ContinueRows.load())
        #expect(after.rows.isEmpty, "the rows of the signed-out server stand: \(after.rows.map(\.itemId))")
        #expect((after.passAtMs ?? 0) >= signedOutAt, "the moment of the sign-out keeps an older snapshot out")
    }

    /// The one place of a sign out, without signing the session out: a
    /// player on a title of the server ends before the rows forget, so no
    /// snapshot of that title comes back; a station plays on and keeps its
    /// snapshot.
    @Test("the sign out forgets the snapshot with its cover only for a title of this server and ends its player first; a station stays", .ownWidgetFiles)
    @MainActor
    func aSignOutForgetsOnlyThisServersSnapshot() async throws {
        let ids: [(String, Bool)] = [("li_book", true), ("abspod:show#ep", true), ("radio:rb:x", false), ("rss:feed#ep", false),
                                     ("sub:album:1", false), ("jf:song:1", false), ("local:file", false)]
        for (id, want) in ids {
            #expect(ItemNamespace.isAudiobookshelf(id) == want, "\(id)")
        }
        let coverURL = try #require(WidgetSnapshot.coverURL)
        for (id, gone) in [("li_old-server", true), ("radio:rb:station", false)] {
            let player = CoordinatorRig.make(provider: MockProvider())
            player._seedActivePlayerForUITest(item: LibraryItem(id: id, media: nil, addedAt: nil),
                                              detail: LibraryItemDetail(id: id, media: LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: nil),
                                                                        userMediaProgress: nil),
                                              chapters: [], currentChapterIndex: 0, isFallback: false)
            player.loadError = "Der Titel konnte nicht geladen werden."
            WidgetSnapshot(itemId: id, title: "Titel", author: nil, fraction: 0.5, remainingText: nil, isPlaying: false).save()
            try Data([0x89]).write(to: coverURL)
            await AuthViewModel.forgetFormerServer(player: player)
            #expect((player.viewModel == nil) == gone && (player.activeItem == nil) == gone, "\(id): the player")
            #expect((player.loadError == nil) == gone, "\(id): the sentence of a failed load")
            #expect((WidgetSnapshot.load() == nil) == gone, "\(id): the snapshot")
            #expect(FileManager.default.fileExists(atPath: coverURL.path) == !gone, "\(id): its cover")
        }
    }

    /// A Jellyfin or Subsonic server whose address changes takes its titles
    /// out of the widget's rows, and the player's snapshot with them, at
    /// the family's one place; the same address changes nothing.
    @Test("a change of address for Jellyfin or Subsonic takes rows and snapshot of the old server out of the widget, the same address nothing",
          .ownStores, .ownWidgetFiles)
    @MainActor
    func anAddressSwitchForgetsTheFormerServersRows() async throws {
        let coverURL = try #require(WidgetSnapshot.coverURL)
        let ids = ["jf:song:1", "sub:album:1", "rss:feed#ep", "li_book", "radio:rb:x"]
        let families: [(name: String, owns: (String) -> Bool, store: (String) -> Void,
                        forget: (String, PlayerCoordinator) -> Bool)] = [
            ("Jellyfin", ItemNamespace.isJellyfin, { AppStorageKeys.jellyfinServerURLValue = $0 },
             { JellyfinProvider.forgetAccessOnSwitch(to: $0, player: $1) }),
            ("Subsonic", ItemNamespace.isSubsonic, { AppStorageKeys.subsonicServerURLValue = $0 },
             { SubsonicProvider.forgetAccessOnSwitch(to: $0, player: $1) }),
        ]
        func playing(_ id: String) -> PlayerCoordinator {
            let player = CoordinatorRig.make(provider: MockProvider())
            player._seedActivePlayerForUITest(item: LibraryItem(id: id, media: nil, addedAt: nil),
                                              detail: LibraryItemDetail(id: id, media: LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: nil),
                                                                        userMediaProgress: nil),
                                              chapters: [], currentChapterIndex: 0, isFallback: false)
            player.loadError = "Der Titel konnte nicht geladen werden."
            return player
        }
        for family in families {
            for (to, switches) in [("https://old.example", false), ("https://new.example", true)] {
                family.store("https://old.example")
                await ContinueRowsWriter.write(ids.enumerated().map { row($1, .music, at: Double(9 - $0) * 1_000) },
                                               passAtMs: Date().timeIntervalSince1970 * 1000)
                let heard = try #require(ids.first(where: family.owns))
                WidgetSnapshot(itemId: heard, title: "Titel", author: nil, fraction: 0.5, remainingText: nil, isPlaying: false).save()
                try Data([0x89]).write(to: coverURL)
                let player = playing(heard)
                #expect(family.forget(to, player) == switches, "\(family.name) \(to): the switch")
                let want = ids.filter { !(switches && family.owns($0)) }
                await eventually("\(family.name) \(to): the rows") { ContinueRows.load()?.rows.map(\.itemId) == want }
                #expect((WidgetSnapshot.load() == nil) == switches, "\(family.name) \(to): the snapshot")
                #expect(FileManager.default.fileExists(atPath: coverURL.path) == !switches, "\(family.name) \(to): its cover")
                #expect((player.viewModel == nil) == switches && (player.activeItem == nil) == switches
                        && (player.loadError == nil) == switches, "\(family.name) \(to): the player of the former server")
            }
            // A player on a station stays when a music server changes its address.
            family.store("https://old.example")
            await ContinueRowsWriter.write(ids.enumerated().map { row($1, .music, at: Double(9 - $0) * 1_000) },
                                           passAtMs: Date().timeIntervalSince1970 * 1000)
            let station = playing("radio:rb:x")
            #expect(family.forget("https://other.example", station))
            await eventually("\(family.name): the rows of the former server leave") {
                ContinueRows.load()?.rows.contains { family.owns($0.itemId) } == false
            }
            #expect(station.viewModel != nil && station.activeItem?.id == "radio:rb:x", "\(family.name): the station plays on")
        }
    }

    @Test("two writers, no loss: what the pass took out, the player does not put back")
    func thePlayerNeverWritesTheRows() {
        let home = [row("book", .audiobooks, at: 1_000), row("ep", .podcasts, at: 900)]
        let shown = WidgetRows.withTitle(of: snapshot("song", .music, savedAt: 2), at: Date(timeIntervalSince1970: 3),
                                         in: home, passAtMs: 1_500)
        #expect(shown.map(\.itemId) == ["song", "book", "ep"], "the rows are the pass's rows and the playing title")
    }

    @Test("the widget draws anew after a pass that changed its rows or leaves the snapshot's title out, not after the same pass again",
          .ownWidgetFiles)
    @MainActor
    func thePassReloadsTheWidget() async {
        var reloads = 0
        func pass(_ rows: [WidgetSourceRow], at ms: Double) async -> Int {
            reloads = 0
            await ContinueRowsWriter.write(rows, passAtMs: ms, reload: { reloads += 1 })
            return reloads
        }
        let rows = [row("li_a", .audiobooks, at: 1_000)]
        #expect(await pass(rows, at: 10_000) > 0, "new rows stand in the file and not in the widget")
        #expect(await pass(rows, at: 11_000) == 0, "the same rows cost a reload")
        snapshot("x", .audiobooks, savedAt: 30, heardAtMs: 15_000).save()
        #expect(await pass(rows, at: 12_000) == 0, "the snapshot's title is still in")
        #expect(await pass(rows, at: 20_000) > 0, "the pass leaves the snapshot's title out, and the widget still shows it")
        #expect(await pass([], at: 19_000) == 0)
        #expect(ContinueRows.load()?.rows == rows, "a pass older than the stored one wrote over it")
    }

    @Test("the line under a row's title: compact only the time or live, a title nobody started names who made it at every size")
    func theLineUnderTheTitle() {
        func line(_ fraction: Double?, _ remaining: String?, subtitle: String? = "Band", live: Bool = false,
                  compact: Bool) -> [String?] {
            let row = WidgetSourceRow(source: .music, itemId: "x", title: "t", subtitle: subtitle, fraction: fraction,
                                      remainingText: remaining, isLive: live, kindSymbol: "waveform", cover: nil, playedAt: 1)
            let detail = row.detail(compact: compact)
            return [detail.subtitle, detail.time]
        }
        #expect(line(0.5, "3 min", compact: false) == ["Band", "3 min"])
        #expect(line(0.5, "3 min", compact: true) == [nil, "3 min"])
        #expect(line(0, "40 min", compact: false) == ["Band", ""], "a title nobody started shows its whole length as time left")
        #expect(line(0, "40 min", compact: true) == ["Band", ""], "a size hides who made a title nobody started")
        #expect(line(nil, nil, live: true, compact: false) == ["Band", String(localized: "Live")])
        #expect(line(nil, nil, live: true, compact: true) == [nil, String(localized: "Live")])
        #expect(line(0.5, nil, subtitle: "", compact: false) == [nil, ""], "an empty name stands as a gap before the time")
    }

    @Test("two writers, no loss: the playing title is in its row, even if the pass does not know it")
    func thePlayingTitleStandsInItsRow() {
        let home = [row("book-old", .audiobooks, at: 1_000), row("ep", .podcasts, at: 900)]
        let playing = snapshot("book-now", .audiobooks, savedAt: 5)
        let shown = WidgetRows.withTitle(of: playing, at: Date(timeIntervalSince1970: 6), in: home, passAtMs: 1_500)
        let large = WidgetRows.shown(shown, layout: .large(Set(WidgetSource.allCases)), accessibilitySize: false)
        #expect(large.map(\.itemId) == ["book-now", "ep"], "the playing book stands in the audiobooks row")
        #expect(large.first?.playedAt == 5_000 && large.first?.fraction == 0.4)
        #expect(WidgetRows.withTitle(of: snapshot("x", nil, savedAt: 9), at: Date(), in: home, passAtMs: 1_500) == home,
                "a snapshot without a source joins no row")
        #expect(WidgetRows.withTitle(of: nil, at: Date(), in: home, passAtMs: 1_500) == home)
        #expect(WidgetRows.withTitle(of: playing, at: Date(), in: home, passAtMs: nil).contains { $0.itemId == "book-now" },
                "a file without the moment of its pass takes the snapshot's title in")
    }

    @Test("a title the latest pass left out (finished, hidden, account gone) is in no row, even if the snapshot carries it")
    func aTitleThePassLeftOutStaysOut() {
        let pass = [row("book-before", .audiobooks, at: 4_000), row("ep", .podcasts, at: 3_000)]
        // Finished, hidden or no longer this account's: the pass at 10 s left X out, the snapshot of X is older.
        for left in ["finished", "hidden", "other-account"] {
            let shown = WidgetRows.withTitle(of: snapshot(left, .audiobooks, savedAt: 6), at: Date(timeIntervalSince1970: 11),
                                             in: pass, passAtMs: 10_000)
            #expect(shown == pass, "\(left) came back into the rows: \(shown.map(\.itemId))")
            let large = WidgetRows.shown(shown, layout: .large(Set(WidgetSource.allCases)), accessibilitySize: false)
            #expect(large.first?.itemId == "book-before", "the audiobooks row shows \(left) instead of the book before")
        }
        // Heard after the pass: the pass could not know it yet.
        let after = WidgetRows.withTitle(of: snapshot("new", .audiobooks, savedAt: 12), at: Date(timeIntervalSince1970: 13),
                                         in: pass, passAtMs: 10_000)
        #expect(after.first?.itemId == "new")
        // The pass knows the title with a newer moment than the snapshot: its row stands.
        let newer = [row("book-before", .audiobooks, at: 14_000)]
        #expect(WidgetRows.withTitle(of: snapshot("book-before", .audiobooks, savedAt: 12), at: Date(timeIntervalSince1970: 15),
                                     in: newer, passAtMs: 14_500) == newer)
    }

    @Test("without rows large also shows the one title, „Noch nichts gehört“ only without a snapshot")
    func theFaceWithoutRows() {
        typealias Row = (wide: Bool, rows: Bool, snapshot: Bool, want: ContinueFace)
        let table: [Row] = [
            (true, true, true, .rows),
            (true, false, true, .oneTitle),
            (true, false, false, .nothingYet),
            (true, true, false, .rows),
            (false, true, true, .oneTitle),
            (false, false, true, .oneTitle),
            (false, false, false, .nothingYet),
        ]
        for row in table {
            #expect(ContinueFace.of(showsRowsAtThisSize: row.wide, hasRows: row.rows, hasSnapshot: row.snapshot) == row.want,
                    "\(row)")
        }
    }

    /// The kind of a row is the tab of its title, the kind the app's mark of
    /// a mixed row asks, and its symbol the one the writer stores.
    @Test("the mark per kind: book, episode, album and station carry the kind of their tab, the same as the app's mark")
    func theKindOfEachRow() throws {
        let kinds: [(id: String, kind: MediaType)] = [("li_book", .audiobooks), ("rss:feed#ep", .podcasts),
                                                      ("sub:album:1", .music), ("radio:station", .radio)]
        for (id, kind) in kinds {
            let card = ContinueBySource.Card(title: "Titel", subtitle: nil, kindSymbol: MediaFamily.placeholderSymbol(for: id),
                                             markedForm: nil, isLive: id.hasPrefix("radio:"))
            let row = try #require(ContinueBySource.rows(of: [(id, 1)]) { _ in card }.first, "\(id): the precondition, a row")
            #expect(row.kind == kind, "\(id): \(String(describing: row.kind))")
            #expect(row.kind == MediaFamily.kind(for: id), "\(id): the widget's mark and the app's ask different kinds")
            #expect(row.kind?.systemImage == row.kindSymbol, "\(id): the mark and the stored symbol differ")
        }
    }
}
#endif
