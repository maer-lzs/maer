// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The books the secondary audiobook sources put on the shelf in one round
/// (local files, a Subsonic or Jellyfin source set to audiobooks). A source
/// whose list could not be fetched keeps its entries of the round before,
/// books AND bars, whatever its progress answers (stands of this device
/// alone would replace the bars of the books it kept); a source whose
/// progress could not be fetched keeps the bars it had and takes the stands
/// this device kept of it (`ProgressUnread`): a failure is no answer, so it
/// empties nothing. A list that
/// comes back empty is an answer, and it empties that source.
nonisolated enum SecondaryShelf {
    /// One source of the round: its key (the owner of its item ids) and its
    /// two fetches.
    struct Source: Sendable {
        let key: String
        let items: @Sendable () async throws -> [LibraryItem]
        let progress: @Sendable () async throws -> [String: BookProgress]
    }

    /// The entries of this round. `owners` names the source of each entry
    /// of `previous`, so the books of a source that failed are found there.
    /// The sources are asked at once and their entries joined in their
    /// order: asked one after the other, an unreachable source held the
    /// shown library up to its time limit.
    static func entries(of sources: [Source], previous: [LibraryEntry],
                        owners: [String: String]) async -> [LibraryEntry] {
        var known: [String: BookProgress] = [:]
        for entry in previous { if let progress = entry.progress { known[entry.id] = progress } }
        let progressKnown = known
        let parts = await withTaskGroup(of: (Int, [LibraryEntry]).self) { group in
            for (index, source) in sources.enumerated() {
                let kept = previous.filter { owners[$0.id] == source.key }
                group.addTask { (index, await entries(of: source, known: progressKnown, kept: kept)) }
            }
            var collected: [(Int, [LibraryEntry])] = []
            for await part in group { collected.append(part) }
            return collected
        }
        return parts.sorted { $0.0 < $1.0 }.flatMap(\.1)
    }

    /// One source's entries; on a failed fetch the entries it held before.
    private static func entries(of source: Source, known: [String: BookProgress],
                                kept: [LibraryEntry]) async -> [LibraryEntry] {
        let items: [LibraryItem]
        do {
            items = try await source.items()
        } catch {
            Logger.library.error("LIBRARY secondary items failed source=\(source.key, privacy: .public) kept=\(kept.count): \(FailureReason.of(error), privacy: .public)")
            return kept
        }
        let progress: [String: BookProgress]
        do {
            progress = try await source.progress()
        } catch {
            Logger.library.error("LIBRARY secondary progress failed, last known kept: \(FailureReason.of(error), privacy: .public)")
            progress = ProgressAnswer.after(error, known: known)
        }
        return items.map { LibraryEntry(item: $0, progress: progress[$0.id]) }
    }
}
