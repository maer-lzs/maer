// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The rest of the free error descriptions in log lines that could carry an
/// address with access: a server address typed with a user and a password
/// before the host rides in a failed request's address, and a free
/// description names that address.
struct ErrorLogRestTests {
    /// Measured, not assumed: a request to a closed port on the loopback with
    /// a user and a password in its address fails, and the line says whether
    /// the free description names the password. The reason of the fence
    /// never does.
    @Test("measure: a failed request's free description and the user part of its address")
    func aFailedRequestNamesItsUserInfo() async throws {
        let marker = "wert\(UUID().uuidString.prefix(6).lowercased())"
        let address = try #require(URL(string: "http://name:\(marker)@127.0.0.1:9/x"))
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5
        let session = URLSession(configuration: config)
        var failure: Error?
        do { _ = try await session.data(from: address) } catch { failure = error }
        let error = try #require(failure, "the closed port answered")
        let free = String(describing: error)
        print("MESSUNG userinfo-im-freien-text=\(free.contains(marker)) reason=\(FailureReason.of(error))")
        #expect(!FailureReason.of(error).contains(marker), "the reason of the fence names no password")
    }

    @Test("a failed player item logs domain and number of its last event, never its comment")
    func aPlayerFailureLogsNoComment() {
        let event = PlayerFailureLine.Event(domain: "CoreMediaErrorDomain", status: -12938,
                                            comment: "HTTP 404: https://jf.example/Audio/a/universal?ApiKey=key-in-comment-3")
        let line = PlayerFailureLine.reason(error: nil, lastEvent: event)
        #expect(line == "CoreMediaErrorDomain=-12938")
        #expect(line.map { !$0.contains("key-in-comment-3") && !$0.contains("https://") } == true)
        let error = URLError(.timedOut)
        #expect(PlayerFailureLine.reason(error: error, lastEvent: event) == FailureReason.of(error), "with an error as before")
        #expect(PlayerFailureLine.reason(error: nil, lastEvent: nil) == nil)
    }

}
#endif
