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
}
#endif
