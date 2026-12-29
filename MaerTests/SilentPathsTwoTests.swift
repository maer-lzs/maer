// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import OSLog
import Testing
@testable import Maer

/// More error paths that say what failed in a line. The cover lookup and the
/// generic fill of the recommendations end in a `catch`; those are held over
/// the whole tree by `SilentCatchFenceTests` in `tools/fences`.
@MainActor
struct SilentPathsTwoTests {
    /// Unreadable is never empty: the favourite is kept, the line names it.
    @Test("an unreadable favorite from another device stays and says so")
    func theUnreadableFavoriteStays() throws {
        let own = OwnDefaults()
        defer { own.remove() }
        let id = "radio:rb:\(UUID().uuidString)"
        let station = RadioStation(id: id, name: "Station", streamURL: "https://radio.example/stream")
        RadioStore.replaceFavorites([station], defaults: own.defaults)
        let cloud = UserChoiceFakeCloud()
        cloud.storage[UserChoiceCloudSync.blobKey] =
            [UserChoiceCatalog.favoritePrefix + id: ["t": 9_000_000_000_000.0, "v": Data("kaputt".utf8)] as [String: Any]]
        let sync = UserChoiceCloudSync(defaults: own.defaults, cloud: cloud, syncEnabled: { true },
                                       now: { 1000 }, idFormSettled: { true })
        let since = Date()
        sync.reconcile()
        #expect(RadioStore.favorites(defaults: own.defaults).map(\.id) == [id])
        let lines = try AppLogLines.library(since: since, prefix: "CHOICE favourite statement unreadable")
        #expect(lines.filter { $0.contains(id) }.count > 0, "the lines: \(lines)")
    }

    /// The lines of any category that carry the error of this test alone.
    private func lines(since: Date, naming code: Int) throws -> [String] {
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        let ofTheApp = NSPredicate(format: "subsystem == %@", AppLogSubsystem.value)
        return try store.getEntries(at: store.position(date: since), matching: ofTheApp)
            .compactMap { $0 as? OSLogEntryLog }.map(\.composedMessage).filter { $0.contains(String(code)) }
    }

    @Test("a file picker that failed imports nothing, says so and leaves a line, for local files and for a foreign library")
    func aFailedPickerSpeaks() async throws {
        let since = Date()
        let local = LocalFilesView.picked(.failure(NSError(domain: "picker", code: 482_131)))
        #expect(local.files.isEmpty && local.failure?.contains("482131") == true, "the page says nothing: \(local)")
        #expect(LocalFilesView.picked(.failure(CocoaError(.userCancelled))).failure == nil, "a closed picker is said as a failure")
        let foreign = await ForeignImportReading.read(.failure(NSError(domain: "picker", code: 482_132)), source: .opml)
        #expect(foreign.pending == nil && foreign.message?.contains("482132") == true)
        let said = try lines(since: since, naming: 48_213)
        #expect(said.filter { $0.contains("482131") }.count == 1)
        #expect(said.filter { $0.contains("482132") }.count == 1)
        let file = URL(fileURLWithPath: "/tmp/a.mp3")
        #expect(LocalFilesView.picked(.success([file])).files == [file])
    }
}
#endif
