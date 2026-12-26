// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// Podcast source via RSS/Atom feeds. Episodes are mapped to `LibraryItem` (one
/// track = the enclosure URL) so player, downloads, sleep timer, widget and
/// CarPlay use them unchanged. Same pattern as `LocalProvider`: the core knows
/// neither the feed store nor `rss:` ids (except the router in AppSession).
@MainActor
final class RSSProvider: AudioProvider {
    static let shared = RSSProvider()
    private let subs = PodcastSubscriptions.shared
    private let chapterShelf = FeedChapterShelf()

    private init() {}

    var providerId: String { "rss" }
    var mediaTypes: Set<MediaType> { [.podcasts] }
    /// Only show the podcast tab once at least one feed is subscribed AND the
    /// RSS source is effectively active (podcast tab ∧ RSS on).
    var isAvailable: Bool { AppStorageKeys.rssActive && subs.hasSubscriptions }
    /// Episodes can be downloaded for offline; no server sync, no server
    /// bookmarks.
    var keepsMarksOnDevice: Bool { true }
    func serverPlace(itemId: String) -> ServerPlace { .notKept }
    var capabilities: ProviderCapabilities { [.downloadable] }
    var streamAuthHeaders: [String: String] { [:] }
    /// Whether the sign-in of the item's feed can be read now: nil while it
    /// cannot, empty otherwise. Never the sign-in itself: without an
    /// address nobody can say where it would travel.
    func streamAuthHeaders(forItemId itemId: String) -> [String: String]? {
        PodcastFeedAuth.streamHeaders(forItemId: itemId) == nil ? nil : [:]
    }

    /// Private/premium feeds: per-feed Basic auth (from the `feedKey` of the
    /// item id), only for an address on the feed's own host and never from
    /// https down to http; nil while the sign-in such an address needs
    /// cannot be read now.
    func streamAuthHeaders(forItemId itemId: String, to url: URL) -> [String: String]? {
        PodcastFeedAuth.streamHeaders(forItemId: itemId, feed: feedAddress(ofItemId: itemId), to: url)
    }

    /// The address of the feed an `rss:<feedKey>:<guid>` item belongs to.
    private func feedAddress(ofItemId itemId: String) -> URL? {
        let parts = itemId.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count >= 2, parts[0] == "rss" else { return nil }
        let key = String(parts[1])
        let held = subs.shows.first { PodcastIdentity.feedKey($0.feedURL) == key }?.feedURL
            ?? subs.feedURL(forEpisodeId: itemId)
            ?? (parts.count == 3 ? subs.feedURL(forEpisodeId: String(parts[2])) : nil)
        return held.flatMap { URL(string: $0) }
    }

    func fetchLibraries() async throws -> [ABSLibrary] {
        [ABSLibrary(id: "podcasts", name: String(localized: "Podcasts"))]
    }

    func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] {
        subs.allEpisodes().map { podcastLibraryItem(show: $0.show, episode: $0.episode) }
    }

    func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
        // The subscription stock first. It is the one truth for what we own.
        // Then the session store of browsed shows: an episode listed in a feed
        // is playable whether it is subscribed or not. A miss is this
        // lookup's finding, never the source's, so it is no status code.
        if let found = subs.episode(guid: itemId)
            ?? BrowsedEpisodes.shared.episode(guid: itemId) {
            return await detail(show: found.show, episode: found.episode)
        }
        // After a restart the session store is empty; the row written down for
        // a listened episode then carries the resolution, so its position
        // yields a tile with a name instead of an orphan.
        if let kept = BrowsedEpisodes.shared.listened(guid: itemId) {
            return LibraryItemDetail(id: itemId, media: kept.libraryMedia, userMediaProgress: nil)
        }
        // Said here, where the three stores were asked; the caller's line
        // adds who asked.
        let show = PlayerCoordinator.showId(forEpisodeId: itemId) ?? "-"
        Logger.rss.notice("RSS episode not here reason=notInStock show=\(show, privacy: .private(mask: .hash))")
        throw ItemNotHere.episodeNotLoadedHere
    }

    private func detail(show: PodcastShow, episode: PodcastEpisode) async -> LibraryItemDetail {
        // A subscribed episode carries no shownotes in memory; they are
        // read here, when the episode is opened. A browsed one carries its own.
        var episode = episode
        if episode.description == nil { episode.description = await subs.notes(guid: episode.guid) }
        let found = (show: show, episode: episode)
        let item = podcastLibraryItem(show: found.show, episode: found.episode)
        var media = item.media ?? emptyMedia
        // Lazily load Podcasting 2.0 chapters (only when opening the episode).
        if let raw = found.episode.chaptersURL, let url = URL(string: raw),
           let chapters = await Self.loadChapters(url: url, duration: found.episode.duration, shelf: chapterShelf) {
            media = LibraryItemMedia(metadata: media.metadata, duration: media.duration,
                                     chapters: chapters, tracks: media.tracks)
        }
        return LibraryItemDetail(id: item.id, media: media, userMediaProgress: nil)
    }

    // MARK: - Chapters (Podcasting 2.0)

    nonisolated private struct PC20ChapterList: Decodable { let chapters: [PC20Chapter] }
    nonisolated private struct PC20Chapter: Decodable { let startTime: Double; let title: String? }

    /// Load chapter JSON and map it to `[ABSChapter]` (end = next start, episode
    /// duration for the last). Nil when it fails or when `budget` runs out:
    /// the episode waits for its chapters no longer than a surface waits for
    /// one source, and plays without. What the address answered, in time or
    /// late, stands on `shelf` for the session, and a failure is held back
    /// there, so the wait is paid once. The size is bounded as for a
    /// transcript, and only a web address is asked, never a file of the
    /// device the feed names.
    static func loadChapters(url: URL, duration: Double, shelf: FeedChapterShelf = FeedChapterShelf(),
                             budget: Double = SourceBudget.seconds,
                             read: @escaping FeedSideFile.Read = FeedSideFile.overTheNetwork) async -> [ABSChapter]? {
        guard ["https", "http"].contains(url.scheme?.lowercased() ?? ""), !(url.host ?? "").isEmpty else { return nil }
        if let held = shelf.held(url, duration: duration) { return held.chapters }
        guard shelf.mayAsk(url) else { return nil }
        let answer: FeedChapterShelf.Answer? = await SourceBudget.value(default: nil, budget: budget, onLate: { late in
            if let late { await shelf.take(late, from: url, duration: duration) }
        }) {
            let body = await FeedSideFile.body(of: url, what: "chapters", read: read)
            if let chapters = body.data.flatMap({ Self.chapters(from: $0, duration: duration) }) { return .named(chapters) }
            return PodcastTranscript.remembers(status: body.status) ? .noChapters : .failed
        }
        guard let answer else { return nil }
        shelf.take(answer, from: url, duration: duration)
        return answer.chapters
    }

    /// The chapters of a chapter JSON, pure. A mark that is no length
    /// (huge, negative, non-finite) is left out, so it never reaches a
    /// conversion to whole seconds.
    nonisolated static func chapters(from data: Data, duration: Double) -> [ABSChapter]? {
        let list: PC20ChapterList
        do {
            list = try JSONDecoder().decode(PC20ChapterList.self, from: data)
        } catch {
            Logger.rss.notice("RSS chapters do not read, the episode plays without: \(FailureReason.of(error), privacy: .public)")
            return nil
        }
        let marks = list.chapters.filter { PodcastDuration.known($0.startTime) == $0.startTime }
        guard !marks.isEmpty else { return nil }
        let sorted = marks.sorted { $0.startTime < $1.startTime }
        return sorted.enumerated().map { i, c in
            let end = i + 1 < sorted.count ? sorted[i + 1].startTime
                : (duration > 0 ? duration : c.startTime)
            return ABSChapter(id: i, start: c.startTime, end: end,
                              title: c.title ?? String(localized: "Chapter \(i + 1)"))
        }
    }

    func coverURL(forItemId itemId: String) -> URL? {
        // The browsed (not-yet-subscribed) episodes answer too: this was
        // the ONE reader of the pair that still asked only the
        // subscriptions, so the preview show page rendered every episode
        // without its own image although the feed carries one per episode.
        guard let found = subs.episode(guid: itemId)
            ?? BrowsedEpisodes.shared.episode(guid: itemId) else { return nil }
        let raw = PodcastCover.source(episodeImage: found.episode.imageURL, showArtwork: found.show.artworkURL)
        return raw.flatMap { URL(string: $0) }
    }

    func streamURL(forContentPath contentPath: String) -> URL? {
        // For podcasts the contentPath is already the full audio URL.
        URL(string: contentPath)
    }

    // Progress purely local (no server). Like LocalProvider.
    func fetchAllProgress() async throws -> [String: BookProgress] {
        var map: [String: BookProgress] = [:]
        for (show, episode) in subs.allEpisodes() {
            let item = podcastLibraryItem(show: show, episode: episode)
            map[item.id] = BookmarkProgressMath.progress(fromStand: ListeningStore.backup(item.id),
                                                         duration: item.media?.duration)
        }
        return map
    }

    func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
    func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
    func createBookmark(itemId: String, time: Double, title: String) async throws {}
    func deleteBookmark(itemId: String, time: Double) async throws {}

    // MARK: - For the podcast view (synchronous)

    /// Single episode as a LibraryItem via the guid index (O(1)). For
    /// resume/restore, instead of building all episodes.
    ///
    /// The same three-step chain as `fetchItemDetail`: subscription stock,
    /// then the session store of browsed shows, then the row written down for
    /// a listened episode. Without the last two a played episode of an
    /// unsubscribed show would carry a position but no name, and the continue
    /// row would render a nameless tile.
    func libraryItem(forEpisodeId id: String) -> LibraryItem? {
        if let found = subs.episode(guid: id) ?? BrowsedEpisodes.shared.episode(guid: id) {
            return podcastLibraryItem(show: found.show, episode: found.episode)
        }
        guard let kept = BrowsedEpisodes.shared.listened(guid: id) else { return nil }
        return LibraryItem(id: id, media: kept.libraryMedia, addedAt: nil)
    }

    /// Show for an episode (for the show badge and show linking).
    func show(forEpisodeId id: String) -> PodcastShow? {
        subs.episode(guid: id)?.show
    }

    // MARK: - Empty entry

    private var emptyMedia: LibraryItemMedia {
        LibraryItemMedia(metadata: nil, duration: 0, chapters: nil, tracks: nil)
    }
}
