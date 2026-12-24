// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
import Foundation
import Testing
@testable import Maer

/// Asks for the measurement: 720 taps with the real player take about half an
/// hour, and `PlayFromAChosenPlaceTests` holds the promise in every run.
nonisolated enum LongPauseMarker {
    static var isThere: Bool { FileManager.default.fileExists(atPath: gate) }
    static let gate = LeftTitleMarker.hostHome.appendingPathComponent(".maer-long-pause").path
}

/// Where a title begins when a place is tapped after a pause, with the
/// system's own player: a resume after two minutes steps back a little, and
/// that step must not take the title away from the tap. Ten taps each, so
/// that "always" and "now and then" can be told apart in the log.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles, .timeLimit(.minutes(10)), .enabled(if: LongPauseMarker.isThere, "the marker for this measurement is not on the host"))
struct LongPauseMeasureTests {
    nonisolated enum Way: String, CaseIterable, Sendable { case page, open }
    nonisolated enum Source: String, CaseIterable, Sendable { case device, stream, slowStream }
    /// How many files the title has, and in which the tapped place lies.
    nonisolated enum Target: String, CaseIterable, Sendable {
        case onlyFile, sameFile, otherFile
        var files: Int { self == .onlyFile ? 1 : 3 }
        var place: Double { self == .otherFile ? 700 : 400 }
    }

    nonisolated struct Combination: Sendable, CustomTestStringConvertible {
        let way: Way, source: Source, target: Target
        /// Minutes; the first is too short for a step back, the counter-check.
        let pause: Int
        var testDescription: String { "\(way) \(source) \(target) \(pause) min" }
        static let all = Way.allCases.flatMap { way in
            Source.allCases.flatMap { source in
                Target.allCases.flatMap { target in
                    [1, 3, 15, 90].map { Combination(way: way, source: source, target: target, pause: $0) }
                }
            }
        }
    }

    nonisolated static let seconds = 600.0
    nonisolated static let left = 100.0

    /// A title of files of ten minutes, on the device or at a host with a
    /// sign-in, whose server answers about it at once.
    final class LongTitle: AudioProvider {
        let id = "chosen-\(UUID().uuidString)"
        let files: Int
        let file: URL?
        let port: UInt16
        init(files: Int, file: URL?, port: UInt16) {
            self.files = files
            self.file = file
            self.port = port
        }
        var item: LibraryItem {
            LibraryItem(id: id, media: LibraryItemMedia(metadata: nil, duration: Double(files) * LongPauseMeasureTests.seconds,
                                                       chapters: nil, tracks: nil), addedAt: nil)
        }
        var detail: LibraryItemDetail {
            LibraryItemDetail(
                id: id,
                media: LibraryItemMedia(metadata: nil, duration: Double(files) * LongPauseMeasureTests.seconds, chapters: nil,
                                        tracks: (0..<files).map {
                                            ABSAudioTrack(index: $0, startOffset: Double($0) * LongPauseMeasureTests.seconds,
                                                          duration: LongPauseMeasureTests.seconds, contentUrl: "/part-\($0).wav", metadata: nil)
                                        }),
                userMediaProgress: nil)
        }
        var providerId: String { "long-title" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { file == nil ? ["Authorization": "Bearer a1"] : [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        nonisolated enum Server: String, CaseIterable, Sendable { case answers, refuses, silent }
        /// What the server does with every question and every write.
        private(set) var server = Server.answers
        private var waiting: [CheckedContinuation<Void, Never>] = []
        /// Answers again whatever still waits, when it is not silent any more.
        func becomes(_ server: Server) {
            self.server = server
            guard server != .silent else { return }
            let released = waiting
            waiting = []
            for wait in released { wait.resume() }
        }
        private func reach() async throws {
            switch server {
            case .answers: return
            case .refuses: throw URLError(.notConnectedToInternet)
            case .silent: await withCheckedContinuation { waiting.append($0) }
            }
        }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
            try await reach()
            return detail
        }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { file ?? URL(string: "http://127.0.0.1:\(port)\(contentPath)") }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws { try await reach() }
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    /// One tap, as the player itself tells it.
    private struct Heard {
        /// Where the title plays in the end; nil when it did not settle.
        var landed: Double?
        /// From the tap until it sounds there.
        var after = 0.0
        /// What sounded before that, and where.
        var before: [(place: Double, seconds: Double)] = []
    }

    /// The place in the title the system's player stands at.
    private static func place(_ model: PlayerViewModel) -> Double? {
        guard let item = model.player?.currentItem, item.status == .readyToPlay, let track = model._testQueuedTracks().first else { return nil }
        let inside = item.currentTime().seconds
        return inside.isFinite ? Double(track) * Self.seconds + inside : nil
    }

    /// Follows the player from the tap until it has played for a while in one
    /// piece with no jump on its way. `meanwhile` runs once it has, before the
    /// end of the tap is waited for.
    private static func listens(_ model: PlayerViewModel, meanwhile: () -> Void = {}, _ tap: () -> Task<Void, Never>) async -> Heard {
        let clock = ContinuousClock(), began = clock.now
        func since() -> Double { (clock.now - began) / .seconds(1) }
        var heard = Heard(), last = place(model)
        var run: (place: Double, at: Double, seconds: Double)?
        let tapped = tap()
        while since() < 25 {
            await holds(within: .milliseconds(5)) { false }
            let (here, past) = (place(model), last)
            last = here
            guard let now = here, let past, model.player?.timeControlStatus == .playing else { continue }
            let step = now - past
            if step < 0 || step > 1 {
                if let run, run.seconds > 0 { heard.before.append((run.place, run.seconds)) }
                run = nil
            } else if step > 0 {
                run = (run?.place ?? past, run?.at ?? since(), (run?.seconds ?? 0) + step)
            }
            if let run, run.seconds > 0.6, model.isPlaying, !model._testJumps {
                heard.landed = run.place
                heard.after = run.at
                break
            }
        }
        meanwhile()
        await tapped.value
        return heard
    }

    @Test("a place tapped after a pause is where the title plays, ten times out of ten", .needsAudio, arguments: Combination.all)
    func aLongPause(_ combination: Combination) async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let slow = combination.source == .slowStream
        let host = try StreamAccessTests.ExpiringHost(seconds: Int(Self.seconds), bytesPerSecond: slow ? 60_000 : 400_000, delay: slow ? 0.7 : 0)
        try await host.start()
        defer { host.stop() }
        let file = combination.source == .device ? try folder.write(SilentAudio.wav(seconds: Self.seconds), to: "part.wav") : nil
        let title = LongTitle(files: combination.target.files, file: file, port: host.port)
        let coordinator = CoordinatorRig.make(provider: title)
        coordinator.route = { _ in title }
        // With the stamps unknown the mirror of the standby title leaves this
        // one, to which no pointer leads.
        coordinator.choiceStamps = { nil }
        let item = title.item
        await Reachability.$assumed.withValue(true) { await coordinator.open(item: item, autoplay: false, origin: .mirror) }
        let model = try #require(coordinator.viewModel, "the precondition: the title stands in the player")
        defer { model.stop() }
        model.answerInOwnSettings()
        model.takesTheSession = {}
        model.foreignClaim = { (nil, nil) }
        await model._testPlansSettled()

        let wanted = combination.target.place
        var taps: [Heard] = []
        for _ in 0..<10 {
            // It was heard up to the place left, and stands there paused.
            await model.seek(to: Self.left)
            await eventually("the title stands ready at the place left", within: .seconds(20)) {
                Self.place(model).map { abs($0 - Self.left) < 1 } == true && !model._testJumps
            }
            model._testPaused(minutesAgo: Double(combination.pause))
            taps.append(await Self.listens(model) {
                Task {
                    switch combination.way {
                    case .page: await model.play(from: wanted, caller: "witness")
                    case .open: await Reachability.$assumed.withValue(true) { await coordinator.open(item: item, thenSeekTo: wanted) }
                    }
                }
            })
            model.pause()
        }

        func short(_ value: Double) -> String { String(format: "%.2f", value) }
        let lost = taps.filter { $0.landed.map { abs($0 - wanted) > 1.5 } ?? true }.count
        let landed = taps.map { $0.landed.map(short) ?? "never" }.joined(separator: ",")
        let after = taps.map { $0.landed == nil ? "-" : short($0.after) }.joined(separator: ",")
        let first = taps.map { tap in
            tap.before.isEmpty ? "0" : tap.before.map { "\(short($0.seconds))@\(short($0.place))" }.joined(separator: "+")
        }.joined(separator: ",")
        let system = ProcessInfo.processInfo.operatingSystemVersion
        print("LONGPAUSE ios=\(system.majorVersion).\(system.minorVersion) way=\(combination.way) source=\(combination.source) "
            + "files=\(combination.target.files) target=\(combination.target) pause=\(combination.pause) lost=\(lost)/\(taps.count) "
            + "wanted=\(short(wanted)) landed=\(landed) after_s=\(after) sounded_first=\(first)")
        #expect(lost == 0, "\(lost) of \(taps.count) taps are lost, the title plays at \(landed)")
    }

    /// The time from the tap until the place sounds, for a title on the
    /// device; to be read beside the same lines of another state of the app.
    @Test("Measurement: how soon a tapped place sounds without a network", .needsAudio,
          arguments: Way.allCases, LongTitle.Server.allCases)
    func withoutANetwork(_ way: Way, _ server: LongTitle.Server) async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let file = try folder.write(SilentAudio.wav(seconds: Self.seconds), to: "part.wav")
        let title = LongTitle(files: 1, file: file, port: 0)
        let coordinator = CoordinatorRig.make(provider: title)
        coordinator.route = { _ in title }
        coordinator.choiceStamps = { nil }
        let item = title.item
        await Reachability.$assumed.withValue(true) { await coordinator.open(item: item, autoplay: false, origin: .mirror) }
        let model = try #require(coordinator.viewModel, "the precondition: the title stands in the player")
        defer {
            title.becomes(.answers)
            model.stop()
        }
        model.answerInOwnSettings()
        model.takesTheSession = {}
        model.foreignClaim = { (nil, nil) }
        var taps: [Heard] = []
        for _ in 0..<10 {
            await model.seek(to: Self.left)
            await eventually("the title stands ready at the place left", within: .seconds(20)) {
                Self.place(model).map { abs($0 - Self.left) < 1 } == true && !model._testJumps
            }
            model._testPaused(minutesAgo: 1)
            title.becomes(server)
            taps.append(await Self.listens(model, meanwhile: { title.becomes(.answers) }) {
                Task {
                    switch way {
                    case .page: await model.play(from: 400, caller: "witness")
                    case .open: await Reachability.$assumed.withValue(true) { await coordinator.open(item: item, thenSeekTo: 400) }
                    }
                }
            })
            model.pause()
        }
        let after = taps.map { $0.landed == nil ? "-" : String(format: "%.2f", $0.after) }.joined(separator: ",")
        let first = taps.map { String(format: "%.2f", $0.before.reduce(0) { $0 + $1.seconds }) }.joined(separator: ",")
        let system = ProcessInfo.processInfo.operatingSystemVersion
        print("TAPWITHOUTNETWORK ios=\(system.majorVersion).\(system.minorVersion) way=\(way) server=\(server) after_s=\(after) sounded_first_s=\(first)")
        #expect(taps.allSatisfy { $0.landed.map { abs($0 - 400) <= 1.5 } ?? false }, "a tap did not land")
    }
}
#endif
