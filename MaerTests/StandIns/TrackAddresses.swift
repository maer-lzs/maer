// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
import Foundation
import Testing
@testable import Maer

/// The track of a case that needs a title and no sound. Its host takes the
/// request and never answers, so the player says nothing by itself: no
/// failure, since nothing failed; no time, since a tick reads only an item
/// that is ready; no end. A file that cannot play ("/dev/null") says its
/// failure some milliseconds after the load, at any moment of the case, and
/// a real one writes its own place over a time set by hand.
///
/// The host belongs to the case, by the trait `.heldTrack`, and goes with it.
/// `stop()` of the model ends the request (`PlayerViewModel.letGo`). One of a
/// model nobody stopped stands on until the player's own deadline, minutes
/// later, and enough of them keep the process from loading anything else, a
/// local file too; so the host closes its connections at the end of the case.
/// That is told as a failure, so the case stops every model it loaded before
/// its end, also on the way out of a thrown error: then nobody hears it.
///
/// The player gives a jump over this track back at once, or after a while. A
/// case that needs neither drops the engine first (`model.player = nil`; the
/// jump then builds a queue and waits for nothing), and one that needs the
/// time between takes `HeldJumpPlayer`.
nonisolated enum HeldTrack {
    struct NoHost: Error, CustomStringConvertible {
        var description: String { "HeldTrack.address() is asked in a case without the trait .heldTrack" }
    }

    /// The host of the running case; nil outside of one.
    @TaskLocal static var host: LoopbackServer?

    static func address() throws -> String {
        guard let host else { throw NoHost() }
        return host.url("/held-\(UUID().uuidString).wav").absoluteString
    }

    /// A folder at the host, for a work whose parts bring their own names.
    static func folder() throws -> String {
        guard let host else { throw NoHost() }
        return host.url("/held-\(UUID().uuidString)").absoluteString
    }

    /// Runs `body` with a host of its own and ends that host's requests after it.
    nonisolated(nonsending)
    static func withOwnHost<T>(_ body: nonisolated(nonsending) () async throws -> T) async throws -> T {
        let own = try await LoopbackServer.start { _ in .silence }
        defer { own.stop() }
        return try await $host.withValue(own, operation: body)
    }
}

/// `.heldTrack` on a case: every argument of it has a host of its own.
nonisolated struct HeldTrackTrait: TestTrait, TestScoping {
    func provideScope(for test: Test, testCase: Test.Case?,
                      performing function: @Sendable @concurrent () async throws -> Void) async throws {
        try await HeldTrack.withOwnHost { try await function() }
    }
}

extension Trait where Self == HeldTrackTrait {
    nonisolated static var heldTrack: Self { Self() }
}

/// The track of a case that wants the failure and brings it about itself,
/// with a play it then waits for. The player tells it some time after the
/// load, never at a moment the case can name.
nonisolated enum DeadTrack {
    static let file = "/no-such-file.wav"
    /// At a loopback port nothing listens on.
    static func address(_ path: String = "dead.mp3") -> String { "http://127.0.0.1:1/\(path)" }
    /// A cover that is refused at once; a source that takes only https for one takes this.
    static let cover = "https://127.0.0.1:1/cover.jpg"
}

/// A case that plays a title of a real source asks this after the load: a
/// request to the source's own host may stand for minutes, and while it does
/// the process loads nothing else, no local file either.
@MainActor
enum OnThisMachine {
    static func holds(_ model: PlayerViewModel, sourceLocation: SourceLocation = #_sourceLocation) {
        let addresses = (model.player?.items() ?? []).compactMap { ($0.asset as? AVURLAsset)?.url }
        let outside = addresses.filter { !$0.isFileURL && $0.host() != "127.0.0.1" && $0.host() != "localhost" }
        #expect(!addresses.isEmpty, "the player holds no track, so nothing is proved", sourceLocation: sourceLocation)
        #expect(outside.isEmpty, "the player loads from \(outside.map { $0.host() ?? "an address without a host" })", sourceLocation: sourceLocation)
    }
}
#endif
