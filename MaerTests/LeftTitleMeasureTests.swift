// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
import Foundation
import Testing
@testable import Maer

/// Where the marker of this measurement lies and where its lines go. Of its
/// own, since the condition of a suite cannot name a member of the suite.
nonisolated enum LeftTitleMarker {
    /// The home of the host, from the path of this file: the simulator's own
    /// home and temporary folder lie in its container.
    static let hostHome = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    static let gate = hostHome.appendingPathComponent(".maer-left-titles").path
    static var isThere: Bool { FileManager.default.fileExists(atPath: gate) }
    static let out = hostHome.appendingPathComponent(".maer-left-titles-out.txt")
}

/// Asks for the measurements that hold no promise and take seconds: their
/// lines are read by a person, and no run needs them.
nonisolated enum MeasureMarker {
    static var isThere: Bool { FileManager.default.fileExists(atPath: gate) }
    static let gate = LeftTitleMarker.hostHome.appendingPathComponent(".maer-measure").path
    static let why: Comment = "the marker for the measurements is not on the host"
}

/// Measures what a title that was left still holds at a host that takes
/// every request, answers none and stays open: after how many such titles a
/// file on the device no longer loads, how many requests a title of many
/// files holds, and which way of letting a queue go ends them. While the
/// process loads nothing, no other case plays a file either. So these run
/// alone and only on request, with the marker file `LeftTitleMarker.gate` on the host. Each
/// line `LEFTTITLES` goes to the output and to `LeftTitleMarker.out` beside the marker.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles, .timeLimit(.minutes(20)), .enabled(if: LeftTitleMarker.isThere, "the marker for this measurement is not on the host"))
struct LeftTitleMeasureTests {
    private static func emit(_ line: String) throws {
        let line = "LEFTTITLES ios=\(ProcessInfo.processInfo.operatingSystemVersionString) \(line)\n"
        print(line, terminator: "")
        if !FileManager.default.fileExists(atPath: LeftTitleMarker.out.path) { try Data().write(to: LeftTitleMarker.out) }
        let handle = try FileHandle(forWritingTo: LeftTitleMarker.out)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(line.utf8))
        try handle.close()
    }

    /// Whether a new player gets a file on the device ready within the time.
    private static func loads(_ file: URL, within limit: Duration) async -> Bool {
        let item = AVPlayerItem(url: file)
        let player = AVPlayer(playerItem: item)
        defer { player.replaceCurrentItem(with: nil) }
        return await holds(within: limit) { item.status == .readyToPlay }
    }

    @Test("Measurement: how many titles left behind until a file on the device no longer loads", .needsAudio,
          arguments: LeftBy.allCases, [1, 12])
    func howManyTitles(left: LeftBy, files: Int) async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let file = folder.url.appendingPathComponent("here.wav")
        try SilentAudio.wav(seconds: 60).write(to: file)
        try #require(await Self.loads(file, within: .seconds(10)), "the precondition: a file on the device loads")

        let host = try await LoopbackServer.start { _ in .silence }
        let source = HostedTitles(host)
        var model = source.model()
        var blockedAt: Int?
        for count in 1...80 {
            let asked = host.requests.count
            await model.load(item: HostedTitles.title(files: files))
            model.player?.rate = 1
            let arrived = await holds(within: .seconds(2)) { host.requests.count > asked }
            model = left.leave(model, for: source.model())
            try Self.emit("left=\(left.rawValue) files=\(files) title=\(count) arrived=\(arrived) asked=\(host.requests.count) held=\(host.unanswered.count)")
            if !(await Self.loads(file, within: .seconds(3))) {
                blockedAt = count
                break
            }
        }
        let held = host.unanswered.count
        model.stop()
        // Its end closes every connection: the file loads again.
        host.stop()
        let clock = ContinuousClock()
        let began = clock.now
        let again = await Self.loads(file, within: .seconds(60))
        try Self.emit("left=\(left.rawValue) files=\(files) BLOCKED_AT=\(blockedAt.map(String.init) ?? "none in 80") held=\(held) loads_after_host_ended=\(again) after=\(clock.now - began)")
        #expect(again, "the file does not load after the host ended: the cases behind this one measure nothing")
    }

    /// What may end the requests of a queue nobody plays any more.
    enum Way: String, CaseIterable {
        case released, emptied, currentReplaced, loadingCancelled, emptiedAndCancelled, cancelledThenEmptied

        @MainActor
        func letGo(_ player: AVQueuePlayer) {
            let items = player.items()
            switch self {
            case .released: break
            case .emptied: player.removeAllItems()
            case .currentReplaced: player.replaceCurrentItem(with: nil)
            case .loadingCancelled: items.forEach { $0.asset.cancelLoading() }
            case .emptiedAndCancelled:
                player.removeAllItems()
                items.forEach { $0.asset.cancelLoading() }
            // Each item while it still lies in the queue, its waiting jumps first.
            case .cancelledThenEmptied:
                for item in items {
                    item.cancelPendingSeeks()
                    item.asset.cancelLoading()
                }
                player.removeAllItems()
            }
        }
    }

    @Test("Measurement: which way of letting a queue go ends its requests, and what the items say of it",
          arguments: Way.allCases, [1, 12])
    func whichWayEndsThem(way: Way, files: Int) async throws {
        let host = try await LoopbackServer.start { _ in .silence }
        defer { host.stop() }
        let titles = 5
        var failed = 0
        for title in 0..<titles {
            let asked = host.requests.count
            var items = (0..<files).map { AVPlayerItem(asset: AVURLAsset(url: host.url("/\(title)/\($0).wav"))) }
            var player: AVQueuePlayer? = AVQueuePlayer(items: items)
            player?.rate = 1
            await holds(within: .seconds(5)) { host.requests.count > asked }
            if let player { way.letGo(player) }
            player = nil
            // Released, nobody but the player's own machinery holds an item.
            if way != .released {
                _ = await holds(within: .milliseconds(500)) { items.contains { $0.status == .failed } }
                failed += items.count { $0.status == .failed }
            }
            items = []
        }
        let held = host.unanswered.count
        let clock = ContinuousClock()
        let began = clock.now
        let ended = await holds(within: .seconds(10)) { host.unanswered.isEmpty }
        try Self.emit("way=\(way.rawValue) files=\(files) titles=\(titles) asked=\(host.requests.count) held_at_the_end=\(held) all_ended=\(ended) after=\(clock.now - began) still_held=\(host.unanswered.count) items_failed=\(failed)")
        #expect(host.requests.count >= titles, "the precondition: every title asked the host")
    }
}
#endif
