// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
import os
@testable import Maer

/// Providers that write over what they do not know, or into the wrong
/// place: the rule of each way, and the way itself against a server on the
/// loopback, with settings of the case's own.
@Suite(.ownStores)
struct ProviderStateTests {
    /// An Audiobookshelf server with one podcast library, one show and one
    /// episode of it.
    private final class Shelf: Sendable {
        let server: LoopbackServer
        private init(server: LoopbackServer) { self.server = server }

        static let rssId = "rss:\(PodcastIdentity.feedKey("https://feeds.example/state.xml")):g1"

        /// `me` answers the progress: nil refuses it.
        static func start(me: String?, onWrite: @escaping @Sendable () -> Void = {}) async throws -> Shelf {
            let shelf = Shelf(server: try await LoopbackServer.start { _ in .hangUp })
            shelf.answer(me: me, onWrite: onWrite)
            return shelf
        }

        func answer(me: String?, onWrite: @escaping @Sendable () -> Void = {}) {
            server.reply { request in
                switch request.path {
                case "/api/me": return .answer(me.map { .json($0) } ?? .status(404))
                case "/api/libraries": return .answer(.json(#"{"libraries": [{"id": "l", "name": "L", "mediaType": "podcast"}]}"#))
                case "/api/libraries/l/items": return .answer(.json(#"{"results": [{"id": "i"}]}"#))
                case "/api/items/i":
                    return .answer(.json(#"{"id": "i", "media": {"metadata": {"title": "Show", "feedUrl": "https://feeds.example/state.xml"}, "episodes": [{"id": "e", "title": "E", "duration": 600, "guid": "g1"}]}}"#))
                case let path where path.hasPrefix("/api/me/progress/") && request.method == "PATCH":
                    onWrite()
                    return .answer(.json("{}"))
                default: return .answer(.status(404))
                }
            }
        }

        var writes: [LoopbackServer.Request] { server.requests.filter { $0.method == "PATCH" } }

        @MainActor var provider: ABSPodcastProvider {
            ABSPodcastProvider(upNext: nil, known: ABSKnownEpisodes(database: nil),
                               heldUnfinished: HeldUnfinished(database: nil, kind: .absEpisodes),
                               server: APIClient(baseURL: server.url(), token: "token-1"))
        }
    }

    @MainActor private static var queuedMarks: [String: Bool] {
        AppStorageKeys.dictionary(AppStorageKeys.absPendingPlayedWrites) as? [String: Bool] ?? [:]
    }

    @Test("a mark written while the flush waited stays in the queue")
    func aMarkDuringTheFlushStays() {
        let sent = ["a": true, "b": true]
        let current = ["a": true, "b": false, "c": true]
        let after = ABSPlayedWriteRetry.remaining(sent: sent, settled: ["a", "b"], current: current)
        #expect(after["c"] == true, "a mark added while the flush waited went")
        #expect(after["b"] == false, "a mark changed while the flush waited went with the sent one")
        #expect(after["a"] == nil, "the sent mark that landed stays")
    }

    @Test("a mark set while the flush waits for the server stays queued")
    @MainActor
    func theFlushAsksTheQueueRule() async throws {
        let own = try #require(OwnStores.current)
        let key = AppStorageKeys.absPendingPlayedWrites
        AppStorageKeys.set(["abspod:i:sent": true], for: AppStorageKeys.absPendingPlayedWrites)
        let shelf = try await Shelf.start(me: #"{"mediaProgress": []}"#, onWrite: {
            own.defaults.set(["abspod:i:sent": true, "abspod:i:late": true], forKey: key)
        })
        defer { shelf.server.stop() }
        await shelf.provider.flushPendingPlayedWrites()
        #expect(shelf.writes.map(\.path) == ["/api/me/progress/i/sent"])
        #expect(Self.queuedMarks == ["abspod:i:late": true], "the flush wrote back what it read before it waited: \(Self.queuedMarks)")
    }

    @Test("the queued played marks leave with the server")
    @MainActor
    func theQueuedMarksLeaveWithTheServer() async throws {
        AppStorageKeys.set(["abspod:i:e": true], for: AppStorageKeys.absPendingPlayedWrites)
        let shelf = try await Shelf.start(me: nil)
        defer { shelf.server.stop() }
        shelf.provider.forgetServerSets()
        #expect(Self.queuedMarks.isEmpty, "the played marks of the server before go to the next one")
    }

    @Test("the history push sends only over a progress read just before")
    func thePushNeedsAFreshRead() {
        #expect(ForeignServerProgress.mayPush(localTs: 2, serverTs: 1, fresh: true))
        #expect(!ForeignServerProgress.mayPush(localTs: 1, serverTs: 2, fresh: true))
        #expect(!ForeignServerProgress.mayPush(localTs: 2, serverTs: 1, fresh: false),
                "a push over a failed read writes over a newer server stand")
    }

    @Test("the history goes to the server only over a progress read just before, and only where it is newer")
    @MainActor
    func thePushReadsFirst() async throws {
        AppStorageKeys.absPodcastsEnabledValue = true
        func me(_ lastUpdate: Int) -> String {
            #"{"mediaProgress": [{"libraryItemId": "i", "episodeId": "e", "currentTime": 30, "duration": 600, "progress": 0.05, "isFinished": false, "lastUpdate": \#(lastUpdate)}]}"#
        }
        let shelf = try await Shelf.start(me: me(1_000))
        defer { shelf.server.stop() }
        let provider = shelf.provider
        await provider.refresh()
        #expect(provider.shows.map(\.id) == ["abspod:i"], "the precondition: the show was read")
        ListeningStore.store(Shelf.rssId, entry: [120, 2_000], epoch: nil)

        shelf.answer(me: nil)
        await provider.pushLocalHistoryToServer()
        #expect(shelf.writes.isEmpty, "a push over a progress that did not read")

        shelf.answer(me: me(3_000))
        await provider.pushLocalHistoryToServer()
        #expect(shelf.writes.isEmpty, "a push over a newer stand of the server, compared with the one held from before")

        shelf.answer(me: me(1_000))
        await provider.pushLocalHistoryToServer()
        #expect(shelf.writes.map(\.path) == ["/api/me/progress/i/e"])
    }

    @Test("a queued stand holds while the server's stand is not known")
    func aQueuedStandHoldsOverAnUnknownServer() {
        #expect(SyncRules.queuedFate(queuedTime: 100, queuedIsFinished: false, duration: 600,
                                     server: nil, serverKnown: false) == .hold,
                "a stand is sent over a server nobody asked")
        let held = BookProgress(fraction: 0.5, isFinished: false, lastUpdate: 1)
        #expect(SyncRules.queuedFate(queuedTime: 100, queuedIsFinished: false, duration: 600,
                                     server: held, serverKnown: false) == .hold,
                "a stand held from an old listing counts as the server's")
        #expect(SyncRules.queuedFate(queuedTime: 100, queuedIsFinished: false, duration: 600, server: nil) == .send,
                "the precondition: a known server without an entry takes the stand")
    }

    /// A server that answers without the entry and says so, or not.
    @MainActor
    private final class Source: ProgressSyncAPI {
        var known = false
        var written: [String] = []
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws { written.append(itemId) }
        func progressKnown(itemId: String) async -> Bool { known }
    }

    private final class Rows: SyncQueueStorage {
        var held: [String: SyncQueue.PendingUpdate] = [:]
        func load() -> [String: SyncQueue.PendingUpdate] { held }
        func save(_ pending: [String: SyncQueue.PendingUpdate]) { held = pending }
        func awaitPendingWrites() async {}
        let startReadFailed = false
    }

    @Test("the queue holds a stand while its server does not know the title's, and sends it once it does")
    @MainActor
    func theQueueSaysWhetherTheServerIsKnown() async {
        let rows = Rows(), source = Source()
        let queue = SyncQueue(storage: rows, defaults: AppStorageKeys.store)
        await queue.enqueue(itemId: "a", currentTime: 100, duration: 600, isFinished: false)
        await queue.flush { _ in ProgressTarget(key: "source", client: source) }
        #expect(source.written.isEmpty, "the queue sends over a server whose stands it did not read")
        #expect(rows.held["a"] != nil)
        source.known = true
        await queue.flush { _ in ProgressTarget(key: "source", client: source) }
        #expect(source.written == ["a"])
    }

    @Test("a catalog shorter than the server counts does not replace the held one")
    func aShortCatalogDoesNotReplace() {
        #expect(SongCatalogRule.replaces(fetched: 1000, serverCount: 1000))
        #expect(SongCatalogRule.replaces(fetched: 10, serverCount: nil))
        #expect(!SongCatalogRule.replaces(fetched: 400, serverCount: 1000), "a page that broke off short replaced the catalog")
    }

    /// Point 12, the decision on it: the hundredth stands, but not for ever.
    /// A server whose search always gives less than its count kept its old
    /// list for good; after three short whole lists in a row the new one is
    /// taken, and a full list counts again from nothing.
    @Test("three short whole lists in a row replace the held one, a full list counts from nothing")
    func threeShortListsInARowReplace() {
        let short = (fetched: 900, count: 1000)
        let first = SongCatalogRule.afterWhole(fetched: short.fetched, serverCount: short.count, shortBefore: 0)
        #expect(first.replaces == false && first.short == 1, "the first short list: \(first)")
        let second = SongCatalogRule.afterWhole(fetched: short.fetched, serverCount: short.count, shortBefore: 1)
        #expect(second.replaces == false && second.short == 2, "the second short list: \(second)")
        let third = SongCatalogRule.afterWhole(fetched: short.fetched, serverCount: short.count, shortBefore: 2)
        #expect(third.replaces && third.short == 0, "the third short list in a row is not taken: \(third)")
        let full = SongCatalogRule.afterWhole(fetched: 1000, serverCount: 1000, shortBefore: 2)
        #expect(full.replaces && full.short == 0, "a full list does not count from nothing: \(full)")
    }

    private static func songs(_ titles: [String]) -> String {
        #""searchResult3": {"song": ["# + titles.map { "{\"id\": \"\($0)\", \"title\": \"\($0)\"}" }.joined(separator: ", ") + "]}"
    }

    @MainActor
    private static func titles(_ provider: SubsonicProvider) async throws -> [String] {
        try await provider.songPage(offset: 0, size: 50, sort: .nameAZ).items.compactMap { $0.item.media?.metadata?.title }
    }

    @Test("a short song list keeps the held one and is counted across starts, the third in a row is taken")
    @MainActor
    func theCatalogCountsItsShortLists() async throws {
        let stand = try await SubsonicStand.start(["search3": Self.songs(["a", "b", "c", "d"]),
                                                  "getScanStatus": #""scanStatus": {"count": 4, "lastScan": "1"}"#])
        defer { stand.stop() }
        // Each open is the first one after a start: the list and its count
        // come from the device.
        func open() async throws -> [String] {
            let client = try #require(SubsonicClient(serverURL: stand.server.url().absoluteString, username: "hoerer", password: "geheim-42"))
            return try await Self.titles(SubsonicProvider(client: client))
        }
        #expect(try await open() == ["a", "b", "c", "d"])
        stand.answer("search3", Self.songs(["a"]))
        stand.answer("getScanStatus", #""scanStatus": {"count": 3, "lastScan": "2"}"#)
        #expect(try await open() == ["a", "b", "c", "d"], "a list that broke off took the place of the whole")
        #expect(try await open() == ["a", "b", "c", "d"])
        #expect(try await open() == ["a"], "a server that always answers less keeps its old list for good")
        await stand.provider.forgetSongCatalog(at: stand.server.url(), user: "hoerer")
    }

    @Test("a catalog lands only under the server it was fetched for")
    func aCatalogLandsUnderItsServer() {
        #expect(SongCatalogRule.lands(fetchedFor: "a", current: "a"))
        #expect(!SongCatalogRule.lands(fetchedFor: "a", current: "b"), "the old server's catalog landed under the new name")
    }

    @Test("two pages at once load the song list once")
    @MainActor
    func theCatalogAsksItsRules() async throws {
        let stand = try await SubsonicStand.start(["search3": Self.songs(["a"]), "getScanStatus": #""scanStatus": {"count": 1}"#])
        defer { stand.stop() }
        async let first = Self.titles(stand.provider)
        async let second = Self.titles(stand.provider)
        #expect(try await [first, second] == [["a"], ["a"]])
        #expect(stand.asked("search3").count == 1, "two calls fetch the catalog side by side")
        await stand.provider.forgetSongCatalog(at: stand.server.url(), user: "hoerer")
    }

    @Test("a song list that arrives after a change of server does not stand under the next one")
    @MainActor
    func aLateCatalogDoesNotLand() async throws {
        let former = try await SubsonicStand.start()
        let next = try await SubsonicStand.start(["search3": Self.songs(["next"]), "getScanStatus": #""scanStatus": {"count": 1}"#])
        defer { former.stop(); next.stop() }
        let late = Self.songs(["former"])
        former.server.reply { request in
            let inner = SubsonicStand.endpoint(request) == "search3" ? ", " + late : ""
            var answer = LoopbackServer.Answer.json(#"{"subsonic-response": {"status": "ok", "version": "1.16.1"\#(inner)}}"#)
            if !inner.isEmpty { answer.delay = .seconds(1) }
            return .answer(answer)
        }
        let provider = former.provider
        let underWay = Task { try await Self.titles(provider) }
        await eventually("the former server is asked for its songs") { !former.asked("search3").isEmpty }
        AppStorageKeys.subsonicServerURLValue = next.server.url().absoluteString
        AppStorageKeys.subsonicUsernameValue = "hoerer"
        AppStorageKeys.setSubsonicPassword("geheim-42")
        AppStorageKeys.subsonicEnabledValue = true
        provider.reloadConfig()
        #expect(try await Self.titles(provider) == ["next"], "the precondition: the next server answered first")
        #expect(try await underWay.value == ["former"])
        #expect(try await Self.titles(provider) == ["next"], "the former server's songs stand under the next one")
        await provider.forgetSongCatalog(at: former.server.url(), user: "hoerer")
        await provider.forgetSongCatalog(at: next.server.url(), user: "hoerer")
    }

    @Test("the books library is written only for the client that asked")
    @MainActor
    func theBooksLibraryIsTheClientsOwn() async throws {
        func views(_ id: String) -> String { #"{"Items": [{"Id": "\#(id)", "Name": "Books", "CollectionType": "books"}]}"# }
        let former = try await JellyfinStand.start()
        let next = try await JellyfinStand.start(["/Users/u/Views": views("books-next")])
        defer { former.stop(); next.stop() }
        let late = views("books-former")
        former.server.reply { _ in
            var answer = LoopbackServer.Answer.json(late)
            answer.delay = .seconds(1)
            return .answer(answer)
        }
        let provider = former.provider
        let underWay = Task { await provider.refreshKnownLibraries() }
        await eventually("the former server is asked for its libraries") { !former.server.requests.isEmpty }
        ProviderShowTests.signIn(to: next)
        provider.reloadConfig()
        await underWay.value
        #expect(AppStorageKeys.jellyfinBooksViewIdValue != "books-former", "the former client's answer is written for the next server")
        await eventually("the next server's books library") { AppStorageKeys.jellyfinBooksViewIdValue == "books-next" }
    }

    @Test("two free episodes with one enclosure match no premium episode")
    func aDoubleFreeEnclosureMatchesNothing() {
        func episode(_ guid: String, _ audio: String, _ title: String) -> PodcastEpisode {
            PodcastEpisode(guid: guid, title: title, audioURL: audio, pubDate: 1000, duration: 600)
        }
        let free = [episode("free-1", "https://media.example/same.mp3", "One"),
                    episode("free-2", "https://media.example/same.mp3", "Two")]
        let premium = [episode("premium-1", "https://media.example/same.mp3", "One")]
        let matches = PodcastPremiumMatch.episodeMatches(free: free, premium: premium)
        #expect(matches["free-1"] == nil && matches["free-2"] == nil,
                "two free episodes point to one premium episode: \(matches)")
    }

    @Test("the end of a cancelled import leaves the next one its handle: it can still be cancelled")
    @MainActor
    func anImportClearsOnlyItsOwnHandle() async throws {
        final class Library {
            var open: CheckedContinuation<Void, Never>?
            var secondAsked = false
            var secondCancelled = false
        }
        let library = Library()
        let importer = LibriVoxImporter(listing: { id in
            if id == "first" {
                await withCheckedContinuation { library.open = $0 }
            } else {
                library.secondAsked = true
                do { try await Task.sleep(for: .seconds(60)) } catch { library.secondCancelled = true }
            }
            return []
        })
        importer.start(book: Self.book(["https://archive.example/1.mp3"]), itemId: "lv:1", libraryId: "first", folderId: "f")
        await eventually("the first import asks its library") { library.open != nil }
        importer.cancel()
        importer.start(book: Self.book(["https://archive.example/1.mp3"]), itemId: "lv:2", libraryId: "second", folderId: "f")
        await eventually("the second import asks its library") { library.secondAsked }
        library.open?.resume()
        // The end of the first runs on this actor without a wait of its own.
        for _ in 0..<50 { await Task.yield() }
        importer.cancel()
        await eventually("the second import is cancelled", within: .seconds(5)) { library.secondCancelled }
        #expect(importer.phase == .idle)
    }

    private static func book(_ addresses: [String?], id: String = "witness-\(UUID().uuidString)") -> LibriVoxBook {
        LibriVoxBook(id: id, title: "Witness", language: nil, totaltimesecs: nil, url_iarchive: nil, url_librivox: nil,
                     url_rss: nil, authors: nil,
                     sections: addresses.map { LibriVoxBook.Section(title: nil, listen_url: $0, playtime: nil) }, genres: nil)
    }

    @Test("the import folder stays below its place, whatever the book's id")
    func theImportFolderStaysBelow() {
        let base = URL(fileURLWithPath: "/tmp/imports", isDirectory: true)
        for id in ["../../etc", "../../../etc", "a/b"] {
            let folder = LibriVoxImporter.importFolder(bookId: id, in: base)
            #expect(folder.standardized.deletingLastPathComponent().path == base.standardized.path,
                    "the folder of \(id.debugDescription) is not one name in its place: \(folder.standardized.path)")
        }
        #expect(LibriVoxImporter.importFolder(bookId: "12345", in: base).lastPathComponent == "librivox-import-12345")
    }

    /// The last component of an address decodes `%2F` into a separator, and
    /// the import removes a file of the name before it moves the download.
    @Test("a section's file name stays one name in the import folder, whatever its address")
    func theSectionFileStaysInTheFolder() throws {
        let hostile = try #require(URL(string: "https://archive.example/a%2F..%2F..%2Fevil.mp3"))
        let name = LibriVoxImporter.sectionFileName(index: 0, remote: hostile)
        #expect(!name.contains("/") && name != "." && name != ".." && !name.isEmpty,
                "a section's file name leaves the import folder: \(name)")
        let plain = try #require(URL(string: "https://archive.example/files/chapter_01.mp3"))
        #expect(LibriVoxImporter.sectionFileName(index: 0, remote: plain) == "001-chapter_01.mp3")
    }

    @Test("the one rule of a path component: one name, never a separator, a dot name, nothing or a control character")
    func aPathComponentIsOneName() {
        #expect(PathComponent.safe("chapter_01.mp3") == "chapter_01.mp3")
        #expect(PathComponent.safe("librivox-import-12345") == "librivox-import-12345")
        for bad in ["", ".", "..", "a/b", "../x", "a\u{0}b", "a\nb", "a\u{7F}b", "/"] {
            #expect(PathComponent.safe(bad) == nil, "\(bad.debugDescription) passes as one name")
        }
        let base = URL(fileURLWithPath: "/tmp/imports", isDirectory: true)
        #expect(PathComponent.isInside(base.appendingPathComponent("a", isDirectory: true), base))
        #expect(!PathComponent.isInside(base.appendingPathComponent("../b", isDirectory: true), base))
        #expect(!PathComponent.isInside(base, base), "the folder itself is not below itself")
    }

    /// The audio host breaks off, so nothing is uploaded; while it is asked,
    /// the import's folder stands.
    @Test("an import loads into the one folder of the rule, whatever the book's id, and loads nothing for a book with an address that does not read")
    @MainActor
    func theImportLoadsIntoTheOneFolder() async throws {
        let id = "../../witness-\(UUID().uuidString)"
        let folder = LibriVoxImporter.importFolder(bookId: id, in: FileManager.default.temporaryDirectory)
        let stood = OSAllocatedUnfairLock(initialState: false)
        let audio = try await LoopbackServer.start { _ in
            stood.withLock { $0 = FileManager.default.fileExists(atPath: folder.path) }
            return .hangUp
        }
        defer { audio.stop() }
        let importer = LibriVoxImporter(listing: { _ in [] })
        importer.start(book: Self.book([audio.url("/1.mp3").absoluteString, audio.url("/2.mp3").absoluteString], id: id), itemId: "lv:1", libraryId: "l", folderId: "f")
        await eventually("the import ends") { !importer.busy }
        #expect(importer.phase == .failed(String(localized: "Download failed. Check your connection and try again.")))
        #expect(audio.requests.first?.path == "/1.mp3", "the import does not ask for the first section")
        #expect(stood.withLock { $0 }, "the import builds its folder from the id as it is")
        #expect(!FileManager.default.fileExists(atPath: folder.path), "the folder stays behind")

        let asked = audio.requests.count
        let second = LibriVoxImporter(listing: { _ in [] })
        second.start(book: Self.book(["http://[", audio.url("/2.mp3").absoluteString], id: id), itemId: "lv:1", libraryId: "l", folderId: "f")
        await eventually("the import of a book with a hole ends") { !second.busy }
        #expect(second.phase == .failed(String(localized: "Not every chapter of this book could be downloaded. Nothing was imported.")))
        #expect(audio.requests.count == asked, "a section of a book with a hole was loaded")
        #expect(!FileManager.default.fileExists(atPath: folder.path), "the folder of a book with a hole stays behind")
    }

    @Test("a show is not created in the library of another account that signed in while its feed was read", .timeLimit(.minutes(1)))
    @MainActor
    func noShowForTheNextAccount() async throws {
        let server = try await LoopbackServer.start { request in
            switch request.path {
            case "/api/libraries":
                return .answer(.json(#"{"libraries": [{"id": "l", "name": "L", "mediaType": "podcast", "folders": [{"id": "f", "fullPath": "/podcasts"}]}]}"#))
            case "/api/podcasts/feed":
                var feed = LoopbackServer.Answer.json(#"{"podcast": {"metadata": {"title": "New Show"}, "episodes": []}}"#)
                feed.delay = .seconds(1)
                return .answer(feed)
            default: return .answer(.json("{}"))
            }
        }
        defer { server.stop() }
        AbsSignIn.hold()
        let provider = ABSPodcastProvider.witness(client: APIClient(baseURL: server.url(), token: "token-1"))
        let running = Task { await provider.subscribeOnServer(feedURL: "https://feeds.example/new.xml") }
        await eventually("the feed is asked") { server.requests.contains { $0.path == "/api/podcasts/feed" } }
        AbsSignIn.replace()
        #expect(await running.value != nil, "the person is told that the show was added")
        #expect(!server.requests.contains { $0.method == "POST" && $0.path == "/api/podcasts" }, "the show was created for the next account")
    }
}
#endif
