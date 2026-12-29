// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// While the durations of a Gutenberg work are estimated, the player keeps
/// the part and the place in it on this device, never as a stand that
/// travels; it reads the real durations again at the next occasion; and a
/// download keeps only real durations. Every case has a source, settings and
/// stands of its own.
@Suite(.ownStores)
@MainActor
struct GutenbergPlaceTests {
    /// Part one and three seconds, eleven parts of 500 seconds at 32 kbit/s:
    /// part five starts at 2060.44 s.
    static let sizes = [967_056] + Array(repeating: 2_000_000, count: 11)

    /// The read the works start behind the first three parts reads parts
    /// three to eleven; held, it ends only when the witness opens it.
    static let behindFrom = 3

    /// The numbers handed out so far. The word that the durations came
    /// reaches every player of the process by its id, so no two cases share one.
    private static var lastNumber = 950_000

    /// One work with estimated durations, its source and the player that loaded it.
    @MainActor
    struct Playing {
        let own: OwnFolder
        let settings: OwnDefaults
        let provider: FreeCatalogProvider
        let id: String
        let reads: GutenbergFirstSoundTests.Reads
        let places: EstimatedPlace
        let player: PlayerViewModel

        /// The gate opened, the player stopped, the files gone.
        func end() {
            reads.open()
            player.stop()
            settings.remove()
            own.remove()
        }

        /// The durations count as real.
        var isReal: Bool { StandWrite.allowed(itemId: id, provider: provider) }

        /// The next start: another player over the same places. `read`: the
        /// title as it was answered before; without it the source is asked,
        /// and with a stand it waits for every duration.
        func again(over read: LibraryItemDetail? = nil) async throws -> PlayerViewModel {
            let next = GutenbergPlaceTests.player(provider, places)
            let detail = if let read { read } else { try await provider.fetchItemDetail(itemId: id) }
            await next.load(item: detail)
            OnThisMachine.holds(next)
            return next
        }
    }

    private static func player(_ provider: FreeCatalogProvider, _ places: EstimatedPlace) -> PlayerViewModel {
        PlayerViewModel(provider: provider, localTracks: { _ in [:] }, isOnline: { true }, estimatedPlaces: places, stats: OwnStats.make())
    }

    /// Its parts lie at the held host, its cover nowhere: the case carries `.heldTrack`.
    /// `places` in memory unless the case hands in its own.
    static func playing(failFrom: Int? = nil, kbps: [Int: Double] = [:], holdBehind: Bool = false,
                        places: EstimatedPlace = EstimatedPlace(database: nil)) async throws -> Playing {
        lastNumber += 1
        let id = FreeCatalog.gutenbergPrefix + String(lastNumber)
        let (works, reads, settings) = Self.parts(lastNumber, kbps: kbps, failFrom: failFrom, holdFrom: holdBehind ? behindFrom : nil,
                                                     at: try HeldTrack.folder())
        let own = try OwnFolder()
        let provider = FreeCatalogProvider(ablage: Ablage(directory: own.url))
        GutenbergFirstSoundTests.giveNoCover(lastNumber, in: provider)
        let detail = try await provider.gutenbergDetail(itemId: id, works: works)
        let player = Self.player(provider, places)
        await player.load(item: detail)
        OnThisMachine.holds(player)
        return Playing(own: own, settings: settings, provider: provider, id: id, reads: reads, places: places, player: player)
    }

    /// The works of one number whose durations come from their sizes.
    private static func parts(_ number: Int, kbps: [Int: Double], failFrom: Int?, holdFrom: Int?, at: String)
        -> (GutenbergWorks, GutenbergFirstSoundTests.Reads, OwnDefaults) {
        let reads = GutenbergFirstSoundTests.Reads()
        reads.kbps = kbps
        reads.failFrom = failFrom
        reads.holdFrom = holdFrom
        for (index, size) in sizes.enumerated() { reads.sizes[String(format: "\(number)-%03d.mp3", index)] = size }
        let data = GutenbergFirstSoundTests.record(number, sizes: sizes, at: at)
        let settings = OwnDefaults()
        let works = GutenbergWorks(wire: GutenbergWorks.Wire(record: { _ in (data, 200) }, duration: { await reads.read($0) }),
                                   suiteName: settings.suite)
        return (works, reads, settings)
    }

    @Test("the gate of these cases: while it is closed the read behind does not end and the durations stay estimated; opened, they become real",
          .heldTrack, .timeLimit(.minutes(1)))
    func theHeldReadBehindKeepsTheEstimates() async throws {
        let work = try await Self.playing(holdBehind: true)
        defer { work.end() }
        // A read behind stands at the closed gate and cannot end; only then
        // is the gate of the stands read.
        for await _ in work.reads.atTheGate.stream { break }
        #expect(!work.isReal, "the read behind ended while its gate was closed")
        work.reads.open()
        await eventually("the opened gate gives real durations") { work.isReal }
    }

    @Test("with the real durations read before the halt, the halt writes a stand and keeps no place", .heldTrack)
    func realDurationsBeforeTheHaltWriteAStand() async throws {
        let work = try await Self.playing()
        defer { work.end() }
        try #require(await eventually("the read behind ends") { work.isReal })
        await work.player.seek(to: 2_090.44)
        work.player.recordHaltStand()
        #expect(ListeningStore.position(work.id) != nil, "real durations and no stand")
        #expect(work.places.place(work.id) == nil, "a place kept beside real durations")
    }

    @Test("the rule: the place in a part is the start of the part plus the time in it")
    func rule() {
        let tracks = [ABSAudioTrack(index: 0, startOffset: 0, duration: 60, contentUrl: "a", metadata: nil),
                      ABSAudioTrack(index: 1, startOffset: 60, duration: 500, contentUrl: "b", metadata: nil),
                      ABSAudioTrack(index: 2, startOffset: 560, duration: 500, contentUrl: "c", metadata: nil)]
        #expect(EstimatedPlace.position(of: .init(track: 2, offset: 30), tracks: tracks) == 590)
        #expect(EstimatedPlace.position(of: .init(track: 9, offset: 30), tracks: tracks) == 0, "a part that is not there starts the book")
    }

    @Test("estimated durations: the halt writes no stand, but keeps the part and the place in it on this device", .heldTrack)
    func halt() async throws {
        let work = try await Self.playing(holdBehind: true)
        defer { work.end() }
        #expect(work.player.durationsEstimated, "the precondition: estimated")
        await work.player.seek(to: 2_090.44)
        work.player.recordHaltStand()
        #expect(ListeningStore.position(work.id) == nil, "a stand from estimated durations")
        let place = try #require(work.places.place(work.id), "the place was not kept")
        #expect(place.track == 5)
        #expect(abs(place.offset - 30) < 1)
    }

    @Test("the write of the clock follows the same rule: the place while the durations are estimated, a stand once they are real", .heldTrack)
    func theClocksWrite() async throws {
        let work = try await Self.playing(holdBehind: true)
        defer { work.end() }
        await work.player.seek(to: 2_090.44)
        work.player.saveLocalStand(work.id)
        #expect(ListeningStore.position(work.id) == nil, "the clock wrote a stand from estimated durations")
        #expect(work.places.place(work.id)?.track == 5, "the clock kept no place")
        work.reads.open()
        #expect(await work.player.realDurationsForAMark(work.id))
        // Without its engine: a jump inside the part would wait for the held item.
        work.player.player = nil
        await work.player.seek(to: 2_100.44)
        work.player.saveLocalStand(work.id)
        let stand = try #require(ListeningStore.position(work.id), "the clock wrote no stand from real durations")
        #expect(abs(stand - 2_100.44) < 1, "\(stand)")
    }

    @Test("a new start with durations still estimated and no stand begins at the kept place", .heldTrack)
    func startFromThePlace() async throws {
        let work = try await Self.playing(holdBehind: true)
        defer { work.end() }
        work.player.stop()
        work.places.note(work.id, track: 5, offset: 30, atMs: 1)
        let again = try await work.again()
        defer { again.stop() }
        #expect(again.durationsEstimated)
        #expect(abs(again.currentTime - 2_090.44) < 1, "the start began at \(again.currentTime)")
    }

    @Test("taking the real durations turns the place into a stand that travels, and the place goes", .heldTrack)
    func adoption() async throws {
        let work = try await Self.playing(holdBehind: true)
        defer { work.end() }
        await work.player.seek(to: 2_090.44)
        work.player.recordHaltStand()
        #expect(work.places.place(work.id) != nil)
        // The halt on estimated durations is over: now the real ones may come.
        work.reads.open()
        #expect(await work.player.realDurationsForAMark(work.id))
        #expect(!work.player.durationsEstimated)
        let stand = try #require(ListeningStore.position(work.id), "no stand after the real durations")
        #expect(abs(stand - 2_090.44) < 1)
        #expect(work.places.place(work.id) == nil, "the place stayed")
    }

    @Test("the person jumps in a title that stands still while its durations are estimated: the place is kept at once, and once they are real it is one stand of that moment, which no tick renews",
          .heldTrack)
    func aJumpWithoutSoundIsKept() async throws {
        let work = try await Self.playing(holdBehind: true)
        defer { work.end() }
        try #require(work.player.durationsEstimated && !work.player.isPlaying, "the precondition: estimated, and still")
        let before = Date().timeIntervalSince1970 * 1000
        await work.player.seek(to: 2_090.44)
        #expect(ListeningStore.position(work.id) == nil, "a stand from estimated durations")
        #expect(work.places.place(work.id)?.track == 5, "the jump is lost when the app ends now")
        work.reads.open()
        #expect(await work.player.realDurationsForAMark(work.id))
        let stand = try #require(ListeningStore.mark(work.id), "the jump is lost")
        #expect(abs(stand.position - 2_090.44) < 1 && stand.updatedAtMs >= before, "\(stand)")
        for _ in 0..<3 { await work.player.syncProgress(.tick) }
        #expect(ListeningStore.mark(work.id)?.updatedAtMs == stand.updatedAtMs, "a tick without sound dated the place anew")
    }

    @Test("a silent title that follows another device while its durations are estimated writes nothing of its own, then or later", .heldTrack)
    func aFollowedPlaceIsNoStand() async throws {
        let work = try await Self.playing(holdBehind: true)
        defer { work.end() }
        await work.player.seek(to: 2_090.44, userInitiated: false)
        #expect(work.places.place(work.id) == nil, "another device's place is kept as the own one")
        work.reads.open()
        #expect(await work.player.realDurationsForAMark(work.id))
        for _ in 0..<3 { await work.player.syncProgress(.tick) }
        #expect(ListeningStore.position(work.id) == nil, "another device's place went out as the own one")
    }

    @Test("taking real durations that differ from the estimate: the stand is the place over the real parts, not the estimated time", .heldTrack)
    func adoptionWithOtherDurations() async throws {
        // Parts three and four at 40 kbit/s: 400 s each instead of the
        // estimated 500. Part five starts at 1860.44 s, not at 2060.44 s.
        let work = try await Self.playing(kbps: [3: 40_000, 4: 40_000], holdBehind: true)
        defer { work.end() }
        #expect(work.player.durationsEstimated)
        await work.player.seek(to: 2_090.44)
        work.player.recordHaltStand()
        let place = try #require(work.places.place(work.id))
        #expect(place.track == 5 && abs(place.offset - 30) < 1)
        work.reads.open()
        #expect(await work.player.realDurationsForAMark(work.id))
        let stand = try #require(ListeningStore.position(work.id))
        #expect(abs(stand - 1_890.44) < 1, "the stand travelled in estimated coordinates: \(stand)")
        #expect(abs(work.player.currentTime - 1_890.44) < 1, "the player shows the estimated time: \(work.player.currentTime)")
    }

    @Test("a real stand goes first: the start takes it and the place goes", .heldTrack)
    func standFirst() async throws {
        let work = try await Self.playing()
        defer { work.end() }
        work.player.stop()
        work.places.note(work.id, track: 5, offset: 30, atMs: 1)
        ListeningStore.record(work.id, position: 100, duration: 5_560, atMs: Date().timeIntervalSince1970 * 1000)
        let again = try await work.again()
        defer { again.stop() }
        #expect(abs(again.currentTime - 100) < 1)
        #expect(work.places.place(work.id) == nil)
    }

    @Test("reads behind that failed start again at the next occasion, without a start, and the real durations are taken", .heldTrack)
    func readAgain() async throws {
        let work = try await Self.playing(failFrom: 3)
        defer { work.end() }
        try #require(await eventually("every read was asked once") {
            work.reads.lock.withLock { work.reads.count } >= Self.sizes.count
        })
        #expect(work.player.durationsEstimated, "the precondition: the reads behind failed")
        work.reads.lock.withLock { work.reads.failFrom = nil }
        await work.player.readRealDurationsAgain(by: "network back")
        #expect(!work.player.durationsEstimated, "the occasion did not read again")
        #expect(work.isReal)
    }

    /// Says estimated, and its real durations cannot be read.
    final class EstimatingProvider: AudioProvider {
        var resolves = false
        /// What happens while the real durations are read.
        var whileResolving: () -> Void = {}
        /// The real durations were read: the source estimates no longer,
        /// whatever the player still shows.
        private(set) var resolved = false
        /// The title with its real durations; nil fails to load.
        var detail: LibraryItemDetail?
        var providerId: String { "estimating" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { [:] }
        func estimatesDurations(itemId: String, beforeTrack index: Int) -> Bool { !resolved }
        func resolveDurations(itemId: String) async -> Bool {
            whileResolving()
            if resolves { resolved = true }
            return resolves
        }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
            guard let detail else { throw GutenbergUnavailable() }
            return detail
        }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { nil }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    /// The source knows the real durations from then on; the player that
    /// still shows the estimate is asked again and again, and says no until
    /// it took them over.
    @Test("a mark waits and no stand is written until the player itself has the real durations, whatever its source knows", .ownStores)
    func aMarkWithoutTheTitleWaits() async {
        func title(_ seconds: [Double]) -> LibraryItemDetail {
            var tracks: [ABSAudioTrack] = []
            for (index, length) in seconds.enumerated() {
                tracks.append(ABSAudioTrack(index: index, startOffset: tracks.reduce(0) { $0 + ($1.duration ?? 0) }, duration: length,
                                            contentUrl: "/nowhere/\(index).mp3", metadata: nil))
            }
            return LibraryItemDetail(id: "gut:1", media: LibraryItemMedia(metadata: nil, duration: seconds.reduce(0, +), chapters: nil,
                                                                          tracks: tracks), userMediaProgress: nil)
        }
        let provider = EstimatingProvider()
        let model = PlayerViewModel(provider: provider, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: title([10]))
        defer { model.stop() }
        provider.resolves = true
        for turn in 1...2 {
            #expect(await !model.realDurationsForAMark("gut:1"), "ask \(turn): the mark would be written with an estimated length")
        }
        #expect(provider.resolved, "the precondition: the source knows the real durations")
        model.currentTime = 5
        model.recordHaltStand()
        #expect(ListeningStore.mark("gut:1") == nil, "a halt wrote a stand in estimated seconds")
        model.saveLocalStand("gut:1")
        #expect(ListeningStore.mark("gut:1") == nil, "the clock wrote a stand in estimated seconds")
        provider.detail = title([10, 20])
        #expect(await !model.realDurationsForAMark("gut:1"), "a title of other parts was taken for the one that plays")
        provider.detail = title([12])
        #expect(await model.realDurationsForAMark("gut:1"))
        #expect(model.duration == 12 && !model.durationsEstimated, "the player shows \(model.duration)")
        model.recordHaltStand()
        #expect(ListeningStore.mark("gut:1") != nil, "with the real durations no stand is written")
    }

    @Test("a mark in the player that waited for the real durations writes no stand for the next account and says so, by either door; without a switch it goes through",
          .ownStores, arguments: [true, false], [true, false])
    func aMarkThatWaitedWritesNothingForTheNext(byTheDoor: Bool, switches: Bool) async {
        let id = "gut:1"
        let track = ABSAudioTrack(index: 0, startOffset: 0, duration: 10, contentUrl: "/nowhere/0.mp3", metadata: nil)
        let title = LibraryItemDetail(id: id, media: LibraryItemMedia(metadata: nil, duration: 10, chapters: nil, tracks: [track]),
                                      userMediaProgress: nil)
        let provider = EstimatingProvider()
        let model = PlayerViewModel(provider: provider, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: title)
        defer { model.stop() }
        provider.resolves = true
        provider.detail = title
        var asked = false
        provider.whileResolving = {
            asked = true
            if switches { ListeningStore.replaceForNewOwner(with: nil, where: { _ in true }) }
        }
        if byTheDoor {
            let entry = LibraryItem(id: id, media: title.media, addedAt: nil)
            let refusal = await model.markWithTheBookDoor(entry, coordinator: CoordinatorRig.make(provider: provider), libraryViewModel: nil)
            #expect((refusal != nil) == switches, "the door says: \(refusal ?? "nothing")")
        } else {
            // The sentence of the load, which has no address here.
            model.errorMessage = nil
            await model.toggleFinished()
            #expect((model.errorMessage != nil) == switches, "the player says: \(model.errorMessage ?? "nothing")")
        }
        #expect(asked, "the precondition: the mark waited")
        #expect(model.isFinished != switches, "the button shows a mark that was not written")
        #expect((ListeningStore.backup(id) == nil) == switches)
    }

    @Test("a download whose real durations cannot be read keeps no detail and fails with the sentence of Gutenberg")
    func downloadFails() async {
        let detail = LibraryItemDetail(id: "gut:1", media: LibraryItemMedia(metadata: nil, duration: 10, chapters: nil, tracks: nil),
                                       userMediaProgress: nil)
        do {
            _ = try await DownloadManager.detailToKeep(detail, provider: EstimatingProvider())
            Issue.record("the estimated detail was kept")
        } catch {
            #expect(error as? GutenbergUnavailable != nil)
            #expect(ErrorSentence.of(error) == String(localized: "Gutenberg is not answering right now."))
        }
    }

    @Test("the download itself asks for the real durations: without them it leaves no detail and does not count as offline")
    func downloadAsks() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        // Every track lies here already, so only the detail is missing.
        try own.write(Data([0xFF, 0xFB] + [UInt8](repeating: 0, count: 10)), to: "Downloads/gut:1/0.mp3")
        let downloads = DownloadManager(documents: own.url, database: own.database())
        await downloads.ensureScanned()
        let track = ABSAudioTrack(index: 0, startOffset: 0, duration: 10, contentUrl: "/nowhere/0.mp3", metadata: nil)
        let detail = LibraryItemDetail(id: "gut:1", media: LibraryItemMedia(metadata: nil, duration: 10, chapters: nil, tracks: [track]),
                                       userMediaProgress: nil)
        await downloads.download(item: detail, provider: EstimatingProvider(), kind: nil)
        #expect(!downloads.isDownloaded(itemId: "gut:1"), "a download with estimated durations counts as offline")
        #expect(downloads.loadCachedDetail(forItemId: "gut:1") == nil, "the estimated detail was kept")
        guard case .failed(let sentence) = downloads.phase["gut:1"] else {
            Issue.record("the download did not fail: \(String(describing: downloads.phase["gut:1"]))"); return
        }
        #expect(sentence.contains(String(localized: "Gutenberg is not answering right now.")), "\(sentence)")
    }

    @Test("a stopped player takes no real durations and writes no stand; the kept place stays for the next start", .heldTrack)
    func stoppedPlayerWritesNothing() async throws {
        let work = try await Self.playing(holdBehind: true)
        defer { work.end() }
        work.places.note(work.id, track: 5, offset: 30, atMs: 1)
        work.player.stop()
        // Stopped on estimated durations: now the real ones may come.
        work.reads.open()
        #expect(await work.provider.resolveDurations(itemId: work.id))
        await work.player.adoptResolvedDurations(itemId: work.id)
        #expect(ListeningStore.position(work.id) == nil, "a stopped player wrote a stand")
        #expect(work.places.place(work.id) != nil, "a stopped player dropped the place")
    }

    @Test("stopping the player ends its watch for the real durations", .heldTrack)
    func stopEndsTheWatch() async throws {
        let work = try await Self.playing(holdBehind: true)
        defer { work.end() }
        let watch = try #require(work.player.resolvedWatch, "the precondition: estimated durations are watched")
        #expect(!watch.isCancelled)
        work.player.stop()
        #expect(watch.isCancelled && work.player.resolvedWatch == nil)
    }
}
#endif
