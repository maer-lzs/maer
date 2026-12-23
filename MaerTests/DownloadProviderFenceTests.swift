// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A download gets the provider OF THE TITLE, never a named one.
///
/// Two findings of the same class in one day, in two tabs:
///
/// - `MusicAlbumView` passed the Subsonic provider as fixed to both album
///   downloads. With a Jellyfin library that was the wrong server.
/// - `PodcastComponents` passed the RSS provider as fixed to two episode
///   downloads (continue card and download button). An ABS episode carries an
///   `abspod:` id, the RSS store is an exact index over its
///   own guids, so it does not find it. The guard behind it returned
///   silently. The button did nothing and said nothing.
///
/// Both times the right version stood in the SAME file: `PodcastComponents`
/// long since asks `router.provider(item.id)` in a third place, and in
/// `MusicAlbumView` fifteen of the eighteen handles asked the configured
/// provider. It was never an opinion, it was a remnant.
struct DownloadProviderFenceTests {
    private func codeOf(_ relative: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }

    /// And the half that belongs to the person: a failed fetch is reported,
    /// on the title and in the log; without it the button does nothing and
    /// says nothing.
    @Test("The one action reports a failed fetch: the title shows the sentence of its error, the log a line", .ownStores)
    @MainActor
    func theOneActionReportsAFailedFetch() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let manager = DownloadManager(documents: folder.url, database: folder.database())
        await manager.ensureScanned()
        let source = MockProvider()
        let id = "li_\(UUID().uuidString)"
        var refusal: (any Error)?
        do { _ = try await source.fetchItemDetail(itemId: id) } catch { refusal = error }
        let error = try #require(refusal, "the precondition: the source has no such title")
        let since = Date()
        await manager.startDownload(itemId: id, kind: .audiobooks, provider: source)
        #expect(manager.phase[id] == .failed(DownloadManager.failureSentence(for: error)),
                "it says \(String(describing: manager.phase[id]))")
        let lines = try AppLogLines.library(since: since, prefix: "DOWNLOAD detail fetch failed")
        // By the reason: the line may hold the id only as a hash.
        let reason = FailureReason.of(error)
        #expect(lines.count { $0.contains(reason) } == 1, "the lines: \(lines)")
    }
}
#endif
