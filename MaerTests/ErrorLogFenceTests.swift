// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A log line describes an error only through a form that carries no
/// address: `FailureReason.of` (domain and number), `FreeCatalog.logReason`
/// or `ErrorSentence`. The free description of a `URLError` names the
/// address that failed, query and all, and a media address of Jellyfin,
/// Subsonic or Audiobookshelf carries its access there. Counted are
/// `String(describing: error)`, `\(error)` and `error.localizedDescription`
/// in a log line; the stock names each file with its reason and only falls.
///
/// The limit: the fence reads a log call on one line and an error by the
/// name `error`. An error named otherwise, or described on a line before,
/// passes it.
struct ErrorLogFenceTests {
    /// Why the fence exists, measured: the free description of a failed
    /// request names its address with the access in the query.
    @Test("a URLError's free description carries the address and its key; the reason of the fence does not")
    func aURLErrorNamesItsAddress() throws {
        let address = try #require(URL(string: "https://jellyfin.example.test/Audio/a/universal?ApiKey=key-in-query-7"))
        let error = URLError(.timedOut, userInfo: [NSURLErrorFailingURLErrorKey: address,
                                                   NSURLErrorFailingURLStringErrorKey: address.absoluteString])
        #expect(String(describing: error).contains("key-in-query-7"))
        #expect(!FailureReason.of(error).contains("key-in-query-7"))
    }
}
#endif
