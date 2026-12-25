// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog
import Combine
import AVFoundation
import UIKit

/// Persistent index of the imported local audio files. Each file (or an
/// imported folder with several files = one multi-file audiobook) becomes a
/// `LibraryItem` with a `local:` id. Files live in the app container under
/// `LocalAudio/<uuid>/`; metadata (title, author, duration, chapters, cover) is
/// extracted via AVAsset on import and stored in the index so the library loads
/// offline without re-parsing. The index is one row per item in
/// `local_library`.
@MainActor
final class LocalLibrary: ObservableObject {
    /// The end of a chapter that starts at `start` and lasts `duration`
    /// (a file's length, read from the file). Pure.
    /// A length that cannot be counted (`UsableDuration`) adds nothing, so
    /// the chapter ends where it starts; before, an endless file gave an
    /// endless chapter end.
    nonisolated static func chapterEnd(start: Double, duration: Double) -> Double {
        start + (UsableDuration.of(duration) ?? 0)
    }

    /// One chapter per file, one after the other: each file with its length.
    nonisolated static func chapters(ofFiles files: [(name: String, seconds: Double)]) -> [ABSChapter] {
        var chapters: [ABSChapter] = []
        var offset: Double = 0
        for (index, file) in files.enumerated() {
            chapters.append(ABSChapter(
                id: index,
                start: offset,
                end: Self.chapterEnd(start: offset, duration: file.seconds),
                title: URL(fileURLWithPath: file.name).deletingPathExtension().lastPathComponent
            ))
            offset = Self.chapterEnd(start: offset, duration: file.seconds)
        }
        return chapters
    }

    static let shared = LocalLibrary(
        database: MaerDatabase.shared,
        audioDir: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LocalAudio", isDirectory: true)
    )

    /// An imported item (persisted metadata + file list).
    // nonisolated: the rows encode and decode the index off the main actor.
    nonisolated struct Entry: Codable, Identifiable, Equatable, Sendable {
        var id: String                 // "local:<uuid>"
        var title: String
        var author: String?
        var duration: Double
        var addedAt: Double
        /// Track filenames relative to the item folder, in playback order.
        var trackFiles: [String]
        var chapters: [ABSChapter]
        /// true if a cover was extracted on import (cover.jpg).
        var hasCover: Bool
        /// The length of each file of `trackFiles`, in the same order: with
        /// them a time in the book names its file. Nil in a row that never
        /// had them and where a file did not say its length.
        var trackDurations: [Double]?
        /// The stand of this item that `settle` moves with the files, kept
        /// here until it is moved.
        var standMove: StandMove?
    }

    /// The stand of an entry before and after its files got their lengths
    /// and their order. A stand that still reads as before is moved once;
    /// any other one is newer or moved already, and stays.
    nonisolated struct StandMove: Codable, Equatable, Sendable {
        let before: [Double]
        let after: [Double]

        func applies(to held: [Double]?) -> Bool {
            guard let held, held.count >= 2, before.count >= 2 else { return false }
            return abs(held[0] - before[0]) < 0.01 && abs(held[1] - before[1]) < 1
        }
    }

    /// The order files are heard in: by name as a person counts, so
    /// "Chapter 2" comes before "Chapter 10".
    nonisolated static func playOrder(_ names: [String]) -> [String] {
        names.sorted { a, b in
            switch a.localizedStandardCompare(b) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: a < b
            }
        }
    }

    /// Where a stand of a book without file lengths lies once it has them.
    /// Without lengths every time fell into the LAST file, so the stand
    /// counts the seconds in it, and the same second of the same file is the
    /// new place. A time past that file's end was never heard in it: it is
    /// read as a time of the whole book in the old order. The end of the
    /// book, and beyond it the mark of a played title, stays.
    nonisolated static func movedStand(_ position: Double, from old: [String], to new: [String],
                                       durations: [Double]) -> Double {
        let lengths = Dictionary(zip(new, durations)) { first, _ in first }
        let total = durations.reduce(0, +)
        guard position > 0, position < total - 1, let last = old.last, let lastLength = lengths[last] else { return position }
        var file = last
        var within = position
        if position > lastLength + 1 {
            for name in old {
                file = name
                let length = lengths[name] ?? 0
                if within < length { break }
                within -= length
            }
        }
        let start = zip(new, durations).prefix { $0.0 != file }.reduce(0) { $0 + $1.1 }
        return start + min(within, lengths[file] ?? 0)
    }

    /// Newest first, the order the shelf shows and the import inserts.
    @Published private(set) var entries: [Entry] = []

    /// Where the import writes its copies.
    private let container: LocalContainerRoot
    /// Where every read and every removal asks; the container unless a
    /// witness hands in another.
    private let root: any LocalFileRoot
    private let keeper: RowKeeper<Entry>

    init(database: MaerDatabase, audioDir: URL, root: (any LocalFileRoot)? = nil) {
        self.container = LocalContainerRoot(audioDir: audioDir)
        self.root = root ?? container
        self.keeper = RowKeeper(database: database, table: .localLibrary, label: "LOCALLIB")
        if !FileManager.default.fileExists(atPath: audioDir.path) {
            try? FileManager.default.createDirectory(at: audioDir, withIntermediateDirectories: true)
        }
        load()
    }

    // MARK: - For the provider

    /// All entries as `LibraryItem` (for the library list).
    func libraryItems() -> [LibraryItem] {
        entries.map { entry in
            LibraryItem(
                id: entry.id,
                media: media(for: entry),
                addedAt: entry.addedAt
            )
        }
    }

    func itemDetail(id: String) -> LibraryItemDetail? {
        guard let entry = entries.first(where: { $0.id == id }) else { return nil }
        return LibraryItemDetail(id: entry.id, media: media(for: entry), userMediaProgress: nil)
    }

    /// Local file URL of a track from the stream path (contentUrl =
    /// "<uuid>/<filename>"), in the folder its entry's root names.
    func fileURL(forContentPath contentPath: String) -> URL? {
        guard let slash = contentPath.firstIndex(of: "/"),
              let folder = root.folder(forEntry: "local:\(contentPath[..<slash])") else { return nil }
        let url = folder.appendingPathComponent(String(contentPath[contentPath.index(after: slash)...]))
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func coverURL(forItemId itemId: String) -> URL? {
        guard let entry = entries.first(where: { $0.id == itemId }), entry.hasCover else { return nil }
        return root.folder(forEntry: entry.id)?.appendingPathComponent("cover.jpg")
    }

    private func media(for entry: Entry) -> LibraryItemMedia {
        let lengths = entry.trackDurations.flatMap { $0.count == entry.trackFiles.count ? $0 : nil }
        let tracks = entry.trackFiles.enumerated().map { index, file in
            ABSAudioTrack(
                index: index,
                startOffset: lengths.map { $0[..<index].reduce(0, +) },
                duration: lengths?[index],
                contentUrl: "\(uuid(entry))/\(file)",
                metadata: nil
            )
        }
        return LibraryItemMedia(
            metadata: LibraryItemMetadata(
                title: entry.title,
                authorName: entry.author,
                narratorName: nil,
                seriesName: nil,
                genres: nil,
                publishedYear: nil,
                description: nil
            ),
            duration: entry.duration,
            chapters: entry.chapters.isEmpty ? nil : entry.chapters,
            tracks: tracks
        )
    }

    private func uuid(_ entry: Entry) -> String {
        String(entry.id.dropFirst("local:".count))
    }

    // MARK: - Books imported without file lengths

    /// One attempt per entry and run: a book whose files were tried stays as
    /// it is while it may be playing, and the next start tries again.
    private var settling: [String: Task<Void, Never>] = [:]

    /// Gives an entry of several files the length of each file and their
    /// order, and moves its stand to the same second of the same file. A
    /// source asks before it hands out the detail, so no playback starts on
    /// the old numbers. Does nothing for an entry that has them.
    func settle(id: String, defaults: UserDefaults = AppStorageKeys.store) async {
        if let running = settling[id] { return await running.value }
        guard let entry = entries.first(where: { $0.id == id }), Self.needsSettling(entry) else { return }
        let task = Task { await self.takeLengths(of: entry, defaults: defaults) }
        settling[id] = task
        await task.value
    }

    /// The same for every entry, at the start.
    func settleAll(defaults: UserDefaults = AppStorageKeys.store) async {
        for entry in entries where Self.needsSettling(entry) { await settle(id: entry.id, defaults: defaults) }
    }

    private static func needsSettling(_ entry: Entry) -> Bool {
        entry.standMove != nil || (entry.trackFiles.count > 1 && entry.trackDurations == nil)
    }

    private func takeLengths(of entry: Entry, defaults: UserDefaults) async {
        guard entry.standMove == nil else { return moveStand(of: entry.id, defaults: defaults) }
        guard let dir = root.folder(forEntry: entry.id) else { return }
        // A stand that cannot be read now could not be moved with the files.
        guard !ListeningStore.readFailed(in: defaults) else { return }
        let files = Self.playOrder(entry.trackFiles)
        let meta = await Self.extractMetadata(dir: dir, files: files)
        guard let durations = meta.trackDurations else {
            Logger.library.error("LOCALLIB book stays without file lengths, a file did not say its own files=\(files.count)")
            return
        }
        // Asked again after the wait: the entry may be gone.
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        var move: StandMove?
        if let held = ListeningStore.backup(entry.id, in: defaults), held.count >= 2 {
            let moved = Self.movedStand(held[0], from: entry.trackFiles, to: files, durations: durations)
            // Only the place moves: the moment of listening is what it was.
            if moved != held[0] { move = StandMove(before: held, after: [moved] + held.dropFirst()) }
        }
        var settled = entries[index]
        settled.trackFiles = files
        settled.trackDurations = durations
        settled.duration = meta.duration
        settled.chapters = meta.chapters
        settled.standMove = move
        entries[index] = settled
        save(emptying: .refused)
        Logger.library.notice("LOCALLIB book got its file lengths files=\(files.count) reordered=\(files != entry.trackFiles) stand=\(move != nil)")
        guard move != nil else { return }
        // The row with the old and the new stand lies on the disk before
        // the stand moves: a run that ends in between moves it at the next
        // start, and never twice.
        await keeper.awaitPendingWrites()
        moveStand(of: entry.id, defaults: defaults)
    }

    /// Moves the stand an entry still names, once. A stock that did not
    /// read decides nothing: the entry keeps the note.
    private func moveStand(of id: String, defaults: UserDefaults) {
        guard let index = entries.firstIndex(where: { $0.id == id }), let move = entries[index].standMove else { return }
        var read = false
        ListeningStore.merge(id, epoch: nil, in: defaults) { held in
            read = true
            return move.applies(to: held) ? move.after : nil
        }
        guard read else {
            Logger.library.notice("LOCALLIB stand not moved yet, the stands did not read")
            return
        }
        entries[index].standMove = nil
        save(emptying: .refused)
    }

    // MARK: - Import

    /// Copies the chosen audio files into the container as ONE new entry
    /// (several files = one multi-file audiobook, in `playOrder`);
    /// metadata comes from the first file. Returns how many of
    /// them could NOT be taken over, so the page can say so; each failure
    /// also leaves a log line with its reason and the file's extension, never
    /// its name (a file name can be private).
    @discardableResult
    func importFiles(_ urls: [URL]) async -> Int {
        let chosen = urls.filter { Self.isAudioFile($0) }
        let places = Dictionary(Self.playOrder(chosen.map(\.lastPathComponent)).enumerated().map { ($0.element, $0.offset) }) { first, _ in first }
        let audioURLs = chosen.sorted { (places[$0.lastPathComponent] ?? 0) < (places[$1.lastPathComponent] ?? 0) }
        // The picker offers every audio type, the app plays the endings of
        // `isAudioFile`: the others count as left behind.
        let foreign = urls.filter { !Self.isAudioFile($0) }
        for url in foreign {
            let kind = url.pathExtension.lowercased()
            Logger.library.notice("LOCALLIB import leaves a file, its type is not played ext=\(kind, privacy: .public)")
        }
        guard !audioURLs.isEmpty else { return foreign.count }

        let uuid = UUID().uuidString
        // An import is a copy, so it always writes into the container.
        let dir = container.folder(forUUID: uuid)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var trackFiles: [String] = []
        var failed = foreign.count
        for url in audioURLs {
            let needsStop = url.startAccessingSecurityScopedResource()
            defer { if needsStop { url.stopAccessingSecurityScopedResource() } }
            let name = Self.freeName(url.lastPathComponent, taken: trackFiles)
            let dest = dir.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: dest)
            do {
                try FileManager.default.copyItem(at: url, to: dest)
                trackFiles.append(name)
            } catch {
                failed += 1
                // The extension only: a file name can be private.
                let kind = url.pathExtension.lowercased()
                Logger.library.error("LOCALLIB import copy failed reason=\(FailureReason.of(error), privacy: .public) ext=\(kind, privacy: .public)")
            }
        }
        guard !trackFiles.isEmpty else {
            // Nothing arrived: no entry, and no empty folder left behind.
            try? FileManager.default.removeItem(at: dir)
            return failed
        }

        let meta = await Self.extractMetadata(dir: dir, files: trackFiles)
        // Extract the cover (from the first track).
        var hasCover = false
        if let artwork = meta.artwork {
            let coverURL = dir.appendingPathComponent("cover.jpg")
            if (try? artwork.write(to: coverURL, options: .atomic)) != nil { hasCover = true }
        }

        let entry = Entry(
            id: "local:\(uuid)",
            title: meta.title ?? audioURLs[0].deletingPathExtension().lastPathComponent,
            author: meta.author,
            duration: meta.duration,
            addedAt: Date().timeIntervalSince1970 * 1000,
            trackFiles: trackFiles,
            chapters: meta.chapters,
            hasCover: hasCover,
            trackDurations: meta.trackDurations
        )
        entries.insert(entry, at: 0)
        save(emptying: .refused)
        return failed
    }

    func delete(id: String) {
        guard let entry = entries.first(where: { $0.id == id }) else { return }
        root.removeFiles(ofEntry: entry.id)
        entries.removeAll { $0.id == id }
        save(emptying: .allowed)
        // The ONE legitimate removal: the user deleted the item itself, so
        // its state has nothing left to belong to. Every other path replaces
        // instead of removing.
        ListeningStore.forgetUserDeleted(id)
        AppStorageKeys.remove(AppStorageKeys.playbackRate(id))
    }

    /// `name`, or the next free one ("01 2.mp3") when a file of another
    /// folder already took it: every chosen file keeps its place.
    private static func freeName(_ name: String, taken: [String]) -> String {
        let held = Set(taken.map { $0.lowercased() })
        let file = name as NSString
        var free = name
        var number = 2
        while held.contains(free.lowercased()) {
            free = "\(file.deletingPathExtension) \(number).\(file.pathExtension)"
            number += 1
        }
        return free
    }

    private static func isAudioFile(_ url: URL) -> Bool {
        ["mp3", "m4a", "m4b", "aac", "flac", "wav", "aiff", "aif", "ogg", "opus", "caf"]
            .contains(url.pathExtension.lowercased())
    }

    // MARK: - Metadata

    private struct ExtractedMetadata {
        var title: String?
        var author: String?
        var duration: Double
        var chapters: [ABSChapter]
        var artwork: Data?
        /// The length of each file; nil when one did not say its own.
        var trackDurations: [Double]?
    }

    // `@concurrent`: force off the caller's executor. Under the project's default
    // MainActor isolation a plain `nonisolated async` would run the AVAsset load
    // orchestration on the calling MainActor; @concurrent keeps it off-main.
    @concurrent private nonisolated static func extractMetadata(dir: URL, files: [String]) async -> ExtractedMetadata {
        var totalDuration: Double = 0
        var title: String?
        var author: String?
        var artwork: Data?
        var chapters: [ABSChapter] = []
        var lengths: [Double] = []

        for (index, file) in files.enumerated() {
            let asset = AVURLAsset(url: dir.appendingPathComponent(file))
            let start = totalDuration
            if let duration = try? await asset.load(.duration) {
                totalDuration += duration.seconds.isFinite ? duration.seconds : 0
                if let length = UsableDuration.of(duration.seconds) { lengths.append(length) }
            }
            // Metadata only from the first file.
            if index == 0, let items = try? await asset.load(.commonMetadata) {
                for item in items {
                    if item.commonKey == .commonKeyTitle, let v = try? await item.load(.stringValue) { title = v }
                    if item.commonKey == .commonKeyArtist, let v = try? await item.load(.stringValue) { author = v }
                    if item.commonKey == .commonKeyArtwork, let v = try? await item.load(.dataValue) { artwork = v }
                }
            }
            // Embedded chapters per file (lift times to the overall position).
            if let groups = try? await asset.loadChapterMetadataGroups(
                bestMatchingPreferredLanguages: Locale.preferredLanguages
            ) {
                for group in groups {
                    let time = group.timeRange.start.seconds
                    var chapterTitle = ""
                    if let titleItem = group.items.first(where: { $0.commonKey == .commonKeyTitle }),
                       let v = try? await titleItem.load(.stringValue) { chapterTitle = v }
                    chapters.append(ABSChapter(
                        id: chapters.count,
                        start: start + (time.isFinite ? time : 0),
                        end: start + (group.timeRange.end.seconds.isFinite ? group.timeRange.end.seconds : 0),
                        title: chapterTitle.isEmpty ? String(localized: "Chapter \(chapters.count + 1)") : chapterTitle
                    ))
                }
            }
        }

        // Multi-file without embedded chapters: each file = one chapter.
        if chapters.isEmpty && files.count > 1 {
            var lengths: [(name: String, seconds: Double)] = []
            for file in files {
                let asset = AVURLAsset(url: dir.appendingPathComponent(file))
                lengths.append((file, (try? await asset.load(.duration))?.seconds ?? 0))
            }
            chapters = Self.chapters(ofFiles: lengths)
        }

        return ExtractedMetadata(title: title, author: author, duration: totalDuration, chapters: chapters, artwork: artwork,
                                 trackDurations: lengths.count == files.count ? lengths : nil)
    }

    // MARK: - Rows

    /// The rows; a read that could not read every row leaves the base
    /// unknown, so a write removes only rows it read.
    private func load() {
        entries = (keeper.startNow() ?? [:]).values.sorted { $0.addedAt > $1.addedAt }
        // Entries read after a failed start join the index; an entry this
        // run wrote again is the newer one.
        keeper.adopt = { [weak self] read in
            guard let self else { return }
            let merged = RowKeeper.union(read: read, run: Self.keyed(self.entries))
            self.entries = merged.values.sorted { $0.addedAt > $1.addedAt }
        }
        Logger.library.notice("LOCALLIB start: entries=\(self.entries.count)")
    }

    /// The index as rows: one per item, keyed by its id.
    private nonisolated static func keyed(_ entries: [Entry]) -> [String: Entry] {
        Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { _, newer in newer })
    }

    /// Waits for every queued write of the rows (tests, teardown).
    func awaitPendingWrites() async {
        await keeper.awaitPendingWrites()
    }

    /// The rows get the diff; the keeper logs a failure and the index lives
    /// on in memory. `emptying` is `.allowed` only where the user deleted.
    private func save(emptying: RowEmptying) {
        keeper.write(emptying: emptying) { [weak self] in self.map { Self.keyed($0.entries) } }
    }
}
