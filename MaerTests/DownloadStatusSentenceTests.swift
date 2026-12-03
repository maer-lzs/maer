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

    /// The function is witnessed alone; this fence holds that the failure of
    /// a track and the failure of the details take exactly it.
    @Test("the failure of a track and of the details take the sentence from the one function", .needsTheSources)
    func theTrackFailureTakesTheFunction() throws {
        let manager = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/DownloadManager.swift"))
        #expect(manager.components(separatedBy: "phase[itemId] = .failed(Self.failureSentence(for: error))").count - 1 == 2,
                "the failure of a track or of the details does not take the function")
        let failure = try #require(manager.range(of: "// Keep partial files: the next attempt fetches only missing tracks,"))
        #expect(manager[failure.upperBound...].prefix(700).contains(".failed(Self.failureSentence(for: error))"),
                "the function is not on the way of a track that failed")
        #expect(!manager.contains("\"Download failed: \\(ErrorSentence.of(error))\"))\n            Logger.library.error(\"DOWNLOAD detail fetch failed"),
                "the details still say the long sentence")
    }

    @Test("the sentence is in German as chosen, and in Spanish, French and Italian", .needsTheSources)
    func theSentenceIsTranslated() throws {
        let key = "Download failed."
        let values = try CatalogValues.all().filter { $0.catalog == "Localizable" && $0.key == key && $0.part.isEmpty }
        #expect(values.first { $0.language == "de" }?.text == "Download fehlgeschlagen.")
        for language in ["es", "fr", "it"] {
            let text = values.first { $0.language == language }?.text ?? ""
            #expect(!text.isEmpty && text != key, "\(language): \(text)")
        }
    }
}
#endif
