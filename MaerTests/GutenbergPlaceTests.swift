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
/// download keeps only real durations.
@MainActor
struct GutenbergPlaceTests {
    /// Part one and three seconds, eleven parts of 500 seconds at 32 kbit/s:
    /// part five starts at 2060.44 s.
    static let sizes = [967_056] + Array(repeating: 2_000_000, count: 11)

    /// The read the works start behind the first three parts reads parts
    /// three to eleven; held, it ends only when the witness opens it.
    static let behindFrom = 3

    /// The reads of one witness, handed out before the helper waits, so a
    /// watchdog opens its own gate and never one of a case running beside it.
    final class HeldReads {
        var reads: GutenbergFirstSoundTests.Reads?
    }

    static func playerWithEstimates(failFrom: Int? = nil, kbps: [Int: Double] = [:], holdBehind: Bool = false,
                                    number drawn: Int? = nil, held: HeldReads? = nil)
        async throws -> (PlayerViewModel, String, GutenbergFirstSoundTests.Reads, EstimatedPlace) {
        let number = drawn ?? 950_000 + Int.random(in: 1...9_999)
        let id = FreeCatalog.gutenbergPrefix + String(number)
        // A stand an earlier witness left under the same number would make
        // the detail a start inside the book: the number starts empty.
        ListeningStore.clearBackup(id)
        let (works, reads, _) = GutenbergFirstSoundTests.works(number, sizes: sizes, kbps: kbps, failFrom: failFrom,
                                                               holdFrom: holdBehind ? behindFrom : nil)
        held?.reads = reads
        let detail = try await FreeCatalogProvider.shared.gutenbergDetail(itemId: id, works: works)
        let places = EstimatedPlace(database: nil)
        let player = PlayerViewModel(provider: FreeCatalogProvider.shared, localTracks: { _ in [:] }, isOnline: { true },
                                     estimatedPlaces: places, stats: OwnStats.make())
        await player.load(item: detail)
        return (player, id, reads, places)
    }

    /// Waits up to two seconds for a stand to be allowed.
    static func awaitAllowed(_ id: String) async -> Bool {
        for _ in 0..<100 {
            if StandWrite.allowed(itemId: id, provider: FreeCatalogProvider.shared) { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    @Test("the witnesses' gate: while it is closed the read behind does not end and the durations stay estimated; opened, they become real",
          .timeLimit(.minutes(1)))
    func theHeldReadBehindKeepsTheEstimates() async throws {
        let (player, id, reads, _) = try await Self.playerWithEstimates(holdBehind: true)
        defer { reads.open(); player.stop() }
        // A read behind stands at the closed gate and cannot end; only then
        // is the gate of the stands read.
        for await _ in reads.atTheGate.stream { break }
        #expect(!StandWrite.allowed(itemId: id, provider: FreeCatalogProvider.shared),
                "the read behind ended while its gate was closed")
        reads.open()
        #expect(await Self.awaitAllowed(id), "the opened gate gave no real durations")
    }

    @Test("a stand an earlier run left under the drawn number does not hold the gated load behind its own gate")
    func aLeftStandDoesNotHoldTheGate() async throws {
        let number = 950_000 + Int.random(in: 1...9_999)
        let id = FreeCatalog.gutenbergPrefix + String(number)
        // A stand under the number makes the detail a start inside the book,
        // which reads every duration itself, behind the gate.
        ListeningStore.record(id, position: 100, duration: 5_560, atMs: Date().timeIntervalSince1970 * 1000)
        defer { ListeningStore.clearBackup(id) }
        let started = Date()
        var returned = false
        let held = HeldReads()
        let watchdog = Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            if !returned { held.reads?.open() }
        }
        let (player, _, reads, _) = try await Self.playerWithEstimates(holdBehind: true, number: number, held: held)
        returned = true
        watchdog.cancel()
        defer { reads.open(); player.stop() }
        #expect(Date().timeIntervalSince(started) < 4, "the gated load waited behind its own gate")
    }

    @Test("the app is right: with the real durations read before the halt, the halt writes a stand and keeps no place")
    func realDurationsBeforeTheHaltWriteAStand() async throws {
        let (player, id, _, places) = try await Self.playerWithEstimates()
        defer { player.stop() }
        try #require(await Self.awaitAllowed(id), "the precondition: the read behind ended")
        await player.seek(to: 2_090.44)
        player.recordHaltStand()
        #expect(ListeningStore.position(id) != nil, "real durations and no stand")
        #expect(places.place(id) == nil, "a place kept beside real durations")
    }

    @Test("the rule: the place in a part is the start of the part plus the time in it")
    func rule() {
        let tracks = [ABSAudioTrack(index: 0, startOffset: 0, duration: 60, contentUrl: "a", metadata: nil),
                      ABSAudioTrack(index: 1, startOffset: 60, duration: 500, contentUrl: "b", metadata: nil),
                      ABSAudioTrack(index: 2, startOffset: 560, duration: 500, contentUrl: "c", metadata: nil)]
        #expect(EstimatedPlace.position(of: .init(track: 2, offset: 30), tracks: tracks) == 590)
        #expect(EstimatedPlace.position(of: .init(track: 9, offset: 30), tracks: tracks) == 0, "a part that is not there starts the book")
    }

    @Test("estimated durations: the halt writes no stand, but keeps the part and the place in it on this device")
    func halt() async throws {
        let (player, id, reads, places) = try await Self.playerWithEstimates(holdBehind: true)
        defer { reads.open() }
        #expect(player.durationsEstimated, "the precondition: estimated")
        await player.seek(to: 2_090.44)
        player.recordHaltStand()
        #expect(ListeningStore.position(id) == nil, "a stand from estimated durations")
        let place = try #require(places.place(id), "the place was not kept")
        #expect(place.track == 5)
        #expect(abs(place.offset - 30) < 1)
        player.stop()
    }

    @Test("a new start with durations still estimated and no stand begins at the kept place")
    func startFromThePlace() async throws {
        let (player, id, reads, places) = try await Self.playerWithEstimates(holdBehind: true)
        defer { reads.open() }
        player.stop()
        places.note(id, track: 5, offset: 30, atMs: 1)
        let again = PlayerViewModel(provider: FreeCatalogProvider.shared, localTracks: { _ in [:] }, isOnline: { true },
                                    estimatedPlaces: places, stats: OwnStats.make())
        await again.load(item: try await FreeCatalogProvider.shared.fetchItemDetail(itemId: id))
        #expect(again.durationsEstimated)
        #expect(abs(again.currentTime - 2_090.44) < 1, "the start began at \(again.currentTime)")
        again.stop()
    }

    @Test("taking the real durations turns the place into a stand that travels, and the place goes")
    func adoption() async throws {
        let (player, id, reads, places) = try await Self.playerWithEstimates(holdBehind: true)
        await player.seek(to: 2_090.44)
        player.recordHaltStand()
        #expect(places.place(id) != nil)
        // The halt on estimated durations is over: now the real ones may come.
        reads.open()
        #expect(await player.realDurationsForAMark(id))
        #expect(!player.durationsEstimated)
        let stand = try #require(ListeningStore.position(id), "no stand after the real durations")
        #expect(abs(stand - 2_090.44) < 1)
        #expect(places.place(id) == nil, "the place stayed")
        player.stop()
    }

    @Test("taking real durations that differ from the estimate: the stand is the place over the real parts, not the estimated time")
    func adoptionWithOtherDurations() async throws {
        // Parts three and four at 40 kbit/s: 400 s each instead of the
        // estimated 500. Part five starts at 1860.44 s, not at 2060.44 s.
        let (player, id, reads, places) = try await Self.playerWithEstimates(kbps: [3: 40_000, 4: 40_000], holdBehind: true)
        #expect(player.durationsEstimated)
        await player.seek(to: 2_090.44)
        player.recordHaltStand()
        #expect(places.place(id) == EstimatedPlace.Place(track: 5, offset: places.place(id)?.offset ?? -1))
        reads.open()
        #expect(await player.realDurationsForAMark(id))
        let stand = try #require(ListeningStore.position(id))
        #expect(abs(stand - 1_890.44) < 1, "the stand travelled in estimated coordinates: \(stand)")
        #expect(abs(player.currentTime - 1_890.44) < 1, "the player shows the estimated time: \(player.currentTime)")
        player.stop()
    }

    @Test("a real stand goes first: the start takes it and the place goes")
    func standFirst() async throws {
        let (player, id, _, places) = try await Self.playerWithEstimates()
        player.stop()
        places.note(id, track: 5, offset: 30, atMs: 1)
        ListeningStore.record(id, position: 100, duration: 5_560, atMs: Date().timeIntervalSince1970 * 1000)
        let again = PlayerViewModel(provider: FreeCatalogProvider.shared, localTracks: { _ in [:] }, isOnline: { true },
                                    estimatedPlaces: places, stats: OwnStats.make())
        await again.load(item: try await FreeCatalogProvider.shared.fetchItemDetail(itemId: id))
        #expect(abs(again.currentTime - 100) < 1)
        #expect(places.place(id) == nil)
        again.stop()
    }

    @Test("reads behind that failed start again at the next occasion, without a start, and the real durations are taken")
    func readAgain() async throws {
        let (player, id, reads, _) = try await Self.playerWithEstimates(failFrom: 3)
        // Let the failing reads behind finish.
        for _ in 0..<50 where reads.count < Self.sizes.count - 3 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(player.durationsEstimated, "the precondition: the reads behind failed")
        reads.failFrom = nil
        await player.readRealDurationsAgain(by: "network back")
        #expect(!player.durationsEstimated, "the occasion did not read again")
        #expect(StandWrite.allowed(itemId: id, provider: FreeCatalogProvider.shared))
        player.stop()
    }

    @Test("Fence: the occasions ask for the real durations again: the network back, the return to the front, the next part", .needsTheSources)
    func occasions() throws {
        func code(_ path: String) throws -> String {
            SyncContractFenceTests.stripped(try String(contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8))
        }
        #expect(try code("Sources/Views/LibraryView.swift").contains("readRealDurationsAgain(by: \"network back\")"))
        #expect(try code("Sources/ViewModels/AppHousekeeping.swift").contains("readRealDurationsAgain(by: \"scene active\")"))
        #expect(try code("Sources/ViewModels/PlayerViewModel.swift").contains("readRealDurationsAgain(by: \"next part\")"))
    }

    @Test("Fence: the place never travels: only its own store and the table list name it", .needsTheSources)
    func placeStaysHere() throws {
        let sources = SourceTree.root.appendingPathComponent("Sources")
        let files = try FileManager.default.subpathsOfDirectory(atPath: sources.path).filter { $0.hasSuffix(".swift") }
        for file in files where !file.hasSuffix("EstimatedPlace.swift") && !file.hasSuffix("KeyedRowStore.swift") {
            let text = SyncContractFenceTests.stripped(try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8))
            // The table case, not the player's store of the places.
            let table = text.range(of: #"\.estimatedPlace(?![A-Za-z])"#, options: .regularExpression)
            #expect(table == nil && !text.contains("estimated_place"), "\(file) reaches the place")
        }
    }

    /// Says estimated, and its real durations cannot be read.
    final class EstimatingProvider: AudioProvider {
        var resolves = false
        var providerId: String { "estimating" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { [:] }
        func estimatesDurations(itemId: String, beforeTrack index: Int) -> Bool { true }
        func resolveDurations(itemId: String) async -> Bool { resolves }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail { throw GutenbergUnavailable() }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { nil }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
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

    @Test("Fence: the download keeps its detail only through the one question", .needsTheSources)
    func downloadAsks() throws {
        let manager = SyncContractFenceTests.stripped(try String(contentsOf: SourceTree.root.appendingPathComponent("Sources/Networking/DownloadManager.swift"), encoding: .utf8))
        let save = try #require(manager.range(of: "await saveDetail(item)"))
        #expect(manager[..<save.lowerBound].suffix(400).contains("try await Self.detailToKeep("))
    }

    @Test("Fence: the five-second write is a function of its own, so skipping it never ends the rest of the clock", .needsTheSources)
    func clockRunsOn() throws {
        let player = SyncContractFenceTests.stripped(try String(contentsOf: SourceTree.root.appendingPathComponent("Sources/ViewModels/PlayerViewModel.swift"), encoding: .utf8))
        let save = try #require(player.range(of: "if self.isPlaying, now - self.lastLocalSaveAt >= 5, let id = self.item?.id {"))
        let block = player[save.upperBound...].prefix(260)
        #expect(block.contains("self.saveLocalStand(id)"), "the write block stands in the clock")
        #expect(!block.contains("return"), "a return in the write block ends the whole clock")
        let function = try #require(player.range(of: "func saveLocalStand(_ id: String) {"))
        #expect(player[function.upperBound...].prefix(400).contains("guard StandWrite.allowed(itemId: id, provider: provider) else {"))
    }

    @Test("a stopped player takes no real durations and writes no stand; the kept place stays for the next start")
    func stoppedPlayerWritesNothing() async throws {
        let (player, id, reads, places) = try await Self.playerWithEstimates(holdBehind: true)
        places.note(id, track: 5, offset: 30, atMs: 1)
        player.stop()
        // Stopped on estimated durations: now the real ones may come.
        reads.open()
        #expect(await FreeCatalogProvider.shared.resolveDurations(itemId: id))
        await player.adoptResolvedDurations(itemId: id)
        #expect(ListeningStore.position(id) == nil, "a stopped player wrote a stand")
        #expect(places.place(id) != nil, "a stopped player dropped the place")
    }

    @Test("Fence: stopping the player ends its watch for the real durations", .needsTheSources)
    func stopEndsTheWatch() throws {
        let player = SyncContractFenceTests.stripped(try String(contentsOf: SourceTree.root.appendingPathComponent("Sources/ViewModels/PlayerViewModel.swift"), encoding: .utf8))
        let stop = try #require(player.range(of: "    func stop(caller: String = #function) {"))
        #expect(player[stop.upperBound...].prefix(1_500).contains("resolvedWatch?.cancel()"))
    }
}
#endif
