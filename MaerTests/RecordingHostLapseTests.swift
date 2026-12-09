// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A stand-in that stops answering in the middle of a case keeps its port:
/// a closed one could be taken by another process of the machine, which
/// would answer where the case expects no answer.
@Suite(.serialized)
struct RecordingHostLapseTests {
    @Test("after lapse() a request to the same port gets no answer, and it reached this stand-in")
    func aLapsedHostKeepsItsPort() async throws {
        let host = try HeaderRedirectMeasureTests.RecordingHost(body: Data("ok".utf8), contentType: "text/plain")
        try await host.start()
        defer { host.stop() }
        let url = try #require(URL(string: "http://127.0.0.1:\(host.port)/answer"))
        let session = URLSession(configuration: .ephemeral)
        let (_, first) = try await session.data(from: url)
        #expect((first as? HTTPURLResponse)?.statusCode == 200, "the precondition: the host answers")
        host.lapse()
        await #expect(throws: (any Error).self, "the lapsed host answered") {
            _ = try await session.data(from: url)
        }
        #expect(host.lapsedConnections >= 1, "the request did not reach this stand-in, so its port was free")
    }

    @Test("Fence: the cases of a lapsed end let their stand-in lapse, never stop it in the middle", .needsTheSources)
    func noStandInStopsInTheMiddle() throws {
        let text = try String(contentsOf: SourceTree.root.appendingPathComponent("MaerTests/SignInStreamTests.swift"), encoding: .utf8)
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(lines.filter { $0 == "lapsing.lapse()" }.count == 2, "the cases do not let their stand-in lapse")
        #expect(!lines.contains("lapsing.stop()"), "a stand-in stops in the middle of a case")
    }
}
#endif
