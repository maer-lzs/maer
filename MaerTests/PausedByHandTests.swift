// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A download paused by hand stays paused when the automatic run comes,
/// also after a start, until the person resumes, cancels or deletes it.
/// The cleanup of the run stays as it is and leaves no orphan behind.
@MainActor
struct PausedByHandTests {
    private static func manager(in directory: URL) async -> DownloadManager {
        let database = MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path)
        let manager = DownloadManager(documents: directory, database: database)
        await manager.ensureScanned()
        return manager
    }

    private func directory(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
    }

    @Test("the rule: an episode paused by hand is not taken, with its phase and as a partial folder after a start, even if the run began it")
    func theRuleLeavesAPause() {
        #expect(!PodcastAutoDownloadRules.takes(hasPhase: true, partial: false, begunByRun: true, pausedByHand: true, failedByHand: false), "a paused own phase")
        #expect(!PodcastAutoDownloadRules.takes(hasPhase: false, partial: true, begunByRun: true, pausedByHand: true, failedByHand: false),
                "after a start: no phase, the partial folder, the episode paused")
        #expect(!PodcastAutoDownloadRules.takes(hasPhase: true, partial: true, begunByRun: true, pausedByHand: true, failedByHand: false))
        #expect(PodcastAutoDownloadRules.takes(hasPhase: true, partial: false, begunByRun: true, pausedByHand: false, failedByHand: false), "an own running phase")
        #expect(PodcastAutoDownloadRules.takes(hasPhase: false, partial: true, begunByRun: true, pausedByHand: false, failedByHand: false), "an own partial folder")
    }

    @Test("a pause by hand enters the record; a resume, a cancel and a delete take it out")
    func thePauseIsRecordedAndLeaves() async throws {
        let kept = DownloadManager.pausedByHand
        defer { DownloadManager.pausedByHand = kept }
        let folder = directory("paused-by-hand")
        defer { try? FileManager.default.removeItem(at: folder) }
        let manager = await Self.manager(in: folder)
        let resumed = "paused-resume-\(UUID().uuidString)"
        let cancelled = "paused-cancel-\(UUID().uuidString)"
        let deleted = "paused-delete-\(UUID().uuidString)"
        for id in [resumed, cancelled, deleted] {
            manager._testHoldAsDownloading(TrackFileSizeTests.book(id, path: "\(id).mp3", size: 10), provider: nil)
            manager.pauseDownload(itemId: id)
            #expect(DownloadManager.pausedByHand.contains(id), "the pause of \(id) is not recorded")
        }
        manager._testHoldAsPaused(TrackFileSizeTests.book(resumed, path: "r.mp3", size: 10), provider: nil)
        manager.resumeDownload(itemId: resumed)
        #expect(!DownloadManager.pausedByHand.contains(resumed), "the resume left the record")
        manager.cancelDownload(itemId: cancelled)
        #expect(!DownloadManager.pausedByHand.contains(cancelled), "the cancel left the record")
        manager.deleteDownload(itemId: deleted)
        #expect(!DownloadManager.pausedByHand.contains(deleted), "the delete left the record")
    }

    /// A source whose sign-in cannot be read now.
    final class NoSignIn: AudioProvider {
        var providerId: String { "no-sign-in" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [.downloadable] }
        var streamAuthHeaders: [String: String] { [:] }
        func streamAuthHeaders(forItemId itemId: String) -> [String: String]? { nil }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail { throw NSError(domain: "no-sign-in", code: 404) }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { URL(string: contentPath) }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    @Test("a resume while the sign-in cannot be read stays paused, so the title shows its pause and not nothing")
    func aResumeWithoutSignInStaysPaused() async throws {
        let folder = directory("resume-no-sign-in")
        defer { try? FileManager.default.removeItem(at: folder) }
        let manager = await Self.manager(in: folder)
        let id = "resume-no-sign-in-\(UUID().uuidString)"
        let source = NoSignIn()
        // The control holds its source weakly.
        defer { withExtendedLifetime(source) {} }
        manager._testHoldAsPaused(TrackFileSizeTests.book(id, path: "https://abs.example.invalid/\(id).mp3", size: 10), provider: source)
        // may be nil: a resume that sends nothing gives none; its phase after it is the case.
        await manager.resumeDownload(itemId: id)?.value
        guard case .paused = manager.downloadPhase(itemId: id) else {
            Issue.record("the resume that sent nothing left the title without a phase: \(String(describing: manager.downloadPhase(itemId: id)))")
            return
        }
    }

    @Test("a cancel that meets another failure of the transfer clears like a cancel, it does not fail")
    func aCancelThatMeetsAFailureClears() {
        #expect(DownloadManager.failureClears(pendingCancel: true), "a cancelled download stood as failed and its control stayed")
        #expect(!DownloadManager.failureClears(pendingCancel: false))
        #expect(!DownloadManager.failureClears(pendingCancel: nil))
    }

    @Test("the general failure of a download asks the cancel rule first", .needsTheSources)
    func theGeneralFailureAsksTheRule() throws {
        let text = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/DownloadManager.swift"))
        #expect(text.contains("if Self.failureClears(pendingCancel: controls[itemId]?.pendingCancel) {"))
    }

    @Test("a delete stops the transfer still running for the item, so nothing writes or reports for a title that is gone")
    func aDeleteStopsItsTransfer() async throws {
        let folder = directory("delete-running")
        defer { try? FileManager.default.removeItem(at: folder) }
        let manager = await Self.manager(in: folder)
        let id = "delete-running-\(UUID().uuidString)"
        let task = URLSession(configuration: .ephemeral).downloadTask(with: URL(string: "https://example.invalid/\(id).mp3")!)
        manager._testHoldAsDownloading(TrackFileSizeTests.book(id, path: "\(id).mp3", size: 10), provider: nil, task: task)
        manager.deleteDownload(itemId: id)
        #expect(task.state != .suspended, "the transfer of a deleted download was left to run")
    }

    @Test("the cleanup deletes an expired own episode though it is paused, and no key of it stays behind")
    func theCleanupLeavesNoOrphan() async throws {
        let kept = DownloadManager.pausedByHand
        defer { DownloadManager.pausedByHand = kept }
        let folder = directory("paused-cleanup")
        defer { try? FileManager.default.removeItem(at: folder) }
        let manager = await Self.manager(in: folder)
        let id = "paused-swept-\(UUID().uuidString)"
        DownloadManager.pausedByHand.insert(id)
        // The cleanup deletes through `deleteDownloads`; deleting every
        // download takes every record with it as well.
        manager.deleteDownloads([id])
        #expect(!DownloadManager.pausedByHand.contains(id), "the swept episode left its key")
        DownloadManager.pausedByHand.insert(id)
        manager.deleteAllDownloads()
        #expect(!DownloadManager.pausedByHand.contains(id), "deleting every download left a key")
    }

    @Test("both questions of the run read the record, and the key stays on this device", .needsTheSources)
    func theRunReadsTheRecord() throws {
        let helpers = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Views/Podcasts/PodcastHelpers.swift"))
        #expect(helpers.components(separatedBy: "pausedByHand: DownloadManager.pausedByHand.contains(item.id)").count - 1 == 2,
                "a question of the run does not read the record")
        #expect(UserChoiceCatalog.statics[DownloadManager.pausedByHandKey] == .machine,
                "the record of this device's own pauses has no class or travels")
    }
}
#endif
