// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS
#if canImport(Testing)
import Foundation
@testable import Maer

/// A source with a title for every id: one track of sixty seconds of
/// silence. It says which details it was asked for, and holds the answer of
/// the ids named in `holds` until `release`, so a test decides which of two
/// opens lands first.
@MainActor
final class TitleHost: AudioProvider {
    let file: URL
    var chapters: [ABSChapter]?
    var holds: Set<String> = []
    /// The ids this source refuses, as a server with a fault does.
    var refuses: Set<String> = []
    /// The ids whose file is not there.
    var gone: Set<String> = []
    /// The ids this source names no address for.
    var unnamed: Set<String> = []
    /// The titles of more than one file, with their number; the file at
    /// `index` goes by "<id>/<index>".
    var parts: [String: Int] = [:]
    private(set) var asked: [String] = []
    /// The places written to this source, in their order.
    private(set) var written: [Double] = []
    private var waiting: [String: [CheckedContinuation<Void, Never>]] = [:]
    /// The moment of the last played title among the app's choices. An open
    /// notes it at the one runner of the choices, which keeps the app's
    /// settings also in a case with stores of its own.
    private let lastPlayedStamp = UserChoiceCloudSync.shared.localStamps()?[AppStorageKeys.lastPlayedItemId]

    init(chapters: [ABSChapter]? = nil) throws {
        file = FileManager.default.temporaryDirectory.appendingPathComponent("title-host-\(UUID().uuidString).wav")
        try SilentAudio.wav(seconds: 60).write(to: file)
        self.chapters = chapters
    }

    /// Removes the file and puts the moment of the last played title back.
    /// Only that one: another suite may have noted a choice of its own.
    func remove() {
        try? FileManager.default.removeItem(at: file) // bearable, because the system clears its temporary folder
        let choices = UserChoiceCloudSync.shared
        guard var stamps = choices.localStamps() else { return }
        stamps[AppStorageKeys.lastPlayedItemId] = lastPlayedStamp
        choices._seedStampsForWitness(stamps)
    }

    func release(_ id: String) {
        holds.remove(id)
        waiting.removeValue(forKey: id)?.forEach { $0.resume() }
    }

    static func item(_ id: String) -> LibraryItem {
        LibraryItem(id: id, media: LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: nil), addedAt: nil)
    }

    /// A coordinator that opens, and advances to, every title of this host.
    func coordinator(notices: PlaybackNotices? = nil) -> PlayerCoordinator {
        let coordinator = CoordinatorRig.make(provider: self, notices: notices)
        coordinator.route = { _ in self }
        coordinator.known = { Self.item($0) }
        return coordinator
    }

    /// A player alone, with a title of this host loaded.
    func player(_ id: String) async throws -> PlayerViewModel {
        let model = PlayerViewModel(provider: self, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await fetchItemDetail(itemId: id))
        return model
    }

    var providerId: String { "title-host" }
    var keepsMarksOnDevice: Bool { true }
    var capabilities: ProviderCapabilities { [] }
    var streamAuthHeaders: [String: String] { [:] }
    var isAvailable: Bool { true }
    var accessUnknown: Bool { false }
    func fetchLibraries() async throws -> [ABSLibrary] { [] }
    func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
    func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
        asked.append(itemId)
        if holds.contains(itemId) {
            await withCheckedContinuation { waiting[itemId, default: []].append($0) }
        }
        if refuses.contains(itemId) { throw APIError.http(500, "refused") }
        if let count = parts[itemId] {
            let tracks = (0..<count).map {
                ABSAudioTrack(index: $0, startOffset: Double($0) * 60, duration: 60, contentUrl: "\(itemId)/\($0)", metadata: nil)
            }
            return LibraryItemDetail(id: itemId, media: LibraryItemMedia(metadata: nil, duration: Double(count) * 60, chapters: nil, tracks: tracks),
                                     userMediaProgress: nil)
        }
        let track = ABSAudioTrack(index: 0, startOffset: 0, duration: 60, contentUrl: itemId, metadata: nil)
        return LibraryItemDetail(id: itemId, media: LibraryItemMedia(metadata: nil, duration: 60, chapters: chapters, tracks: [track]),
                                 userMediaProgress: nil)
    }
    func coverURL(forItemId itemId: String) -> URL? { nil }
    func streamURL(forContentPath contentPath: String) -> URL? {
        if unnamed.contains(contentPath) { return nil }
        return gone.contains(contentPath) ? file.deletingLastPathComponent().appendingPathComponent("gone-\(UUID().uuidString).wav") : file
    }
    func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
    func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {
        written.append(currentTime)
    }
    func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
    func createBookmark(itemId: String, time: Double, title: String) async throws {}
    func deleteBookmark(itemId: String, time: Double) async throws {}
}
#endif
