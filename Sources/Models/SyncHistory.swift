// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// One persisted sync run. The settings' "Sync History" list renders
/// these. Modeled future-proof: entries carry a stable id and a device id so a
/// later stage can merge histories across devices (iCloud; Android via an
/// alternative store). Deliberately NOT built now.
nonisolated struct SyncHistoryEntry: Codable, Identifiable, Equatable, Sendable {
    enum Service: String, Codable, Sendable, CaseIterable {
        case gpodder
        case absProgress
        case iCloud
        /// The music library refresh is a visible sync operation too.
        case music
        /// The pot on the Mär sync service, when the person set one up.
        /// A rollback to an older build on the same device reads this
        /// history and cannot decode this case; the ring is one row per
        /// entry, so that build skips the entry and keeps the rest.
        case maerSync
        /// This device's listening statistics, when their rows cannot be
        /// read and a write is held: local, no service. An older build
        /// skips the entry like `maerSync`.
        case statistics

        /// The place in the history's "last checked" header, nil for a
        /// service that reports no clean run there. Every service whose
        /// clean run leaves a stamp stands in the header; a new case has to
        /// answer here. `statistics` writes held writes only (its entry
        /// stamps all the same, as every `append` does), so a stamp of it
        /// says no clean run and stays out.
        var checkedRank: Int? {
            switch self {
            case .absProgress: return 0
            case .music: return 1
            case .gpodder: return 2
            case .iCloud: return 3
            case .maerSync: return 4
            case .statistics: return nil
            }
        }

        /// The header's services, in their order.
        static var checkedOrder: [Service] {
            allCases.compactMap { service in service.checkedRank.map { (service, $0) } }
                .sorted { $0.1 < $1.1 }.map(\.0)
        }
    }

    enum Direction: String, Codable {
        case up, down, both
    }

    /// Result counters in DISPLAY ORDER ("2 subscriptions up, 1,299 positions
    /// up"). An ordered array, not a dictionary, so the line is stable.
    struct Counter: Codable, Equatable, Sendable {
        enum Key: String, Codable {
            case subscriptionsUp, subscriptionsDown, positionsUp, positionsDown
            case albumsUpdated, songsUpdated
            /// Subscriptions REMOVED by a sync (possible data-loss trail): local
            /// unsubscribe vs. dropped from the server. Small "plausible" removes
            /// used to be applied silently. Now they always land in the history.
            case subscriptionsRemovedLocally, subscriptionsRemovedFromServer
            /// Feeds that arrived over iCloud but need a sign-in on this
            /// device before they can be followed.
            case subscriptionsNeedingSignIn
            /// Feeds that arrived over iCloud and failed here for another
            /// reason (gone, timeout, unreachable, unreadable).
            case subscriptionsNotFollowed
        }
        let key: Key
        let value: Int
    }

    let id: UUID
    let deviceId: String
    let startedAt: Date
    let duration: TimeInterval
    let service: Service
    let direction: Direction
    let counters: [Counter]
    /// Error in clear text. Nil for a clean run.
    let error: String?
    /// A tripped guard (mass-delete veto) becomes a PERMANENT marked
    /// entry instead of a transient warning.
    let guardNote: String?
    /// The exact feeds a sync removed (local unsubscribe or server drop), as
    /// human-readable "title — url" lines, so a suspected subscription loss can
    /// be inspected after the fact. Optional: old entries decode as nil.
    let removedFeeds: [String]?
    /// The name of the source a run reached, where the service alone does
    /// not say it. Optional: old entries decode as nil.
    var source: String? = nil
}

/// Pure, testable entry creation + the ring-buffer trim.
nonisolated enum SyncHistory {
    /// The history keeps the last N runs.
    static let ringLimit = 50

    /// A stored line of a removed feed as it may be read: an address in it,
    /// on either side of the separator (` · `, or the long dash of the form
    /// before July 2026) or as the whole line, goes through
    /// `PodcastIdentity.shownFeedAddress`; a title stays.
    static func redactedFeedLine(_ line: String) -> String {
        for separator in [" · ", " \u{2014} "] {
            guard let range = line.range(of: separator) else { continue }
            return shownIfAddress(String(line[..<range.lowerBound])) + separator
                + shownIfAddress(String(line[range.upperBound...]))
        }
        return shownIfAddress(line)
    }

    /// The name a pass of the progress queue stands under in the history,
    /// for the key of the server it reached: Audiobookshelf for its books
    /// and podcasts, a music server by the name it reported, else its
    /// product. Nil for every key behind which no server stands (titles of
    /// this device, feeds, catalogs, radio): such a pass reached no one,
    /// and it has no line.
    static func progressSourceName(key: String, musicName: String?) -> String? {
        switch key {
        case "abs", "abspod": return "Audiobookshelf"
        case "jf": return musicName ?? MusicSourceName.name(providerId: "jf", reportedType: nil)
        case "sub": return musicName ?? MusicSourceName.name(providerId: "sub", reportedType: nil)
        default: return nil
        }
    }

    /// What an entry is headed with: the source its run reached, where the
    /// service alone does not say it, else the service.
    static func heading(of entry: SyncHistoryEntry, service label: String) -> String {
        entry.source ?? label
    }

    private static func shownIfAddress(_ part: String) -> String {
        part.contains("://") ? PodcastIdentity.shownFeedAddress(part) : part
    }

    /// Build an entry; `id`/`startedAt` injectable for tests. The lines of
    /// the removed feeds are masked here, for every caller: a show without a
    /// title is named by its address, and that can carry its access.
    static func entry(
        service: SyncHistoryEntry.Service,
        direction: SyncHistoryEntry.Direction,
        counters: [SyncHistoryEntry.Counter],
        duration: TimeInterval,
        error: String? = nil,
        guardNote: String? = nil,
        removedFeeds: [String]? = nil,
        source: String? = nil,
        deviceId: String,
        id: UUID = UUID(),
        startedAt: Date = Date()
    ) -> SyncHistoryEntry {
        SyncHistoryEntry(
            id: id, deviceId: deviceId, startedAt: startedAt,
            duration: max(0, duration), service: service, direction: direction,
            counters: counters.filter { $0.value != 0 },
            error: error, guardNote: guardNote,
            removedFeeds: (removedFeeds?.isEmpty ?? true) ? nil : removedFeeds?.map(redactedFeedLine),
            source: source)
    }

    /// Ring buffer: newest first, capped at `limit`.
    static func trimmed(_ entries: [SyncHistoryEntry], limit: Int = ringLimit) -> [SyncHistoryEntry] {
        Array(entries.sorted { $0.startedAt > $1.startedAt }.prefix(limit))
    }
}

extension SyncHistoryEntry {
    /// Read as stored, the lines of removed feeds masked
    /// (`SyncHistory.redactedFeedLine`): a history written before keeps no
    /// address with its access in memory or on the page.
    nonisolated init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try values.decode(UUID.self, forKey: .id),
                  deviceId: try values.decode(String.self, forKey: .deviceId),
                  startedAt: try values.decode(Date.self, forKey: .startedAt),
                  duration: try values.decode(TimeInterval.self, forKey: .duration),
                  service: try values.decode(Service.self, forKey: .service),
                  direction: try values.decode(Direction.self, forKey: .direction),
                  counters: try values.decode([Counter].self, forKey: .counters),
                  error: try values.decodeIfPresent(String.self, forKey: .error),
                  guardNote: try values.decodeIfPresent(String.self, forKey: .guardNote),
                  removedFeeds: try values.decodeIfPresent([String].self, forKey: .removedFeeds)?
                      .map(SyncHistory.redactedFeedLine),
                  source: try values.decodeIfPresent(String.self, forKey: .source))
    }
}

/// The lines of removed feeds of a stored row as they stand, read past the
/// masking of `SyncHistoryEntry`: the store finds the rows a build before
/// wrote unmasked and writes them again.
nonisolated struct SyncHistoryStoredLines: Codable, Equatable, Sendable {
    let removedFeeds: [String]?

    /// Whether masking changes a line of this row.
    var needsMasking: Bool {
        (removedFeeds ?? []).contains { SyncHistory.redactedFeedLine($0) != $0 }
    }
}
