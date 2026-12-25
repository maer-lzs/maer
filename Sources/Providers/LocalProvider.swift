// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Second AudioProvider: imported local files (no server). Proves the provider
/// abstraction with a source that knows neither login, network nor server-side
/// progress. Progress runs purely locally via the existing `localPosition`
/// mechanism.
@MainActor
final class LocalProvider: AudioProvider {
    static let shared: LocalProvider = {
        let provider = LocalProvider()
        Task { @MainActor in await provider.library.settleAll(defaults: provider.stands) }
        return provider
    }()
    let library: LocalLibrary
    /// Where the stands of the titles are read.
    private let stands: UserDefaults
    /// The player a removed title ends in.
    private let player: () -> PlayerCoordinator
    /// Tells the shelves that the titles changed.
    private let titlesChanged: () -> Void

    init(library: LocalLibrary = .shared, stands: UserDefaults = .standard,
         player: @escaping () -> PlayerCoordinator = { AppSession.shared.playerCoordinator },
         titlesChanged: @escaping () -> Void = { AppSession.shared.notifySourcesChanged() }) {
        self.library = library
        self.stands = stands
        self.player = player
        self.titlesChanged = titlesChanged
    }

    /// Imports the files as one title (`LocalLibrary.importFiles`); the
    /// shelf hears of it.
    func importFiles(_ urls: [URL]) async -> Int {
        let left = await library.importFiles(urls)
        titlesChanged()
        return left
    }

    /// Removes an imported title. A player on it closes first: it would go
    /// on over files that are gone and write the stand of the title anew.
    func remove(itemId: String) {
        player().endPlayback(ownedBy: { $0 == itemId }, caller: "its title was removed")
        library.delete(id: itemId)
        titlesChanged()
    }

    /// The titles are what this source serves: an import or a removal mixes
    /// the shelf anew.
    func servingSignature(for type: MediaType) -> String {
        type == .audiobooks ? library.entries.map(\.id).sorted().joined(separator: "|") : ""
    }

    var providerId: String { "local" }
    /// Like the RSS source, availability is CONTENT-driven. The local
    /// source only surfaces the audiobooks tab once files were imported (a
    /// serverless podcasts-first start is not greeted by an empty book tab).
    /// TF bib-toggles: gated by the audiobooks TAB master only. Local downloads
    /// have no server source to toggle and no calls to gate, but the whole-type
    /// switch still hides them (downloads stay playable via search/queue).
    var isAvailable: Bool { AppStorageKeys.audiobooksTabEnabledValue && !library.libraryItems().isEmpty }
    /// No capabilities: no server sync, no server bookmarks, no remote search,
    /// no password login.
    var keepsMarksOnDevice: Bool { true }
    func serverPlace(itemId: String) -> ServerPlace { .notKept }
    var capabilities: ProviderCapabilities { [.alwaysLocal] }
    var streamAuthHeaders: [String: String] { [:] }

    func fetchLibraries() async throws -> [ABSLibrary] {
        [ABSLibrary(id: "local", name: String(localized: "Local Files"))]
    }

    func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] {
        library.libraryItems()
    }

    func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
        // A book imported without the lengths of its files gets them, and
        // its stand moves with them, before anything plays it.
        await library.settle(id: itemId, defaults: stands)
        guard let detail = library.itemDetail(id: itemId) else {
            throw ItemNotHere.fileGone
        }
        return detail
    }

    func coverURL(forItemId itemId: String) -> URL? {
        library.coverURL(forItemId: itemId)
    }

    func streamURL(forContentPath contentPath: String) -> URL? {
        library.fileURL(forContentPath: contentPath)
    }

    /// Progress comes purely locally from `localPosition`, through the one
    /// rule of every source whose continue lives on the device
    /// (`BookmarkProgressMath.progress(fromStand:duration:)`). The provider
    /// is the ONLY interface to the outside, the core never reads it itself.
    func fetchAllProgress() async throws -> [String: BookProgress] {
        // Snapshot the item list on the actor, then read the per-item
        // defaults OFF the main actor (UserDefaults is thread-safe). A large
        // local library must not stall the main thread with n plist reads.
        let inputs: [(id: String, duration: Double)] = library.libraryItems().compactMap {
            guard let duration = $0.media?.duration, duration > 0 else { return nil }
            return ($0.id, duration)
        }
        // unsafe because the SDK says `UserDefaults` is thread-safe (its
        // header), and only the missing `Sendable` mark keeps it here.
        nonisolated(unsafe) let stands = stands
        // detached because reading durations is disk work off the MainActor
        return await Task.detached(priority: .userInitiated) {
            var map: [String: BookProgress] = [:]
            for (id, duration) in inputs {
                let stored = ListeningStore.backup(id, in: stands)
                if let progress = BookmarkProgressMath.progress(fromStand: stored, duration: duration) {
                    map[id] = progress
                }
            }
            return map
        }.value
    }

    /// Deliberate no-op: there is no server to push progress to. Positions are
    /// written by the player through the `localPosition` mechanism (the same
    /// store `fetchAllProgress` reads). Writing here too would duplicate the
    /// write path for the same key.
    // Deliberately empty: local progress persists through the player
    // path (PlayerViewModel's local-position save), not through the provider.
    // A second write here would race that one truth. Not a stub.
    func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}

    // No server bookmarks (capability missing. Never called).
    func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
    func createBookmark(itemId: String, time: Double, title: String) async throws {}
    func deleteBookmark(itemId: String, time: Double) async throws {}
}
