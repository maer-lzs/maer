// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// An episode's handles as its feed carries them, for an episode the
/// podcast server holds. The server's own episode fields are not the feed's.
nonisolated struct ServerEpisodeHandle: Sendable, Equatable {
    var guid: String?
    var enclosure: String?
}

/// One episode as a feed names it, or as the server holds it with the
/// handles of its feed. An empty handle is none.
nonisolated struct FeedEntry: Sendable, Equatable {
    var title: String
    var guid: String?
    var enclosure: String?
    var publishedAt: Double

    init(title: String, guid: String?, enclosure: String?, publishedAt: Double) {
        self.title = title
        self.guid = guid.flatMap { $0.isEmpty ? nil : $0 }
        self.enclosure = enclosure.flatMap { $0.isEmpty ? nil : $0 }
        self.publishedAt = publishedAt
    }
}

/// Which episodes of a feed the server holds. One equal handle is enough,
/// the guid or the file: a feed may renew the other. A guid given twice
/// names no episode and counts as none. The title tells only where no
/// handle stands on both sides, since a show may give every episode the
/// same one; where only the files do and differ (an address made anew at
/// each read), the title together with the publication date.
nonisolated struct HeldFeedEntries {
    private struct Named: Hashable {
        var title: String
        /// Nil for an episode held without a file: its title alone tells.
        var publishedAt: Double?
    }

    private let doubledGuids: Set<String>
    private let doubledFiles: Set<String>
    private var guids: Set<String> = []
    private var files: Set<String> = []
    private var titlesWithGuid: Set<Named> = []
    private var titlesWithoutGuid: Set<Named> = []

    init(held: [FeedEntry], feed: [FeedEntry]) {
        doubledGuids = Self.doubled(held.compactMap(\.guid)).union(Self.doubled(feed.compactMap(\.guid)))
        doubledFiles = Self.doubled(held.compactMap(\.enclosure).map(ForeignStateMatcher.normalizeEnclosure))
            .union(Self.doubled(feed.compactMap(\.enclosure).map(ForeignStateMatcher.normalizeEnclosure)))
        for entry in held {
            let guid = self.guid(of: entry), file = self.file(of: entry)
            if let guid { guids.insert(guid) }
            if let file { files.insert(file) }
            let named = Named(title: entry.title, publishedAt: file == nil ? nil : entry.publishedAt)
            if guid == nil { titlesWithoutGuid.insert(named) } else { titlesWithGuid.insert(named) }
        }
    }

    func contains(_ entry: FeedEntry) -> Bool {
        let guid = self.guid(of: entry), file = self.file(of: entry)
        if let guid, guids.contains(guid) { return true }
        if let file, files.contains(file) { return true }
        let names = [Named(title: entry.title, publishedAt: nil)]
            + (entry.publishedAt > 0 ? [Named(title: entry.title, publishedAt: entry.publishedAt)] : [])
        return names.contains { titlesWithoutGuid.contains($0) || (guid == nil && titlesWithGuid.contains($0)) }
    }

    /// The entry's guid, nil where it names more than one episode.
    func guid(of entry: FeedEntry) -> String? {
        entry.guid.flatMap { doubledGuids.contains($0) ? nil : $0 }
    }

    /// The file without scheme and query, as the import compares it. Two
    /// episodes whose addresses differ only there keep them whole.
    private func file(of entry: FeedEntry) -> String? {
        entry.enclosure.map {
            let file = ForeignStateMatcher.normalizeEnclosure($0)
            return doubledFiles.contains(file) ? $0 : file
        }
    }

    private static func doubled(_ handles: [String]) -> Set<String> {
        var seen: Set<String> = []
        return Set(handles.filter { !seen.insert($0).inserted })
    }
}

/// A foreign import onto the podcast server: the server's progress is
/// judged by the same conflict rule as a local entry, and what the rule
/// adopts goes to the server the way the history push sends it.
nonisolated enum ForeignServerProgress {
    /// Whether the history push sends a local entry: newer than the server's,
    /// and `fresh`: the server's progress was read just before.
    /// Before, a push over a failed read compared with the stand held from
    /// before and wrote over a newer one on the server.
    static func mayPush(localTs: Double, serverTs: Double, fresh: Bool) -> Bool {
        fresh && localTs > serverTs
    }

    /// The ladder's targets: one per server episode whose feed handles are
    /// known. Only guid and enclosure; the titles are the server's.
    static func targets(shows: [PodcastShow], handles: [String: ServerEpisodeHandle],
                        feedKeyOf: (String) -> String) -> [ForeignMatchTarget] {
        var targets: [ForeignMatchTarget] = []
        for show in shows where !show.feedURL.isEmpty {
            let feedKey = feedKeyOf(show.feedURL)
            for episode in show.episodes {
                guard let handle = handles[episode.guid] else { continue }
                targets.append(ForeignMatchTarget(id: episode.guid, rawGUID: handle.guid,
                                                  enclosureURL: handle.enclosure ?? "", link: nil,
                                                  title: episode.title, feedKey: feedKey))
            }
        }
        return targets
    }

    /// The server's progress as a listening-store entry `[position, momentMs]`.
    /// A finished episode without a duration takes the played sentinel,
    /// as everywhere else.
    static func entry(_ progress: BookProgress, duration: Double) -> [Double] {
        let position: Double
        if progress.isFinished {
            position = duration > 0 ? duration : ProgressMark.playedSentinel
        } else {
            position = progress.currentTime ?? progress.fraction * max(duration, 0)
        }
        return [position, progress.lastUpdate]
    }

    /// What goes to the server for an adopted entry: its position, and
    /// finished at the true end (the sentinel included), as the history
    /// push sends it.
    static func write(_ entry: [Double], duration: Double) -> (time: Double, finished: Bool) {
        (entry.first ?? 0, ProgressMark.reachedEnd(stored: entry, currentDuration: duration))
    }
}
