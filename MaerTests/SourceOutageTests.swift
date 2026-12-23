// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
import Foundation
import Testing
@testable import Maer

/// A source that stops answering: Gutenberg's main server answers 5xx and
/// its mirror pglaf has the same files (the record and covers at the same
/// path, the sound files under the number's digits); Radio Browser is one
/// machine, and its failure is said as the source's, not as the network's.
@MainActor
struct SourceOutageTests {
    static let www = "https://www.gutenberg.org"
    static let pglaf = "https://gutenberg.pglaf.org"

    static func answer(_ url: URL, _ status: Int) -> (Data, HTTPURLResponse?) {
        (Data("x".utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
    }

    /// The ask of a witness: answers by host, records every request.
    /// Unchecked because one test owns it and asks it in sequence.
    final class Asked: @unchecked Sendable {
        var urls: [URL] = []
        var headers: [[String: String]] = []
        var timeouts: [TimeInterval] = []
        var byHost: [String: Int] = [:]
        func ask(_ request: URLRequest) async throws -> (Data, HTTPURLResponse?) {
            let url = try #require(request.url)
            urls.append(url)
            headers.append(request.allHTTPHeaderFields ?? [:])
            timeouts.append(request.timeoutInterval)
            return SourceOutageTests.answer(url, byHost[url.host() ?? ""] ?? 200)
        }
    }

    // MARK: Gutenberg, the address on pglaf

    @Test("pglaf: the record, the covers and the dump at the same path, a sound file under every digit but the last, a single digit under 0")
    func mirrorTable() {
        func mirror(_ path: String) -> String? { GutenbergRoute.mirror(of: URL(string: Self.www + path)!)?.absoluteString }
        #expect(mirror("/cache/epub/9272/pg9272.rdf") == Self.pglaf + "/cache/epub/9272/pg9272.rdf")
        #expect(mirror("/cache/epub/1342/pg1342.cover.medium.jpg") == Self.pglaf + "/cache/epub/1342/pg1342.cover.medium.jpg")
        #expect(mirror("/cache/epub/feeds/pg_catalog.csv") == Self.pglaf + "/cache/epub/feeds/pg_catalog.csv")
        #expect(mirror("/files/9272/mp3/9272-000.mp3") == Self.pglaf + "/9/2/7/9272/mp3/9272-000.mp3")
        #expect(mirror("/files/1/mp3/1-01.mp3") == Self.pglaf + "/0/1/mp3/1-01.mp3")
        #expect(mirror("/files/9/a.mp3") == Self.pglaf + "/0/9/a.mp3")
        #expect(mirror("/files/10/a.mp3") == Self.pglaf + "/1/10/a.mp3")
        #expect(mirror("/files/12/a.mp3") == Self.pglaf + "/1/12/a.mp3")
        #expect(mirror("/files/123/a.mp3") == Self.pglaf + "/1/2/123/a.mp3")
        #expect(mirror("/files/10001/a.mp3") == Self.pglaf + "/1/0/0/0/10001/a.mp3")
        #expect(mirror("/ebooks/9272") == nil, "a page is no file")
        #expect(mirror("/files/abc/a.mp3") == nil)
        #expect(GutenbergRoute.mirror(of: URL(string: "http://www.gutenberg.org/cache/epub/1/pg1.rdf")!) == nil, "only https")
        #expect(GutenbergRoute.mirror(of: URL(string: "https://gutendex.com/books/")!) == nil)
    }

    @Test("pglaf is asked after a 5xx or while www rests, never after a 404 or a 429")
    func whenTheMirror() {
        #expect(GutenbergRoute.asksMirror(status: 503, resting: false))
        #expect(GutenbergRoute.asksMirror(status: 500, resting: false))
        #expect(GutenbergRoute.asksMirror(status: nil, resting: true))
        #expect(!GutenbergRoute.asksMirror(status: 404, resting: false), "an absence is a finding")
        #expect(!GutenbergRoute.asksMirror(status: 200, resting: false))
        #expect(!GutenbergRoute.asksMirror(status: nil, resting: false))
    }

    // MARK: Gutenberg, the ways through the door

    @Test("www answers 503: one request to pglaf, with the same headers, and its answer stands")
    func fetchFallsBack() async throws {
        let asked = Asked()
        asked.byHost = ["www.gutenberg.org": 503]
        var request = URLRequest(url: URL(string: Self.www + "/cache/epub/feeds/pg_catalog.csv")!)
        request.setValue("bytes=0-99", forHTTPHeaderField: "Range")
        let (_, response) = try await GutenbergMirror.fetch(request, rests: { _ in false }, ask: asked.ask)
        #expect(asked.urls.map { $0.host() ?? "" } == ["www.gutenberg.org", "gutenberg.pglaf.org"])
        #expect(asked.headers.last?["Range"] == "bytes=0-99")
        #expect(response?.statusCode == 200)
    }

    @Test("pglaf answers large records slowly: its request waits at least a minute, a longer wait of the caller stays")
    func mirrorWaitsLonger() async throws {
        let asked = Asked()
        asked.byHost = ["www.gutenberg.org": 503]
        var request = URLRequest(url: URL(string: Self.www + "/cache/epub/26471/pg26471.rdf")!)
        request.timeoutInterval = 20
        _ = try await GutenbergMirror.fetch(request, rests: { _ in false }, ask: asked.ask)
        #expect(asked.timeouts == [20, 60])
        request.timeoutInterval = 120
        let again = Asked()
        _ = try await GutenbergMirror.fetch(request, rests: { _ in true }, ask: again.ask)
        #expect(again.timeouts == [120])
    }

    @Test("www rests: pglaf at once, www is not asked")
    func restingGoesStraight() async throws {
        let asked = Asked()
        _ = try await GutenbergMirror.fetch(URLRequest(url: URL(string: Self.www + "/cache/epub/1/pg1.rdf")!),
                                            rests: { $0.host() == "www.gutenberg.org" }, ask: asked.ask)
        #expect(asked.urls.map { $0.host() ?? "" } == ["gutenberg.pglaf.org"])
    }

    @Test("both answer 503: one request each, no second round, the answer of www stands")
    func bothFail() async throws {
        let asked = Asked()
        asked.byHost = ["www.gutenberg.org": 503, "gutenberg.pglaf.org": 503]
        let (_, response) = try await GutenbergMirror.fetch(URLRequest(url: URL(string: Self.www + "/cache/epub/1/pg1.rdf")!),
                                                            rests: { _ in false }, ask: asked.ask)
        #expect(asked.urls.count == 2)
        #expect(response?.statusCode == 503)
    }

    @Test("a 404 of www does not go to pglaf; another host never does")
    func noMirrorForAbsence() async throws {
        let asked = Asked()
        asked.byHost = ["www.gutenberg.org": 404, "gutendex.com": 503]
        _ = try await GutenbergMirror.fetch(URLRequest(url: URL(string: Self.www + "/cache/epub/1/pg1.rdf")!),
                                            rests: { _ in false }, ask: asked.ask)
        _ = try await GutenbergMirror.fetch(URLRequest(url: URL(string: "https://gutendex.com/books/")!),
                                            rests: { _ in true }, ask: asked.ask)
        #expect(asked.urls.map { $0.host() ?? "" } == ["www.gutenberg.org", "gutendex.com"])
    }

    @Test("the record: a server error keeps nothing and is the case of its own, said with the sentence of Gutenberg")
    func recordUnavailable() async throws {
        let works = GutenbergWorks(wire: GutenbergWorks.Wire(record: { _ in (Data(), 503) }, duration: { _ in .unreadable }),
                                   suiteName: "outage-\(UUID().uuidString)")
        await #expect(throws: GutenbergUnavailable.self) { _ = try await works.work(number: 9272) }
        #expect(ErrorSentence.of(GutenbergUnavailable()) == String(localized: "Gutenberg is not answering right now."))
    }

    // MARK: Gutenberg, the ways past the door

    @Test("a stream, a download and a duration read: pglaf while www rests, www otherwise; the next track asks pglaf too")
    func addressPastTheDoor() {
        let first = URL(string: Self.www + "/files/9272/mp3/9272-000.mp3")!
        let second = URL(string: Self.www + "/files/9272/mp3/9272-001.mp3")!
        let resting: (URL) -> Bool = { $0.host() == "www.gutenberg.org" }
        #expect(GutenbergMirror.address(for: first, rests: resting).host() == "gutenberg.pglaf.org")
        #expect(GutenbergMirror.address(for: second, rests: resting).host() == "gutenberg.pglaf.org", "the next track asks www again")
        #expect(GutenbergMirror.address(for: first, rests: { _ in false }) == first)
        let other = URL(string: "https://ia800.us.archive.org/1/a.mp3")!
        #expect(GutenbergMirror.address(for: other, rests: { _ in true }) == other)
    }

    @Test("Fence: every way to Gutenberg passes the mirror rule; pglaf is named only by the rule; what is kept carries www", .needsTheSources)
    func everyWay() throws {
        func code(_ path: String) throws -> String {
            SyncContractFenceTests.stripped(try String(contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8))
        }
        // The door: covers (`Artwork`), the dump (`CatalogStockFetch`) and
        // every other data request pass `HTTP.data`.
        #expect(try code("Sources/Networking/HTTP.swift").contains("GutenbergMirror.fetch("))
        let works = try code("Sources/Networking/GutenbergWorks.swift")
        #expect(works.contains("GutenbergMirror.fetch("), "the record")
        #expect(works.contains("GutenbergMirror.address(for: url)"), "the duration read")
        #expect(try code("Sources/ViewModels/PlayerViewModel.swift").contains("AVURLAsset(url: target.viaGutenbergMirror"), "the stream")
        #expect(try code("Sources/Networking/FileDownloader.swift").contains("GutenbergMirror."), "the download")
        for file in ProjectFileIntegrityTests.sourceFiles() where !file.path.hasSuffix("GutenbergRoute.swift") {
            #expect(!SyncContractFenceTests.stripped(try SourceTree.text(file)).contains("pglaf"), "\(file.lastPathComponent) names pglaf")
        }
        #expect(!works.contains("GutenbergRoute.mirror("), "a kept part carries the address of www")
    }

    /// A player whose one track names www, over a source whose address of the
    /// track the case can change: the queue that is built again then holds a
    /// file, and no case asks a host.
    @MainActor
    final class Failing {
        final class Source: AudioProvider {
            static let www = URL(string: "https://www.gutenberg.org/files/9272/mp3/9272-000.mp3")!
            var address: URL
            init(_ address: URL) { self.address = address }
            var providerId: String { "failing-track" }
            var keepsMarksOnDevice: Bool { true }
            var capabilities: ProviderCapabilities { [] }
            var streamAuthHeaders: [String: String] { [:] }
            var isAvailable: Bool { true }
            var accessUnknown: Bool { false }
            func fetchLibraries() async throws -> [ABSLibrary] { [] }
            func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
            func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail { Failing.title(itemId) }
            func coverURL(forItemId itemId: String) -> URL? { nil }
            func streamURL(forContentPath contentPath: String) -> URL? { address }
            func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
            func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
            func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
            func createBookmark(itemId: String, time: Double, title: String) async throws {}
            func deleteBookmark(itemId: String, time: Double) async throws {}
        }

        static func title(_ id: String) -> LibraryItemDetail {
            let track = ABSAudioTrack(index: 0, startOffset: 0, duration: 60, contentUrl: "one.mp3", metadata: nil)
            let words = LibraryItemMetadata(title: "One", authorName: nil, narratorName: nil, seriesName: nil, genres: nil,
                                            publishedYear: nil, description: nil)
            return LibraryItemDetail(id: id, media: LibraryItemMedia(metadata: words, duration: 60, chapters: nil, tracks: [track]),
                                     userMediaProgress: nil)
        }

        let own: OwnFolder
        let source: Source
        let model: PlayerViewModel
        let first: AVQueuePlayer
        /// Where the track lies once www was found down.
        let mirrored: URL
        var probes: [URL] = []
        var wentUsual = 0

        init(down: Bool, inTheWindow: @escaping @MainActor (PlayerViewModel) async -> Void = { _ in }) async throws {
            own = try OwnFolder()
            let file = own.url.appendingPathComponent("first.wav")
            mirrored = own.url.appendingPathComponent("mirrored.wav")
            for url in [file, mirrored] { try SilentAudio.wav(seconds: 60).write(to: url) }
            source = Source(file)
            model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
            await model.load(item: Self.title("failing-\(UUID().uuidString)"))
            first = try #require(model.player, "the precondition: the title loaded")
            source.address = Source.www
            model.asksGutenberg = { [unowned self] url in
                probes.append(url)
                source.address = mirrored
                await inTheWindow(model)
                return down
            }
        }

        /// The track fails for the server; returns whether the step took it.
        func fails(_ cause: NoticeCause = .server) async -> Bool {
            let taken = model.gutenbergMirrorStep(index: 0, cause: cause, then: { [weak self] in self?.wentUsual += 1 })
            // may be nil: a step that was not taken starts no round, and the answer says so
            await model.mirrorRound?.value
            return taken
        }

        var playedFile: URL? { (model.player?.currentItem?.asset as? AVURLAsset)?.url }

        func end() { model.stop(); own.remove() }
    }

    @Test("a Gutenberg track that failed for the server asks www once; www down builds the queue again at the held place, www up goes the usual way", .ownStores, arguments: [true, false])
    func trackFailure(down: Bool) async throws {
        let rig = try await Failing(down: down)
        defer { rig.end() }
        rig.model.currentTime = 20
        #expect(await !rig.fails(.network), "a lost connection is not a fault of www")
        #expect(rig.probes.isEmpty)

        #expect(await rig.fails(), "the failure of the server went past the step")
        #expect(rig.probes == [Failing.Source.www])
        #expect(rig.wentUsual == (down ? 0 : 1))
        if down {
            #expect(rig.model.player !== rig.first, "the queue that failed still stands")
            #expect(rig.playedFile == rig.mirrored)
            #expect(rig.model.currentTime == 20)
            await eventually("the new queue stands at the held place") {
                abs((rig.model.player?.currentTime().seconds ?? 0) - 20) < 0.5
            }
        } else {
            #expect(rig.model.player === rig.first)
        }

        rig.source.address = Failing.Source.www
        #expect(await !rig.fails(), "the same track asks www a second time")
        #expect(rig.probes.count == 1)
    }

    @Test("after the wait for www: the same title and queue rebuild through pglaf or go the usual way; another title, a stop or a new queue do nothing")
    func afterTheWait() {
        let asked = GutenbergMirrorStep.Moment(itemId: "gut:9272", queueBuild: 3, stopped: false)
        #expect(GutenbergMirrorStep.next(asked: asked, now: asked, down: true) == .rebuild)
        #expect(GutenbergMirrorStep.next(asked: asked, now: asked, down: false) == .usual)
        var other = asked; other.itemId = "gut:1342"
        #expect(GutenbergMirrorStep.next(asked: asked, now: other, down: true) == .nothing, "another title in the window")
        var stopped = asked; stopped.stopped = true
        #expect(GutenbergMirrorStep.next(asked: asked, now: stopped, down: true) == .nothing, "a stop or a sign out in the window")
        #expect(GutenbergMirrorStep.next(asked: asked, now: stopped, down: false) == .nothing)
        var rebuilt = asked; rebuilt.queueBuild = 4
        #expect(GutenbergMirrorStep.next(asked: asked, now: rebuilt, down: true) == .nothing, "the queue that failed is gone")
    }

    enum Window: CaseIterable, CustomTestStringConvertible {
        case stopped, anotherTitle, anotherQueue
        var testDescription: String { "\(self)" }
    }

    @Test("a stop, another title or a new queue while www is asked: the answer does nothing, whatever it is", .ownStores,
          arguments: Window.allCases, [true, false])
    func stepAsksAfterTheWait(_ window: Window, down: Bool) async throws {
        final class After { var player: AVQueuePlayer? }
        let after = After()
        let rig = try await Failing(down: down) { model in
            switch window {
            case .stopped: model.stop()
            case .anotherTitle: await model.load(item: Failing.title("other-\(UUID().uuidString)"))
            case .anotherQueue:
                if let item = model.item { await model.load(item: item) }
            }
            after.player = model.player
        }
        defer { rig.end() }
        #expect(await rig.fails())
        #expect(rig.probes.count == 1, "the precondition: www was asked")
        #expect(rig.model.player === after.player, "the answer built a queue for a title that is gone")
        #expect(rig.wentUsual == 0, "the answer stopped a title that did not fail")
    }

    @Test("a pause while www is asked holds: the new queue stands still; a playing title plays on", .ownStores, arguments: [true, false])
    func pauseInTheWindow(pauses: Bool) async throws {
        let rig = try await Failing(down: true) { model in if pauses { model.pause() } }
        defer { rig.end() }
        rig.model.isPlaying = true
        #expect(await rig.fails())
        #expect(rig.model.player !== rig.first, "the precondition: the queue was built again")
        #expect(rig.model.isPlaying == !pauses)
        #expect(rig.model.player?.rate == (pauses ? 0 : rig.model.playbackRate), "a paused title plays by itself, or a playing one fell silent")
    }

    // MARK: Radio Browser

    @Test("the list is de1, then all; the source's hosts are the same")
    func radioList() {
        #expect(RadioBrowserClient.mirrors == ["https://de1.api.radio-browser.info", "https://all.api.radio-browser.info"])
        #expect(ExternalSources.radioBrowser.hosts == ["de1.api.radio-browser.info", "all.api.radio-browser.info"])
    }

    @Test("the error that counts: an answer over a timeout over a host not found; on a tie the first of the list")
    func weightiest() {
        let answer = URLError(.badServerResponse)
        let timeout = URLError(.timedOut)
        let notFound = URLError(.cannotFindHost)
        #expect((RadioBrowserClient.weightiest([answer, notFound]) as? URLError)?.code == .badServerResponse)
        #expect((RadioBrowserClient.weightiest([notFound, timeout]) as? URLError)?.code == .timedOut)
        #expect((RadioBrowserClient.weightiest([timeout, answer]) as? URLError)?.code == .badServerResponse)
        let firstNotFound = URLError(.cannotFindHost, userInfo: ["n": 1])
        #expect((RadioBrowserClient.weightiest([firstNotFound, notFound]) as? URLError)?.userInfo["n"] as? Int == 1)
    }

    @Test("every server failed: online the source's sentence, offline the network's")
    func radioSentence() {
        #expect(RadioFailureLine.sentence(online: true, code: nil) == String(localized: "The source did not answer."))
        #expect(RadioFailureLine.sentence(online: false, code: nil) == nil, "offline the failed view keeps its own sentence")
    }

    @Test("rows that stand after a failed run get a line; it goes when a run answers; an answered run never shows it")
    func staleLine() {
        #expect(RadioStore.showsStaleLine(after: .keep))
        #expect(!RadioStore.showsStaleLine(after: .replace), "an answer takes the line away, also when only a fallback server failed")
        #expect(!RadioStore.showsStaleLine(after: .failed), "nothing stands: the page says it")
    }

    // MARK: Removals of a stand

    @Test("Fence: a removal is queued only by the cleanup of a carrier with a room limit, and no Mär Sync carrier has one; otherwise the removal needs its moment", .needsTheSources)
    func removalsOnlyFromTheCleanup() throws {
        var nonEmpty: [String] = []
        for file in ProjectFileIntegrityTests.sourceFiles() {
            let text = SyncContractFenceTests.stripped(try SourceTree.text(file))
            for line in text.components(separatedBy: "\n") where line.contains(".write(upserts:") && !line.contains("removing: [],") {
                nonEmpty.append("\(file.lastPathComponent): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
        #expect(nonEmpty.count == 2 && nonEmpty.allSatisfy { $0.hasPrefix("PodcastCloudSync.swift") || $0.hasPrefix("CloudKitStandCarrier.swift") },
                "a second way queues removals; then a removal must carry the moment it saw: \(nonEmpty)")
        let carriers = SyncContractFenceTests.stripped(try String(contentsOf: SourceTree.root
            .appendingPathComponent("Sources/Networking/MaerSyncCarriers.swift"), encoding: .utf8))
        #expect(carriers.components(separatedBy: "var hasRoomLimit: Bool { false }").count - 1 == 2,
                "a Mär Sync carrier with a room limit queues removals without a moment")
    }
}
#endif
