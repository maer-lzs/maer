// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// What the queue does with one track, asked once: a local file, a stream
/// with its address and headers, or a wait for the plan or the sign-in.
struct TrackRequestTests {
    @Test("the queue asks a track's sign-in once: one call between the append and the end of the build", .needsTheSources)
    func theQueueAsksTheSignInOnce() throws {
        let text = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/PlayerViewModel.swift"))
        let start = try #require(text.range(of: "    private func appendPlannedTracks() {"))
        let build = try #require(text[start.upperBound...].range(of: "    private func queueItem("))
        let end = try #require(text[build.upperBound...].range(of: "\n    }\n"))
        let stretch = text[start.lowerBound..<end.upperBound]
        #expect(stretch.components(separatedBy: "streamAuthHeaders(").count - 1 == 1,
                "the queue asks a track's sign-in more than once")
    }

    private let stream = URL(string: "https://host.example/track.mp3")!
    private let end = URL(string: "https://cdn.example/track.mp3")!
    private let file = URL(fileURLWithPath: "/tmp/track.mp3")
    private let signIn = ["Authorization": "Bearer t"]

    @Test("the rule of one track: a file, a stream at its address or at its plan's end, a wait for the plan or the sign-in")
    func theRule() {
        #expect(TrackRequest.of(url: nil, headers: nil, serverNeedsPlan: false, plan: nil) == .noAddress)
        #expect(TrackRequest.of(url: file, headers: [:], serverNeedsPlan: false, plan: nil) == .local(file))
        #expect(TrackRequest.of(url: stream, headers: [:], serverNeedsPlan: false, plan: nil) == .stream(stream, headers: [:]),
                "a stream without headers is asked at its address")
        #expect(TrackRequest.of(url: stream, headers: nil, serverNeedsPlan: false, plan: nil) == .waitsForSignIn)
        #expect(TrackRequest.of(url: stream, headers: signIn, serverNeedsPlan: false, plan: nil) == .planNotAsked(signInReadable: true),
                "a sign-in needs a plan")
        #expect(TrackRequest.of(url: stream, headers: signIn, serverNeedsPlan: false, plan: .waiting)
                == .waitsForPlan(unanswered: false, signInReadable: true))
        #expect(TrackRequest.of(url: stream, headers: nil, serverNeedsPlan: true, plan: .unanswered)
                == .waitsForPlan(unanswered: true, signInReadable: false), "the wait carries the sign-in it could not read")
        #expect(TrackRequest.of(url: stream, headers: signIn, serverNeedsPlan: false, plan: .plain) == .stream(stream, headers: signIn))
        #expect(TrackRequest.of(url: stream, headers: signIn, serverNeedsPlan: true, plan: .resolved(end, headers: ["X": "y"]))
                == .stream(end, headers: ["X": "y"]), "a resolved plan asks its end with its headers")
        #expect(TrackRequest.of(url: stream, headers: nil, serverNeedsPlan: true, plan: .resolved(end, headers: ["X": "y"]))
                == .waitsForSignIn, "a plan does not stand in for a sign-in that cannot be read")
    }
}
#endif
