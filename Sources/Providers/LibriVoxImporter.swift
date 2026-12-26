// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Combine
import OSLog

/// Take a LibriVox book INTO the user's Audiobookshelf.
/// Download every section MP3 (to temp), then ONE multipart upload into the
/// chosen audiobook library. Cancellable, progress-published, errors
/// visible (rule 3), idempotent (same title already in the target library →
/// hint instead of a duplicate). Wi-Fi gate lives at the CALL site (the
/// existing cellular-warning mechanism).
///
/// LibriVox does not pass `FreeCatalog.mayDownload`. Its freedom is a
/// property of the source, not of an entry: the project dedicates every
/// recording to the public domain. A copy only with a declared licence is
/// the rule of the archive.org areas, where a declaration is per item and
/// may be missing.
@MainActor
final class LibriVoxImporter: ObservableObject {
    /// The folder an import of book `bookId` downloads into, one name
    /// directly below `base`; the import removes it when it ends. The id
    /// comes from the catalog: one that is no single name (`PathComponent`)
    /// names the folder by its hash, or `..` and `/` would lead the folder,
    /// and its removal, out of its place. Pure.
    nonisolated static func importFolder(bookId: String, in base: URL) -> URL {
        let name = PathComponent.safe("librivox-import-\(bookId)")
            ?? "librivox-import-\(PodcastIdentity.stableHash(bookId))"
        return base.appendingPathComponent(name, isDirectory: true)
    }

    /// The file name of section `index` (from 0) downloaded from `remote`;
    /// the import removes a file of that name before it moves the download
    /// there. The last component of an address decodes `%2F` into a
    /// separator: a name that is no single name falls back to the number
    /// and the extension. Pure.
    nonisolated static func sectionFileName(index: Int, remote: URL) -> String {
        let number = String(format: "%03d", index + 1)
        if let name = PathComponent.safe(number + "-" + remote.lastPathComponent) { return name }
        let ext = PathComponent.safe(remote.pathExtension).map { "." + $0 } ?? ""
        return number + ext
    }

    /// A section of the book that is no audio file here: the catalog names
    /// no address for it, or something else came under it.
    nonisolated struct MissingSection: Error, Equatable {
        /// Its place in the book, from 1.
        let section: Int
    }

    /// Every section of a book as an audio file in `folder`, in the book's
    /// order, or an error: a book with a hole never reaches the server. The
    /// addresses are looked at first, so nothing is loaded for a book that
    /// cannot become whole. An answer that is no file is the error of
    /// `HTTP.download`; a page that came with a good status is held to the
    /// rule of the feeds' enclosures by its type.
    static func loadSections(_ sections: [LibriVoxBook.Section], into folder: URL,
                             progress: (Int) -> Void) async throws -> [(filename: String, url: URL)] {
        let addresses = sections.map { $0.listen_url.flatMap { $0.isEmpty ? nil : URL(string: $0) } }
        if let hole = addresses.firstIndex(where: { $0 == nil }) {
            Logger.library.error("LIBRIVOX section without an address section=\(hole + 1) of=\(sections.count), nothing imported")
            throw MissingSection(section: hole + 1)
        }
        var files: [(filename: String, url: URL)] = []
        for (index, remote) in addresses.compactMap({ $0 }).enumerated() {
            try Task.checkCancellation()
            progress(index)
            let (downloaded, response) = try await HTTP.download(from: remote, lane: .mass)
            let name = sectionFileName(index: index, remote: remote)
            let local = folder.appendingPathComponent(name)
            guard RSSFeedParser.acceptsEnclosure(type: response.mimeType, url: remote.absoluteString),
                  PathComponent.isInside(local, folder) else {
                Logger.library.error("LIBRIVOX section is no audio file section=\(index + 1) of=\(sections.count) type=\(response.mimeType ?? "-", privacy: .public)")
                throw MissingSection(section: index + 1)
            }
            try? FileManager.default.removeItem(at: local)
            try FileManager.default.moveItem(at: downloaded, to: local)
            files.append((filename: name, url: local))
        }
        return files
    }

    /// What the page says after a failed load: the connection, or a section
    /// the source did not hand out, which no better connection brings.
    nonisolated static func failureSentence(_ error: Error) -> String {
        error is MissingSection || error is DownloadStatusError
            ? String(localized: "Not every chapter of this book could be downloaded. Nothing was imported.")
            : String(localized: "Download failed. Check your connection and try again.")
    }

    static let shared = LibriVoxImporter()
    /// The titles of the target library, asked before anything is loaded.
    private let listing: (String) async throws -> [LibraryItem]
    /// The folders of a library the list named none for.
    private let folders: (String) async throws -> [ABSFolder]
    init(listing: @escaping (String) async throws -> [LibraryItem] = { try await AppSession.shared.provider.fetchLibraryItems(libraryId: $0) },
         folders: @escaping (String) async throws -> [ABSFolder] = { try await AppSession.shared.apiClient.fetchLibraryFolders(libraryId: $0) }) {
        self.listing = listing
        self.folders = folders
    }

    enum Phase: Equatable {
        case idle
        case checking
        case downloading(section: Int, of: Int)
        case uploading
        case done
        case duplicate(existingTitle: String)
        case failed(String)
    }

    /// The phase belongs to ONE book. `activeBookId` stays set
    /// through done/duplicate/failed so foreign sheets never inherit the
    /// state; a cancel resets to a clean idle (an abort is NOT an error).
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var activeBookId: String?
    private var task: Task<Void, Never>?
    /// The number of the latest import: an import's end clears the handle
    /// only while it is still its own, so a cancelled import leaves the handle
    /// of the one that followed it.
    private var runs = 0

    /// The phase as the SHARED download ring reads it.
    /// Nil = no ring at all, a fraction = the download part n of m, and -1 =
    /// the indeterminate second phase (upload to the server; the ring keeps
    /// spinning rather than pretending to know a percentage). Terminal
    /// states (done/duplicate/failed) and idle end the animation. No frozen
    /// ring after a cancel.
    nonisolated static func ringFraction(_ phase: Phase) -> Double? {
        switch phase {
        case .checking: return -1
        case .downloading(let section, let of):
            guard of > 0 else { return -1 }
            return min(1, Double(section) / Double(of))
        case .uploading: return -1
        case .idle, .done, .duplicate, .failed: return nil
        }
    }

    /// A second import while one runs is REFUSED with a visible hint (no
    /// ghost state, no silent parallel uploads).
    var busy: Bool {
        if case .checking = phase { return true }
        if case .downloading = phase { return true }
        if case .uploading = phase { return true }
        return false
    }

    /// Audiobook libraries of the connected ABS source ([] = target 2 hidden);
    /// nil when the list could not be fetched, which is no "none": the
    /// offer to the server said nothing and went away before.
    static func audiobookLibraries() async -> [ABSLibrary]? {
        // Without a signed-in server the placeholder address is not asked.
        let provider = AppSession.shared.provider
        let available = provider.isAvailable
        let libs = available ? (try? await provider.fetchLibraries()) : nil
        return LibriVoxTargets.of(serverAvailable: available, fetched: libs)
    }

    func cancel() {
        task?.cancel()
        task = nil
        // Abort ⇒ neutral start state, never an error; run() sees the
        // cancellation and returns without touching the phase again.
        phase = .idle
        activeBookId = nil
    }

    /// After done/duplicate/failed at the OWN book: back to the menu (retry).
    func reset() {
        guard !busy else { return }
        phase = .idle
        activeBookId = nil
    }

    /// Recursive on-disk size of a file or directory (sweep accounting).
    nonisolated private static func itemSize(at url: URL, fm: FileManager) -> Int64 {
        var total: Int64 = 0
        if let file = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]),
           let size = file.totalFileAllocatedSize {
            total += Int64(size)
        }
        if let children = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) {
            for child in children { total += itemSize(at: child, fm: fm) }
        }
        return total
    }

    /// Start the import; the caller has already passed the Wi-Fi gate and
    /// picked the target library (remembered choice).
    func start(book: LibriVoxBook, itemId: String, libraryId: String, folderId: String) {
        guard !busy else { return }
        activeBookId = itemId
        phase = .checking
        runs += 1
        let run = runs
        let account = AccountStamp.now(.audiobookshelf)
        task = Task { [weak self] in
            await self?.run(book: book, libraryId: libraryId, folderId: folderId, for: account)
            if self?.runs == run { self?.task = nil }
        }
    }

    /// Start the import into a library the user just picked. The folder is
    /// looked up here when the list did not carry it, and remembered with
    /// the library once it is known. A library without a folder, or one that
    /// cannot be reached, ends in the visible failed state with its retry,
    /// never in nothing.
    func start(book: LibriVoxBook, itemId: String, library: ABSLibrary) {
        guard !busy else { return }
        activeBookId = itemId
        phase = .checking
        runs += 1
        let run = runs
        let account = AccountStamp.now(.audiobookshelf)
        let folders = folders
        task = Task { [weak self] in
            let answer = await ImportFolder.resolve(listed: library.folders) {
                try await folders(library.id)
            }
            guard let self, !Task.isCancelled else { return }
            switch answer {
            case .folder(let folderId):
                guard self.holds(account) else { return }
                AppStorageKeys.set(library.id, for: AppStorageKeys.librivoxImportLibraryId)
                AppStorageKeys.set(folderId, for: AppStorageKeys.librivoxImportFolderId)
                await self.run(book: book, libraryId: library.id, folderId: folderId, for: account)
            case .none:
                Logger.library.notice("LIBRIVOX target library has no folder")
                self.phase = .failed(String(localized: "This library has no folder to import into."))
            case .unreachable:
                Logger.library.notice("LIBRIVOX folder lookup failed")
                self.phase = .failed(String(localized: "The library could not be reached. Check the server and try again."))
            }
            if self.runs == run { self.task = nil }
        }
    }

    /// Orphan sweep at app start. Partial downloads and upload
    /// bodies of a KILLED import must not rot in tmp ("no invisible MB");
    /// the freed size lands in the log. Never runs while an import is live.
    nonisolated static func sweepOrphanTemp() {
        // detached because the sweep is disk work that must not inherit a caller's cancellation
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            let tmp = fm.temporaryDirectory
            guard let entries = try? fm.contentsOfDirectory(
                at: tmp, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isDirectoryKey]) else { return }
            var freed: Int64 = 0
            for entry in entries {
                let name = entry.lastPathComponent
                guard name.hasPrefix("librivox-import-") || (name.hasPrefix("upload-") && name.hasSuffix(".body")) else { continue }
                let size = Self.itemSize(at: entry, fm: fm)
                do {
                    try fm.removeItem(at: entry)
                    freed += size
                } catch {
                    Logger.library.error("LIBRIVOX temp file not removed: \(FailureReason.of(error), privacy: .public)")
                }
            }
            if freed > 0 {
                Logger.library.notice("LIBRIVOX temp sweep freed \(ByteCountFormatter.string(fromByteCount: freed, countStyle: .file), privacy: .public)")
            }
        }
    }

    /// Whether the account the import began for is still signed in. The
    /// library is that account's: once another one is here, the import ends
    /// and says so, and nothing goes out with the access of the next.
    private func holds(_ account: AccountStamp?) -> Bool {
        if account?.isCurrent() ?? (AccountStamp.now(.audiobookshelf) == nil) { return true }
        Logger.library.notice("LIBRIVOX import ended: another account signed in at the server")
        phase = .failed(ErrorSentence.of(SignInLeft()))
        return false
    }

    /// Every wait of the run is followed by the question whether it was
    /// cancelled: `phase` belongs to the next import then.
    private func run(book: LibriVoxBook, libraryId: String, folderId: String, for account: AccountStamp?) async {
        if Task.isCancelled { return }
        let client = AppSession.shared.apiClient
        let title = book.title ?? "LibriVox \(book.id)"
        // The sections come BEFORE the server is asked: a book without
        // downloadable audio needs no duplicate check, and the answer must
        // not wait for a server (the witness measured it against a host
        // that never answers).
        let sections = book.sections ?? []
        guard sections.contains(where: { !($0.listen_url ?? "").isEmpty }) else {
            phase = .failed(String(localized: "This book has no downloadable audio."))
            return
        }
        // Idempotent: same title (case-folded) already in the target library?
        // A library that could not be listed is no answer: importing then
        // put the book on the server twice after a short outage.
        let existing: [LibraryItem]
        do {
            existing = try await listing(libraryId)
        } catch {
            if Task.isCancelled { return }
            Logger.library.notice("LIBRIVOX duplicate check failed, nothing imported: \(FailureReason.of(error), privacy: .public)")
            phase = .failed(String(localized: "The library could not be reached. Check the server and try again."))
            return
        }
        if Task.isCancelled { return }
        guard holds(account) else { return }
        if let hit = existing.first(where: {
            $0.title.compare(title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }) {
            phase = .duplicate(existingTitle: hit.title)
            return
        }

        var files: [(filename: String, url: URL)] = []
        let temporary = FileManager.default.temporaryDirectory
        let tempDir = Self.importFolder(bookId: book.id, in: temporary)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer {
            // Removed only below the temporary folder, resolved.
            if PathComponent.isInside(tempDir, temporary) { try? FileManager.default.removeItem(at: tempDir) }
        }

        do {
            files = try await Self.loadSections(sections, into: tempDir) { index in
                phase = .downloading(section: index + 1, of: sections.count)
            }
        } catch {
            // A USER abort is not an error. The cancel()
            // path already reset the state; never overwrite it.
            if Task.isCancelled || error is CancellationError
                || (error as? URLError)?.code == .cancelled { return }
            Logger.library.error("LIBRIVOX import download failed: \(FailureReason.of(error), privacy: .public)")
            phase = .failed(Self.failureSentence(error))
            return
        }

        if Task.isCancelled { return }
        // Send the SAME cover the app shows along with the upload
        // (hi-res via itunes:image, thumb fallback). Resolves the ABS
        // cover reservation; a failed cover never fails the import.
        let itemId = FreeCatalog.librivoxPrefix + book.id
        let coverRemote = await LibriVoxCoverLoader.uploadCover(forItemId: itemId)
        if let coverRemote {
            // The one door: the cover arrives as a file over the cover lane.
            do {
                let downloaded = try await Artwork.file(for: coverRemote)
                let local = tempDir.appendingPathComponent("cover.jpg")
                // bearable, because a missing old cover.jpg is the normal case; the move after it reports every real error
                try? FileManager.default.removeItem(at: local)
                try FileManager.default.moveItem(at: downloaded, to: local)
                files.append((filename: "cover.jpg", url: local))
            } catch {
                Logger.library.notice("LIBRIVOX import cover skipped: \(FailureReason.of(error), privacy: .public)")
            }
        }

        if Task.isCancelled { return }
        guard holds(account) else { return }
        phase = .uploading
        do {
            let pd = String(localized: "Public-domain recording from LibriVox.")
            try await client.uploadAudiobook(
                libraryId: libraryId, folderId: folderId,
                title: title,
                author: FreeCatalog.authorLine(book.authors),
                description: pd,
                files: files)
            if Task.isCancelled { return }
            phase = .done
        } catch {
            if Task.isCancelled || error is CancellationError
                || (error as? URLError)?.code == .cancelled { return }
            Logger.library.error("LIBRIVOX import upload failed: \(FailureReason.of(error), privacy: .public)")
            phase = .failed(String(localized: "Upload failed. Check the server and try again."))
        }
        // ActiveBookId stays. Done/duplicate/failed belong to
        // THIS book; reset()/cancel() clears.
    }
}
