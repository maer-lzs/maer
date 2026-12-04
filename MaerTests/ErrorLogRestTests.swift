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

    @Test("the three requests that can carry a typed user part log the reason, not the description", .needsTheSources)
    func theThreeSitesLogTheReason() throws {
        let sites = ["Sources/Networking/PodcastServerSave.swift": "SERVERSAVE progress push failed for \\(new, privacy: .public): \\(FailureReason.of(error), privacy: .public)",
                     "Sources/Providers/LibriVoxImporter.swift": "LIBRIVOX import upload failed: \\(FailureReason.of(error), privacy: .public)",
                     "Sources/Providers/JellyfinProvider.swift": "JELLYFIN folded neighbour write failed track=\\(index) reason=\\(FailureReason.of(error), privacy: .public)"]
        for (file, line) in sites {
            let text = try FetchAnswerTests.squeezedSource(file)
            #expect(text.contains(line), "\(file) describes the error freely")
        }
        for file in ["PodcastServerSave.swift", "LibriVoxImporter.swift", "JellyfinProvider.swift"] {
            #expect(ErrorLogFenceTests.stock[file] == nil, "\(file) still stands in the stock")
        }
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

    @Test("the fence sees the widget's logger, and its two lines stand in the stock")
    func theFenceSeesTheWidgetLogger() {
        #expect(ErrorLogFenceTests.freeDescriptions(in: #"WidgetLog.logger.error("WIDGET x: \(String(describing: error), privacy: .public)")"#) == 1)
        #expect(ErrorLogFenceTests.stock["WidgetShared.swift"]?.count == 2)
    }

    @Test("no reason in the stock rests on the header alone")
    func theStockNamesTheWay() {
        for (file, entry) in ErrorLogFenceTests.stock {
            #expect(!entry.reason.contains("rides in the header"), "\(file): \(entry.reason)")
        }
    }
}
#endif
