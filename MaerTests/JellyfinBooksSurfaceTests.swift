// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The surface the folded Jellyfin book reaches the audiobook shelf through.
/// The fold itself was built and witnessed before this, but nothing asked it:
/// the shelf merges every secondary source that serves audiobooks, and this
/// source served music only. These cases hold the seam that changed.
@Suite struct JellyfinBooksSurfaceTests {

    /// The listing of one folder, as the test bench answers it: three files of
    /// one book, the first played through, the second half way in.
    private let booksWire = """
    {"Items":[
      {"Id":"f1","Name":"Teil 1","Type":"AudioBook","ParentId":"folder","Album":"Probebuch",
       "IndexNumber":1,"RunTimeTicks":6000000000,
       "UserData":{"Played":true,"PlaybackPositionTicks":0,"LastPlayedDate":"2026-09-15T06:00:00.0000000Z"}},
      {"Id":"f2","Name":"Teil 2","Type":"AudioBook","ParentId":"folder","Album":"Probebuch",
       "IndexNumber":2,"RunTimeTicks":6000000000,
       "UserData":{"Played":false,"PlaybackPositionTicks":3000000000,"LastPlayedDate":"2026-09-15T07:00:00.0000000Z"}},
      {"Id":"f3","Name":"Teil 3","Type":"AudioBook","ParentId":"folder","Album":"Probebuch",
       "IndexNumber":3,"RunTimeTicks":6000000000,"UserData":{"Played":false}}
    ]}
    """

    private func files() throws -> [JFItem] {
        try JSONDecoder().decode(JFItemsResult.self, from: Data(booksWire.utf8)).items ?? []
    }

    // MARK: - What the source serves

    @Test("a server with a books library serves both types without anyone assigning anything")
    func aServerWithABooksLibraryServesBoth() {
        let withBooks = SourceModes.fromServerNamedLibraries(hasBooksLibrary: true)
        #expect(withBooks.serves(.music))
        #expect(withBooks.serves(.audiobooks))
        #expect(withBooks.types == [.music, .audiobooks])
    }

    @Test("without a books library the source stays music, and the audiobook tab does not see it")
    func aServerWithoutABooksLibraryStaysMusic() {
        let musicOnly = SourceModes.fromServerNamedLibraries(hasBooksLibrary: false)
        #expect(musicOnly.serves(.music))
        #expect(!musicOnly.serves(.audiobooks))
        // The pair cannot claim a third type, whatever the server reports.
        #expect(!musicOnly.serves(.podcasts))
        #expect(!SourceModes.fromServerNamedLibraries(hasBooksLibrary: true).serves(.radio))
    }

    /// The gate the shelf asks is `mediaTypes`, and it must be able to say
    /// audiobooks at all, and what it then hands over are the books of that
    /// library, not the albums.
    @Test("the source names audiobooks as soon as the library is known and hands over its books, unless the tab or the source is off", .ownStores)
    @MainActor
    func theSourceCanNameAudiobooks() async throws {
        let stand = try await JellyfinStand.start(["/Users/u/Items?ParentId=v-books": booksWire])
        defer { stand.stop() }
        AppStorageKeys.jellyfinEnabledValue = true
        #expect(stand.provider.mediaTypes == [.music], "without a known books library the audiobook tab sees the source")
        #expect(try await stand.provider.fetchLibraryItems(for: .audiobooks).isEmpty)
        #expect(stand.server.requests.isEmpty, "the server was asked for books it does not hold")

        AppStorageKeys.jellyfinBooksViewIdValue = "v-books"
        #expect(stand.provider.mediaTypes == [.music, .audiobooks])
        #expect(stand.provider.servingSignature(for: .audiobooks) == "v-books")
        #expect(stand.provider.servingSignature(for: .music).isEmpty)
        let books = try await stand.provider.fetchLibraryItems(for: .audiobooks)
        #expect(books.map(\.title) == ["Probebuch"], "the three files of one book came as \(books.map(\.title))")

        AppStorageKeys.audiobooksTabEnabledValue = false
        #expect(stand.provider.mediaTypes == [.music])
        AppStorageKeys.jellyfinEnabledValue = false
        #expect(stand.provider.mediaTypes.isEmpty)
    }

    @Test("the books library is fetched under its own id, not under the source abbreviation")
    func booksAreFetchedUnderTheirOwnLibraryId() {
        let libraryId = JellyfinProvider.libraryId(booksViewId: "v-books")
        #expect(libraryId == "jf:books:v-books")
        #expect(JellyfinProvider.booksViewId(fromLibraryId: libraryId) == "v-books")
        // The provider slug is the MUSIC answer. A books fetch that fell back
        // to it would silently list albums in the audiobook shelf.
        #expect(JellyfinProvider.booksViewId(fromLibraryId: "jf") == nil)
    }

    // MARK: - What the shelf shows as progress

    @Test("the shelf progress comes from the listing itself, at the furthest point")
    func theShelfReadsItsProgressFromTheListing() throws {
        let groups = JellyfinBookFold.fold(try files())
        let group = try #require(groups.first)
        #expect(group.isFolded)
        let progress = try #require(JellyfinProvider.bookProgress(for: group))
        // Track 1 played (600 s) plus 300 s into track 2, of 1800 s total.
        #expect(abs((progress.currentTime ?? 0) - 900) < 0.5)
        #expect(abs(progress.fraction - 0.5) < 0.01)
        #expect(!progress.isFinished, "ein Buch mit einer ungehoerten Spur ist nicht fertig")
        // The newest LastPlayedDate of the files is what the row sorts by.
        #expect(progress.lastUpdate == JellyfinProvider.epochMs(fromJFDate: "2026-09-15T07:00:00.0000000Z"))
    }

    @Test("a book without any position reports no progress")
    func anUntouchedBookReportsNothing() throws {
        let wire = """
        {"Items":[
          {"Id":"g1","Name":"Teil 1","Type":"AudioBook","ParentId":"folder","Album":"Neu",
           "IndexNumber":1,"RunTimeTicks":6000000000},
          {"Id":"g2","Name":"Teil 2","Type":"AudioBook","ParentId":"folder","Album":"Neu",
           "IndexNumber":2,"RunTimeTicks":6000000000}
        ]}
        """
        let items = try JSONDecoder().decode(JFItemsResult.self, from: Data(wire.utf8)).items ?? []
        let group = try #require(JellyfinBookFold.fold(items).first)
        #expect(JellyfinProvider.bookProgress(for: group) == nil,
                "ohne Position darf kein Balken entstehen, sonst steht jedes Buch bei null Prozent im Regal")
    }

    @Test("a book listened through reports finished")
    func aBookPlayedThroughReportsFinished() throws {
        let wire = """
        {"Items":[
          {"Id":"h1","Name":"Teil 1","Type":"AudioBook","ParentId":"folder","Album":"Fertig",
           "IndexNumber":1,"RunTimeTicks":6000000000,"UserData":{"Played":true}},
          {"Id":"h2","Name":"Teil 2","Type":"AudioBook","ParentId":"folder","Album":"Fertig",
           "IndexNumber":2,"RunTimeTicks":6000000000,"UserData":{"Played":true}}
        ]}
        """
        let items = try JSONDecoder().decode(JFItemsResult.self, from: Data(wire.utf8)).items ?? []
        let group = try #require(JellyfinBookFold.fold(items).first)
        let progress = try #require(JellyfinProvider.bookProgress(for: group))
        #expect(progress.isFinished)
        #expect(progress.fraction == 1)
    }

    @Test("the server's answer carries the date of the last playback")
    func theWirePayloadCarriesTheLastPlayedDate() throws {
        let file = try #require(try files().first)
        #expect(file.userData?.lastPlayedDate == "2026-09-15T06:00:00.0000000Z")
        #expect(JellyfinProvider.epochMs(fromJFDate: file.userData?.lastPlayedDate) != nil)
    }

    // MARK: - The shelf notices a source that starts serving books

    @Test("the signature of the secondary sources changes only when the SET changes")
    func theSignatureFollowsTheSetAndNothingElse() {
        let none = LibraryViewModel.secondarySignature(of: [
            ("jf", false, true, ""), ("local", true, false, "")])
        #expect(none.isEmpty, "keine Quelle bedient Buecher, also steht nichts in der Kennung")

        let withJellyfin = LibraryViewModel.secondarySignature(of: [
            ("jf", true, true, ""), ("local", true, false, "")])
        #expect(withJellyfin == "jf|")
        #expect(withJellyfin != none, "eine Quelle faengt an, Buecher zu bedienen: das Regal muss nachziehen")

        // A plain announcement (a client rebuilt with the same answer) leaves
        // the set alone, and then the shelf must NOT ask the servers again.
        let announcedAgain = LibraryViewModel.secondarySignature(of: [
            ("local", true, false, ""), ("jf", true, true, "")])
        #expect(announcedAgain == withJellyfin, "dieselbe Menge in anderer Reihenfolge ist dieselbe Kennung")

        let alsoLocal = LibraryViewModel.secondarySignature(of: [
            ("jf", true, true, ""), ("local", true, true, "")])
        #expect(alsoLocal == "jf|,local|")
        #expect(alsoLocal != withJellyfin)
    }

    /// The signature alone does NOT stop a second announcement, and that
    /// was the finding: `secondarySignature` is written only at the END of
    /// `reloadLocalCache`, so every announcement that arrives
    /// during the two `await`s still sees the old value and gets
    /// through. One switch produces three of them, and then three runs ask
    /// every secondary source over the network at the same time.
    ///
    /// Discarding would be the opposite error: the announcement during the run
    /// can be exactly the one that matters.
    @Test("a second announcement is remembered, not discarded and not run twice")
    func aSecondAnnouncementIsRememberedNotRun() {
        typealias Step = LibraryViewModel.SecondaryRefreshStep
        #expect(LibraryViewModel.secondaryRefreshStep(signatureChanged: false, running: false) == Step.skip,
                "nichts hat sich geaendert, also kostet es keine Anfrage")
        #expect(LibraryViewModel.secondaryRefreshStep(signatureChanged: false, running: true) == Step.skip,
                "auch waehrend eines Laufs bleibt eine unveraenderte Menge folgenlos")
        #expect(LibraryViewModel.secondaryRefreshStep(signatureChanged: true, running: false) == Step.run)
        #expect(LibraryViewModel.secondaryRefreshStep(signatureChanged: true, running: true) == Step.queue,
                "die zweite Ankuendigung wird gemerkt, damit sie nicht verlorengeht")
    }

    // MARK: - And from what it serves, not only THAT it serves

    /// The case that fails today. The books library on the server becomes
    /// another one: the same source, still reachable, keeps serving
    /// books. Only the ids on the shelf now belong to a library
    /// that nobody asks any more, and a tap on one lands at a source
    /// that does not know it.
    ///
    /// The wake-up call arrives correctly (`refreshKnownLibraries` calls it), it
    /// is discarded at the gate because the signature does not see it.
    @Test("the same source with a DIFFERENT library is a different signature")
    func aLibraryThatBecomesAnotherOneMovesTheSignature() {
        let libraryA = LibraryViewModel.secondarySignature(of: [("jf", true, true, "A")])
        let libraryB = LibraryViewModel.secondarySignature(of: [("jf", true, true, "B")])
        #expect(libraryA != libraryB,
                "Buecher-Bibliothek A wird B: das Regal traegt sonst Kennungen, die niemand mehr bedient")
    }

    /// The opposite direction, and without it the gate would merely be unhinged. The
    /// network price is the reason it stands at all: one switch
    /// produces three announcements, and three runs ask every secondary source
    /// at the same time over the network.
    @Test("the same library announced twice costs no request")
    func thesameLibraryAnnouncedTwiceCostsNothing() {
        let once = LibraryViewModel.secondarySignature(of: [("jf", true, true, "A")])
        let again = LibraryViewModel.secondarySignature(of: [("jf", true, true, "A")])
        #expect(once == again)
    }

    /// And the half that carries the objection: `serving` is in the
    /// mapped value, NOT in the filter. If it could decide WHICH
    /// sources count, a music library would make the book shelf shuffle
    /// anew, exactly the price the gate stands against.
    /// That is why `servingSignature` answers per KIND, and here stands the
    /// answer for books.
    @Test("a source without books is not in it, whatever it serves from")
    func whatAMusicOnlySourceServesCannotReachTheBookShelf() {
        let musicMoved = LibraryViewModel.secondarySignature(of: [("jf", false, true, "andere-musik")])
        #expect(musicMoved.isEmpty,
                "eine Quelle, die keine Buecher bedient, bewegt das Buch-Regal nicht")
    }

    /// That is why this witness asks a source of its own as an EXISTENTIAL,
    /// not as a concrete type: only then does it measure the binding
    /// instead of the implementation.
    @Test("the answer of the source survives the way through the existential")
    @MainActor
    func theAnswerSurvivesTheExistential() {
        let source = BooksSource(books: ["b1"], serving: "a-books-library")
        let throughTheBox: any AudioProvider = source
        #expect(source.servingSignature(for: .audiobooks) == "a-books-library")
        #expect(throughTheBox.servingSignature(for: .audiobooks) == "a-books-library",
                "through `any AudioProvider` the default answers, so the requirement stands only in the extension")
    }

    /// A source of audiobooks with what it holds, what it serves them from
    /// and how often it was asked for them.
    @MainActor
    private final class BooksSource: AudioProvider {
        var books: [String]
        var serving: String
        var types: Set<MediaType>
        var isAvailable: Bool
        private(set) var asked = 0
        /// Runs while the source is asked, as an announcement in the middle does.
        var whileAsked: () async -> Void = {}

        init(books: [String], serving: String, types: Set<MediaType> = [.audiobooks], isAvailable: Bool = true) {
            self.books = books
            self.serving = serving
            self.types = types
            self.isAvailable = isAvailable
        }

        var providerId: String { "books-stand-in" }
        var mediaTypes: Set<MediaType> { types }
        func servingSignature(for type: MediaType) -> String { serving }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { [:] }
        var accessUnknown: Bool { false }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] {
            asked += 1
            let held = books
            await whileAsked()
            return held.map { LibraryItem(id: $0, media: nil, addedAt: nil) }
        }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail { throw URLError(.fileDoesNotExist) }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { nil }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    @Test("a source that does not serve the type or is not ready is not in it")
    func onlyServingAndAvailableSourcesCount() {
        #expect(LibraryViewModel.secondarySignature(of: [("jf", true, false, "")]).isEmpty,
                "nicht bereit heisst nicht im Regal")
        #expect(LibraryViewModel.secondarySignature(of: [("jf", false, true, "")]).isEmpty,
                "bedient keine Buecher heisst nicht im Regal")
    }

    // MARK: - The shelf

    /// The shelf's own half of the same seam: the merge that lets a second
    /// source into the audiobook tab, first as a rule with its cases, then
    /// on the shelf itself.
    @Test("the rule: the shelf mixes in every available source of audiobooks, never the main one")
    func whatTheShelfMixesIn() {
        #expect(LibraryViewModel.mixesIn(isMain: false, servesBooks: true, available: true), "a books source is mixed in")
        #expect(!LibraryViewModel.mixesIn(isMain: true, servesBooks: true, available: true), "the main source never twice")
        #expect(!LibraryViewModel.mixesIn(isMain: false, servesBooks: false, available: true), "a music-only source stays out")
        #expect(!LibraryViewModel.mixesIn(isMain: false, servesBooks: true, available: false), "an unavailable source stays out")
    }

    @Test("the shelf shows the books of a source that announces them, leaves out music and what is away, and asks no source twice for the same announcement")
    @MainActor
    func theShelfMergesEverySourceThatServesAudiobooks() async {
        let prefix = UUID().uuidString
        let shelf = LibraryViewModel(provider: MockProvider(), database: OwnDatabase.make())
        let books = BooksSource(books: ["\(prefix)-a"], serving: "A")
        let music = BooksSource(books: ["\(prefix)-album"], serving: "M", types: [.music])
        let away = BooksSource(books: ["\(prefix)-away"], serving: "W", isAvailable: false)
        func shown() -> Set<String> { Set(shelf.entries.map(\.id).filter { $0.hasPrefix(prefix) }) }
        await shelf.refreshSecondarySources(from: [books, music, away])
        #expect(shown() == ["\(prefix)-a"])
        #expect((books.asked, music.asked, away.asked) == (1, 0, 0))
        await shelf.refreshSecondarySources(from: [away, music, books])
        #expect(books.asked == 1, "the same set announced again asked the source again")
        books.books = ["\(prefix)-b"]
        books.serving = "B"
        await shelf.refreshSecondarySources(from: [books, music, away])
        #expect(shown() == ["\(prefix)-b"], "another library of the same source left the old books on the shelf")
    }

    @Test("an announcement while the shelf asks is run once more after it, so the books that came meanwhile stand")
    @MainActor
    func anAnnouncementDuringTheRunIsRunAfterIt() async {
        let prefix = UUID().uuidString
        let shelf = LibraryViewModel(provider: MockProvider(), database: OwnDatabase.make())
        let books = BooksSource(books: ["\(prefix)-a"], serving: "A")
        books.whileAsked = { [weak books] in
            guard let books, books.asked == 1 else { return }
            books.books = ["\(prefix)-a", "\(prefix)-late"]
            await shelf.refreshSecondarySources(from: [books])
        }
        await shelf.refreshSecondarySources(from: [books])
        #expect(books.asked == 2, "the announcement in the middle was dropped, or asked beside the run: \(books.asked)")
        #expect(Set(shelf.entries.map(\.id).filter { $0.hasPrefix(prefix) }) == ["\(prefix)-a", "\(prefix)-late"])
    }

    @Test("a source that becomes another library while it answers is asked again at the next announcement")
    @MainActor
    func aLibraryThatChangesMidAnswerIsAskedAgain() async {
        let prefix = UUID().uuidString
        let shelf = LibraryViewModel(provider: MockProvider(), database: OwnDatabase.make())
        let books = BooksSource(books: ["\(prefix)-a"], serving: "A")
        func shown() -> [String] { shelf.entries.map(\.id).filter { $0.hasPrefix(prefix) } }
        books.whileAsked = { [weak books] in
            books?.books = ["\(prefix)-b"]
            books?.serving = "B"
        }
        await shelf.refreshSecondarySources(from: [books])
        #expect(shown() == ["\(prefix)-a"], "the precondition: the answer of the first library stands")
        await shelf.refreshSecondarySources(from: [books])
        #expect(shown() == ["\(prefix)-b"], "the books of the former library stay on the shelf")
        #expect(books.asked == 2)
        await shelf.refreshSecondarySources(from: [books])
        #expect(books.asked == 2, "the same announcement asked once more")
    }

    @Test("a round over the sources that a later one overtook lays nothing down")
    @MainActor
    func anOvertakenRoundLaysNothingDown() async {
        let prefix = UUID().uuidString
        let shelf = LibraryViewModel(provider: MockProvider(), database: OwnDatabase.make())
        let books = BooksSource(books: ["\(prefix)-a"], serving: "A")
        func shown() -> [String] { shelf.entries.map(\.id).filter { $0.hasPrefix(prefix) } }
        // The load asks the app's own sources, which do not hold this one.
        books.whileAsked = { [weak books] in
            guard books?.asked == 1 else { return }
            await shelf.loadLibrary()
        }
        await shelf.refreshSecondarySources(from: [books])
        #expect(shown().isEmpty, "the older round went over the newer one")
        await shelf.refreshSecondarySources(from: [books])
        #expect(books.asked == 2, "the older round left its mark, so the source is not asked again")
        #expect(shown() == ["\(prefix)-a"])
    }
}
#endif
