// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// „Ist das geladen?" is TWO questions under one name:
///
/// - `isDownloaded` is called download and answers OFFLINE AVAILABILITY.
///   An imported local file is available offline and was never
///   downloaded (`LocalProvider` can `.alwaysLocal`).
/// - `isDeletableDownload` answers whether WE fetched something whose
///   deletion frees space.
///
/// Seven delete gates asked the first and meant the second. For an
/// imported local audiobook, „Download loeschen" thus appeared in the menu,
/// the tap removed a `Downloads/` directory that never existed, the
/// entry stayed, the button stayed, and nothing was said.
@MainActor
struct DeletableDownloadTests {
    private func sourceText(_ relative: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
    }

    /// The case on BEHAVIOR, without a stand-in: a `local:` id leads
    /// through `AppSession.provider(for:)` to the `LocalProvider`, and that carries
    /// `.alwaysLocal`. None of it is staged.
    @Test("A local file is available offline, but not a deletable download")
    func localFileIsAvailableButNotADownload() throws {
        let home = try DownloadNotifyCountTests.home()
        defer { try? FileManager.default.removeItem(at: home.directory) }
        #expect(home.manager.isDownloaded(itemId: "local:not-loaded"), "a local file plays without a network")
        #expect(!home.manager.isDeletableDownload(itemId: "local:not-loaded"), "a local file was never loaded: deleting it frees nothing")
    }

    /// The counter-check, so the case above is not green because the second
    /// question always answers false: without a local source a title that is
    /// not loaded is neither, a loaded one is both, a deleted one neither again.
    @Test("Without a local source both questions say the same: not loaded, loaded, deleted", .ownStores)
    func withoutALocalSourceBothAgree() async throws {
        let home = try DownloadNotifyCountTests.home()
        defer { try? FileManager.default.removeItem(at: home.directory) }
        await home.manager.ensureScanned()
        let id = "li_both"
        #expect(!home.manager.isDownloaded(itemId: id) && !home.manager.isDeletableDownload(itemId: id))
        let book = try DownloadNotifyCountTests.plant(id, tracks: 1, in: home)
        await home.manager.download(item: book, provider: DownloadNotifyCountTests.AddressProvider(), kind: .audiobooks)
        #expect(home.manager.isDownloaded(itemId: id) && home.manager.isDeletableDownload(itemId: id))
        home.manager.deleteDownload(itemId: id)
        #expect(!home.manager.isDownloaded(itemId: id) && !home.manager.isDeletableDownload(itemId: id))
    }

}
#endif
