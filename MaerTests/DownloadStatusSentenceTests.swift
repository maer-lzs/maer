// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A download the server refused with a status says the status, short and
/// right for every status; every other failure keeps its own sentence.
struct DownloadStatusSentenceTests {
    @Test("a status of a download reports its number to the one place")
    func theStatusReportsItsNumber() {
        #expect(ErrorSentence.code(of: DownloadStatusError(status: 503)) == 503)
        #expect(ErrorSentence.code(of: DownloadStatusError(status: 404)) == 404)
    }

    @Test("a download refused with a status says that it failed, with the status")
    func aStatusSaysItFailed() {
        #expect(DownloadManager.failureSentence(for: DownloadStatusError(status: 404))
                == ErrorSentence.with(String(localized: "Download failed."), code: 404))
        #expect(DownloadManager.failureSentence(for: DownloadStatusError(status: 503))
                == ErrorSentence.with(String(localized: "Download failed."), code: 503))
    }

    @Test("a failure without a status keeps its own sentence behind the colon")
    func aFailureWithoutStatusKeepsItsSentence() {
        let short = ShortDownloadError(bytes: 10, stated: 20)
        #expect(DownloadManager.failureSentence(for: short)
                == String(localized: "Download failed: \(ErrorSentence.of(short))"))
        let offline = URLError(.notConnectedToInternet)
        #expect(DownloadManager.failureSentence(for: offline)
                == String(localized: "Download failed: \(ErrorSentence.of(offline))"))
        let unread = APIError.decoding("no field")
        #expect(DownloadManager.failureSentence(for: unread)
                == String(localized: "Download failed: \(ErrorSentence.of(unread))"), "a source's error without a status")
    }

    @Test("the details of a download refused with a status say that it failed, with the status")
    func theDetailsStatusSaysItFailed() {
        #expect(DownloadManager.failureSentence(for: APIError.http(404, "<html>gone</html>"))
                == ErrorSentence.with(String(localized: "Download failed."), code: 404))
    }

    /// The details' failure stands in
    /// `DownloadProviderFenceTests/theOneActionReportsAFailedFetch`.
    @Test("a track the server refuses with a status ends the download with the short sentence and its number", .ownStores)
    @MainActor
    func aRefusedTrackSaysTheShortSentence() async throws {
        let server = try await LoopbackServer.start { _ in .answer(.status(404)) }
        defer { server.stop() }
        let folder = try OwnFolder()
        defer { folder.remove() }
        let own = try #require(OwnStores.current)
        let downloader = FileDownloader(identifier: "own-\(UUID().uuidString)", defaults: own.defaults)
        defer { downloader.testEndSession() }
        let manager = DownloadManager(documents: folder.url, database: folder.database(), downloader: downloader)
        await manager.ensureScanned()
        let book = TrackFileSizeTests.book("li_refused", path: server.url("/track.mp3").absoluteString, size: 100)
        await manager.download(item: book, provider: TrackFileSizeTests.SizedProvider(original: true), kind: .audiobooks)
        #expect(server.requests.map(\.path) == ["/track.mp3"], "the precondition: the server was asked for the track")
        #expect(manager.phase["li_refused"] == .failed(ErrorSentence.with(String(localized: "Download failed."), code: 404)),
                "it says \(String(describing: manager.phase["li_refused"]))")
        #expect(manager.localTrackMap(forItemId: "li_refused").isEmpty, "the answer of the refusal was kept as a track")
    }
}
#endif
