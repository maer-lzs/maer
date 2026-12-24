// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A jump of the person waits until the end of its stream was asked, and the
/// title is played meanwhile. Playing moves around the place the title stood
/// at, after a long pause and after a renewed sign-in; that move gives way.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles, .timeLimit(.minutes(3)))
struct JumpThatWaitsTests {
    nonisolated enum Way: CaseIterable, Sendable {
        /// Paused for minutes, and a jump into a part nobody asked for yet.
        case afterALongPause
        /// Paused for a moment, and the sign-in was renewed meanwhile.
        case afterARenewedSignIn
    }

    @Test("a jump that waits for its stream arrives, though the title is played meanwhile", arguments: Way.allCases)
    func theJumpArrives(_ way: Way) async throws {
        let host = try StreamAccessTests.ExpiringHost(seconds: 600, bytesPerSecond: 400_000)
        try await host.start()
        defer { host.stop() }
        let source = StreamAccessTests.ExpiringSource(host)
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        model.answerInOwnSettings()
        model.takesTheSession = {}
        // The start asks for the first part and the two behind it.
        await model.load(item: LibraryItemDetail(
            id: "waits-\(UUID().uuidString)",
            media: LibraryItemMedia(metadata: nil, duration: 3_600, chapters: nil,
                                    tracks: (0..<6).map { ABSAudioTrack(index: $0, startOffset: Double($0) * 600, duration: 600,
                                                                        contentUrl: "/part-\($0).wav", metadata: nil) }),
            userMediaProgress: MediaProgress(currentTime: 100, duration: 3_600, progress: nil, isFinished: false,
                                             lastUpdate: Date().timeIntervalSince1970 * 1000)))
        await model._testPlansSettled()
        try #require(model._testQueuedTracks().first == 0, "the precondition: the first part is loaded")
        try #require(model.currentTime == 100, "the precondition: it stands in the first part")
        let target: Double
        switch way {
        case .afterALongPause:
            model._testPaused(minutesAgo: 5)
            target = 2_500
        case .afterARenewedSignIn:
            host.expire(to: "a2")
            source.access = "a2"
            target = 300
        }
        let jump = Task { await model.seek(to: target) }
        for _ in 0..<100_000 where !model._testJumps { await Task.yield() }
        try #require(model._testJumps && model.currentTime < target, "the precondition: the jump waits")
        model.play(caller: "witness")
        await jump.value
        #expect(model.currentTime >= target, "the jump is lost, the title stands at \(model.currentTime)")
        #expect(model._testQueuedTracks().first == Int(target) / 600, "another part is loaded: \(model._testQueuedTracks())")
        #expect(model.isPlaying)
    }
}
#endif
