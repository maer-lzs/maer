// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Combine
import OSLog

/// Manages locally downloaded audiobooks. Each book gets its own subfolder
/// "Downloads/{itemId}/0.{ext}", "1.{ext}", …. Multi-file books (several audio
/// files instead of one M4B) are downloaded completely, not just the first
/// file. The associated book details (chapters, duration, track order) are
/// one row per book in `download_meta`, and that row is also the MARK that a
/// download is complete (landed after the last track, before the download
/// counts as finished).
///
/// The detail is the key to real offline listening: without it the app
/// would have to fetch chapters/duration from the server on every book open.
/// Even when the audio files are already present locally.
///
/// Deliberately a device-wide singleton like `KeychainStore`: downloads are a
/// device-storage concept, not a session-specific dependency.
@MainActor
final class DownloadManager {
    static let shared = DownloadManager(
        documents: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0],
        database: MaerDatabase.shared
    )

    /// Per-book download lifecycle for the UI.
    enum DownloadPhase: Equatable {
        case downloading(Double)
        case paused(Double)
        case failed(String)

        var progress: Double? {
            switch self {
            case .downloading(let p), .paused(let p): return p
            case .failed: return nil
            }
        }

        var isFailed: Bool {
            if case .failed = self { return true }
            return false
        }
    }

    /// Live control state of a running/paused download (in-memory only.
    /// After a relaunch, partial folders are picked up via resume-by-skip).
    private struct DownloadControl {
        var detail: LibraryItemDetail
        /// The source this download began with: a resume asks it, never the
        /// source of whichever download started last. Weak, so a source
        /// that is gone is gone here too.
        weak var provider: (any AudioProvider)?
        var currentTask: URLSessionDownloadTask?
        var pendingPause = false
        var pendingCancel = false
        var resumeData: Data?
        /// Track index the in-flight transfer belongs to. Binds `resumeData`
        /// to ITS track. Consumed by "the first non-skipped track", the resume
        /// data of track N could otherwise continue as track M's file when M's
        /// file disappeared between pause and resume (wrong audio under that
        /// index).
        var inFlightTrackIndex: Int?
        var resumeTrackIndex: Int?
        /// Whose title it is: the accounts signed in when it began.
        let accounts = Accounts()
        /// Whether it asks over Wi-Fi only. Resume data carries the request
        /// it was cut from, so it serves only a start of the same kind.
        var wifiOnly = false

        init(detail: LibraryItemDetail, provider: (any AudioProvider)? = nil, wifiOnly: Bool = false) {
            self.detail = detail
            self.provider = provider
            self.wifiOnly = wifiOnly
        }
    }

    /// The two notifiers. The manager itself is observed by nobody: a
    /// progress step used to wake every observer, also the ones that only
    /// read which items are downloaded (measured: 104 wakes for a download
    /// of 100 steps). A view observes the notifier it reads.
    let stock = DownloadStock()
    let progress = DownloadProgress()
    static var stock: DownloadStock { shared.stock }
    static var progress: DownloadProgress { shared.progress }

    private(set) var downloadedItemIds: Set<String> {
        get { stock.downloadedItemIds }
        set { stock.downloadedItemIds = newValue }
    }
    /// Phase per book: downloading (weighted progress), paused, or failed.
    private(set) var phase: [String: DownloadPhase] {
        get { progress.phase }
        set { progress.phase = newValue }
    }
    private var controls: [String: DownloadControl] = [:]
    /// Coalescing for progress publishes. URLSession reports every chunk, but
    /// publishing the @Published `phase` re-renders every observing view (all
    /// cover cells, episode rows, the library). Only meaningful steps go out.
    private var lastPublishedFraction: [String: Double] = [:]

    /// Publish a download fraction only when `ProgressPublishRule` says so:
    /// at least one percent since the last publish, the end, or the switch
    /// to "size unknown" once. Cuts the invalidation storm during downloads
    /// from dozens per second to about a hundred per download.
    private func publishProgress(itemId: String, fraction: Double, trackEnd: Bool = false) {
        var current: Double?
        if case .downloading(let shown) = phase[itemId] { current = shown }
        switch ProgressPublishRule.outcome(current: current,
                                           lastPublished: lastPublishedFraction[itemId],
                                           fraction: fraction, trackEnd: trackEnd) {
        case .skip:
            return
        case .indeterminate:
            phase[itemId] = .downloading(-1)
        case .fraction(let value):
            lastPublishedFraction[itemId] = value
            phase[itemId] = .downloading(value)
        }
    }
    /// Cached instead of computed. The view reads it on every render; a disk
    /// scan per progress tick would be expensive.
    private(set) var totalDownloadsSize: Int64 {
        get { stock.totalDownloadsSize }
        set { stock.totalDownloadsSize = newValue }
    }

    /// The startup filesystem scan. Awaitable via `ensureScanned()` so
    /// IMPERATIVE consumers of `downloadedItemIds` in the launch window
    /// (offline path, CarPlay, maintenance) don't race the detached walk and
    /// see an empty set (that produced an empty library despite downloads).
    private var scanTask: Task<Void, Never>?

    /// Waits until the startup download scan has been merged (no-op afterwards).
    func ensureScanned() async {
        await scanTask?.value
    }

    /// The one directory of the audio files, created and marked once.
    private let downloadsDirectory: URL
    private let keeper: RowKeeper<LibraryItemDetail>
    /// Whether the start missed marks (`RowChain.startIncomplete`).
    var startIncomplete: Bool { keeper.startIncomplete }
    /// Whether the start read no mark at all (`RowChain.startReadFailed`).
    var marksUnread: Bool { keeper.startReadFailed }
    /// The details of every complete download, keyed by item id: the rows
    /// in memory, the mark of completion, and the offline start source.
    private var details: [String: LibraryItemDetail] = [:]

    /// The kind each download was started as, named by the surface that
    /// started it. A Subsonic or Jellyfin title carries a music prefix
    /// whether it is an album or a book, and only the surface knows which tab
    /// it stands in; asked later, the answer would depend on a loaded
    /// library. Kept in its own small file beside the downloads, so it
    /// survives a restart and needs nothing loaded. A download started
    /// without a kind has none, and no deletion per kind reaches it.
    private(set) var kinds: [String: DownloadKind] = [:]
    /// The last walk could not list the download folder: what the manager
    /// knows of its downloads is then incomplete.
    private(set) var scanUnreadable = false
    /// The kinds are a document of the app, so they go through the seam.
    private let kindsStore: Ablage
    nonisolated static let kindsDocument = "download-kinds.json"
    /// The cover addresses a download kept when it was stored, per item
    /// (`keptCoverURLs`). The addresses built now can name other ones: an
    /// archive item names its original only while the session holds its
    /// files, and after a switch of the music server the client of the new
    /// server names its own host. This small document beside the kinds lets
    /// the delete and the cover maintenance name the kept covers after a
    /// restart and after a switch.
    private var sessionCovers: [String: [URL]] = [:]
    nonisolated static let sessionCoversDocument = "download-covers.json"

    /// The downloader handed in; nil asks the app's one, at the first
    /// download, since its session starts when it is made.
    private let ownDownloader: FileDownloader?

    /// Whether something may load by itself now; a witness hands in its answer.
    var onWiFi: () async -> Bool = { await NetworkStatus.mayLoadByItself() }
    /// Whether there is a network, and the pause before a server that did not
    /// answer is asked again; a witness hands in both.
    var isConnected: () async -> Bool = { await Reachability.isConnected() }
    var pausesBeforeAsking: () async -> Void = { await WaitLimit.pause(DownloadRetry.pause) }

    init(documents: URL, database: MaerDatabase, downloader: FileDownloader? = nil) {
        self.ownDownloader = downloader
        self.downloadsDirectory = Self.prepareDownloadsDirectory(in: documents)
        self.keeper = RowKeeper(database: database, table: .downloadMeta, label: "DOWNLOADS")
        self.kindsStore = Ablage(directory: documents)
        loadDetails()
        kinds = Self.readKinds(from: kindsStore)
        let readCovers = Self.readSessionCovers(from: kindsStore)
        sessionCovers = Self.keptForm(readCovers)
        // A document of an earlier build kept the sign-in parts of the
        // addresses: rewritten at once without them.
        if sessionCovers != readCovers { writeSessionCovers() }
        scan()
    }

    /// Walks the download folders off the main actor and merges the whole
    /// downloads: at the start, and again once marks the start could not read
    /// were read (`loadDetails`), or those downloads stayed unknown until the
    /// next start.
    private func scan() {
        // The walk grows with the number of downloads, so it runs off the
        // main actor and publishes one tick later.
        let downloadsDir = downloadsDirectory
        let marked = Set(details.keys)
        // Marks read while this walk runs are missing from `marked`: every
        // download would look like a remnant. The walk after them clears.
        let marksRead = !startIncomplete
        // A mark without tracks says nothing about the files: not counted.
        let expected = details.compactMapValues { $0.media.tracks?.count }.filter { $0.value > 0 }
        scanTask = Task { [weak self] in
            // detached because the filesystem walk runs off the MainActor before first paint
            let scan = await Task.detached(priority: .userInitiated) {
                Self.rescueNested(downloadsDir: downloadsDir, marked: marked)
                if marksRead { Self.joinCutOffMoves(downloadsDir: downloadsDir, marked: marked) }
                return Self.scanDownloads(downloadsDir: downloadsDir, marked: marked, expected: expected)
            }.value
            guard let self else { return }
            self.scanUnreadable = !scan.readable
            // Merge: a download finished while scanning must not be dropped.
            // But a download DELETED while scanning must not come back either
            // (the stale scan still contains it). Re-check the mark, the
            // criterion deleteDownload removes, at merge time.
            let stillPresent = scan.ids.filter { self.details[$0] != nil }
            self.downloadedItemIds.formUnion(stillPresent)
            if stillPresent == scan.ids, self.downloadedItemIds == scan.ids {
                // The walk already measured every folder, off the main actor.
                self.stock.setSizes(scan.sizes)
            } else {
                self.recalculateTotalSize()
            }
            self.clearOldRemnants(scan.remnants, marksRead: marksRead, now: Date())
            self.hasScanned = true
        }
    }

    /// Whether the startup scan is merged, so `downloadedItemIds` names every
    /// download. Before it, a question "is this not downloaded" has no answer.
    private(set) var hasScanned = false

    /// The one kind the source of this title serves today, if it serves only
    /// one (`DownloadKind.sole`). Read now, never stored. For downloads from
    /// before the kind was recorded.
    func soleKind(of itemId: String) -> DownloadKind? {
        DownloadKind.sole(servedTypes: source(of: itemId).mediaTypes)
    }

    /// The source that answers for this title, by its id. One question, asked
    /// by the kind, the local check and the start of a download.
    private func source(of itemId: String) -> any AudioProvider {
        AppSession.shared.provider(for: itemId)
    }

    /// The recorded kinds, or none. A missing document is the normal first
    /// start. An unreadable one lies aside as `.corrupt` (the seam's rule) and
    /// reads as none: every title then stands without a kind, which no mass
    /// deletion reaches, so the failure costs a sorting and never a download.
    /// An unknown kind name is left out rather than guessed.
    nonisolated static func readKinds(from ablage: Ablage) -> [String: DownloadKind] {
        (ablage.loadNow([String: String].self, name: kindsDocument).value ?? [:])
            .compactMapValues(DownloadKind.init(rawValue:))
    }

    /// The remembered session covers, or none. A missing or unreadable
    /// document reads as none (the seam logs and lays aside an unreadable
    /// one): the delete and the maintenance then name only the forms built
    /// now. An address that does not parse is left out.
    nonisolated static func readSessionCovers(from ablage: Ablage) -> [String: [URL]] {
        (ablage.loadNow([String: [String]].self, name: sessionCoversDocument).value ?? [:])
            .mapValues { $0.compactMap(URL.init(string:)) }
            .filter { !$0.value.isEmpty }
    }

    /// The kept covers in the form the document holds: each address without
    /// its sign-in parts (`ImageCache.addressWithoutSignIn`). It names the
    /// same file, and no token, key or salt reaches the disk.
    nonisolated static func keptForm(_ covers: [String: [URL]]) -> [String: [URL]] {
        covers.mapValues { urls in
            var kept: [URL] = []
            for url in urls.map(ImageCache.addressWithoutSignIn) where !kept.contains(url) { kept.append(url) }
            return kept
        }
    }

    /// Written right away, like the kinds.
    private func writeSessionCovers() {
        do {
            try kindsStore.saveNow(Self.keptForm(sessionCovers).mapValues { $0.map(\.absoluteString) },
                                    name: Self.sessionCoversDocument)
        } catch {
            // Dropping is bearable, because the seam has already logged the
            // failure, and a cover that is not remembered only loses its
            // protection at the next maintenance.
        }
    }

    /// Remembers the kept covers of a stored download, or forgets the entry
    /// when it has none.
    func noteSessionCovers(of itemId: String, grid: URL?, large: URL?) {
        let urls = Self.keptForm([itemId: Self.keptCoverURLs(grid: grid, large: large)])[itemId] ?? []
        let entry: [URL]? = urls.isEmpty ? nil : urls
        guard sessionCovers[itemId] != entry else { return }
        sessionCovers[itemId] = entry
        writeSessionCovers()
    }

    /// Written right away: the document is small, and a new manager on the
    /// same folder reads it back at once.
    private func writeKinds() {
        do {
            try kindsStore.saveNow(kinds.mapValues(\.rawValue), name: Self.kindsDocument)
        } catch {
            // Dropping is bearable, because the seam has already logged the
            // failure, and a kind that did not land only means the title
            // stands without one, which no deletion per kind reaches.
        }
    }

    /// The rows; a failed read starts empty with the base unknown.
    private func loadDetails() {
        // A catalogue title downloaded before its rules existed reads
        // readable too (`FreeCatalog.catalogReadable`).
        details = (keeper.startNow() ?? [:]).mapValues(FreeCatalog.catalogReadable)
        // Marks read after a failed start join the ones this run wrote; a
        // download this run marked again is the newer mark.
        keeper.adopt = { [weak self] read in
            guard let self else { return }
            self.details = RowKeeper.union(read: read.mapValues(FreeCatalog.catalogReadable), run: self.details)
            self.songIndexFor = nil
            self.scan()
        }
        Logger.library.notice("DOWNLOADS start: marked=\(self.details.count)")
    }

    /// Creates `Downloads/` if needed and excludes it from iCloud and device
    /// backups, ONCE on the directory: audiobooks are large and do not belong
    /// in the iPhone backup, and the directory's mark covers every file
    /// written into it later. Set on every start, so installs from before
    /// (which marked file by file) carry it too. A failure is logged.
    private nonisolated static func prepareDownloadsDirectory(in documents: URL) -> URL {
        let dir = documents.appendingPathComponent("Downloads", isDirectory: true)
        do {
            if !FileManager.default.fileExists(atPath: dir.path) {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            BackupExclusion.mark(dir, label: "downloads")
        } catch {
            Logger.library.error("DOWNLOADS directory prepare failed reason=\(String(describing: error), privacy: .public)")
        }
        return dir
    }

    /// Off-main startup scan: completed download ids (marked in the rows AND
    /// their folder present) plus the size of each in one walk.
    /// The walk over the download folders. `readable` is false when the
    /// folder itself could not be listed: then the empty answer means
    /// "unknown", never "no downloads". `remnants` are the folders without
    /// a mark, with the moment they were last changed.
    /// Whether a download lies whole: every track of the title as a file
    /// of its index. One count for the end of a download and the start.
    nonisolated static func isComplete(trackCount: Int, present: Set<Int>) -> Bool {
        trackCount > 0 && Set(0..<trackCount).isSubset(of: present)
    }

    /// The accounts signed in when a download, a tap for one or an automatic
    /// run began, taken before its first wait and asked after each. It is
    /// the stamp of every server (`AccountStamp`) with the count of how often
    /// the server was left: a sign out leaves the stamp as it is.
    struct Accounts {
        private let stamps: [AccountStamp.Service: AccountStamp]
        private let leavings: [AccountStamp.Service: Int]

        init() {
            stamps = Dictionary(uniqueKeysWithValues: Self.titles.keys.compactMap { service in AccountStamp.now(service).map { (service, $0) } })
            leavings = Self.counted
        }

        /// Whether the account of this title is still the one signed in;
        /// nobody signed in stays nobody, and a title of no server belongs
        /// to the device. An unknown account does not go on: its loaded
        /// tracks lie here for a new start.
        func hold(for itemId: String) -> Bool {
            guard let service = AccountStamp.service(of: itemId) else { return true }
            guard leavings[service] == Self.counted[service] else { return false }
            return stamps[service]?.isCurrent() ?? (AccountStamp.now(service) == nil)
        }

        /// The servers with titles, each with one to ask a namespace by.
        private static let titles: [AccountStamp.Service: String] = [
            .audiobookshelf: "li_",
            .jellyfin: ItemNamespace.serverSongId(namespace: ItemNamespace.jellyfinNamespace, rawId: ""),
            .subsonic: ItemNamespace.serverSongId(namespace: ItemNamespace.subsonicNamespace, rawId: ""),
        ]
        /// By the settings the accounts stand in.
        private static var counts: [ObjectIdentifier: [AccountStamp.Service: Int]] = [:]
        private static var counted: [AccountStamp.Service: Int] { counts[ObjectIdentifier(AppStorageKeys.store)] ?? [:] }

        /// A server was left; `owns` is the namespace of its titles.
        static func left(_ owns: (String) -> Bool) {
            for (service, title) in titles where owns(title) {
                counts[ObjectIdentifier(AppStorageKeys.store), default: [:]][service, default: 0] += 1
            }
        }
    }

    /// Whether the running download ends: it was cancelled, or its account
    /// was left, which cancels it. A change of the account is stored before
    /// its cancel reaches the downloads (`ServerLeaving`), so the account is
    /// asked itself.
    private func endsNow(_ itemId: String) -> Bool {
        guard let control = controls[itemId] else { return false }
        if !control.pendingCancel, !control.accounts.hold(for: itemId) {
            Logger.library.notice("DOWNLOAD ends, its account was left: \(LogId.of(itemId), privacy: .public)")
            controls[itemId]?.pendingCancel = true
        }
        return controls[itemId]?.pendingCancel == true
    }

    /// The held downloads (paused or running) of a server that is left.
    nonisolated static func heldOfLeaving(_ held: [String], owns: (String) -> Bool) -> [String] {
        held.filter(owns)
    }

    /// A server is left: its held downloads end, as a cancel ends them
    /// (finished tracks stay on disk). Resumed, they asked the shared
    /// source, which speaks to the new server by then, for the old paths.
    /// The pauses and failures by hand of its titles were the person's who
    /// left, and a transfer from before a restart, which nothing here holds,
    /// would land with their access: both end too.
    func forgetHeld(ownedBy owns: (String) -> Bool) {
        Accounts.left(owns)
        Self.pausedByHand = Self.pausedByHand.filter { !owns($0) }
        Self.failedByHand = Self.failedByHand.filter { !owns($0) }
        // The app's downloader is not made for this when nothing waits in it.
        if let downloader = ownDownloader ?? (FileDownloader.hasDestinations() ? .shared : nil) {
            let known = Self.knownFolders(of: details.keys)
            downloader.endUnheld(downloader.unheldDestinations().filter { _, file in
                Self.itemId(ofFolder: file.deletingLastPathComponent(), known: known).map(owns) ?? false
            }.map(\.key))
        }
        let leaving = Self.heldOfLeaving(Array(Set(controls.keys).union(phase.keys)), owns: owns)
        guard !leaving.isEmpty else { return }
        Logger.library.notice("DOWNLOADS held of a left server end: \(leaving.count, privacy: .public)")
        for itemId in leaving {
            if controls[itemId] != nil { cancelDownload(itemId: itemId) } else { phase[itemId] = nil }
        }
    }

    /// The files directly in a download folder with their sizes at hand;
    /// the hidden `.item-id` is no part of the download. One listing serves
    /// the count of the tracks and the bytes.
    /// A folder that is not there holds none; one that cannot be listed
    /// answers the same and says so: its title then streams, or counts as
    /// not whole.
    nonisolated static func folderFiles(_ dir: URL) -> [URL] {
        do {
            return try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey],
                                                               options: .skipsHiddenFiles)
        } catch {
            if FileManager.default.fileExists(atPath: dir.path) {
                Logger.library.error("DOWNLOADS folder not listed: \(FailureReason.of(error), privacy: .public)")
            }
            return []
        }
    }

    /// The track indices whose file lies in a folder, by name only
    /// (`<index>.<ext>`): the count reads the folder and repairs nothing.
    nonisolated static func presentIndices(in dir: URL) -> Set<Int> {
        presentIndices(of: folderFiles(dir))
    }

    /// The track indices among a folder's files, by name only.
    nonisolated static func presentIndices(of files: [URL]) -> Set<Int> {
        Set(files.compactMap { Int($0.deletingPathExtension().lastPathComponent) })
    }

    /// `expected` holds the number of tracks of each marked title; a marked
    /// folder that lacks one is no download (a build before the count
    /// marked it), counts as a remnant and can be loaded again.
    nonisolated static func scanDownloads(downloadsDir: URL, marked: Set<String>, expected: [String: Int] = [:])
        -> (ids: Set<String>, sizes: [String: Int64], readable: Bool, remnants: [String: Date]) {
        let dirs: [URL]
        do {
            dirs = try FileManager.default.contentsOfDirectory(
                at: downloadsDir, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey])
        } catch {
            Logger.library.error("DOWNLOADS scan unreadable reason=\(String(describing: error), privacy: .public)")
            return ([], [:], false, [:])
        }
        var ids = Set<String>()
        var sizes: [String: Int64] = [:]
        var remnants: [String: Date] = [:]
        let known = knownFolders(of: marked)
        for dir in dirs
        // bearable, because an entry that cannot be asked is taken for no folder and stays where it is
        where (try? dir.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
            guard let itemId = itemId(ofFolder: dir, known: known) else { continue }
            // The mark is written only after a complete download. A folder
            // without a mark is an aborted remnant (kept for resume, not counted).
            guard marked.contains(itemId) else {
                if let changed = lastChanged(dir) { remnants[itemId] = changed }
                continue
            }
            let files = folderFiles(dir)
            if let count = expected[itemId], case let present = presentIndices(of: files),
               !isComplete(trackCount: count, present: present) {
                Logger.library.error("DOWNLOADS marked but not whole, can be loaded again tracks=\(count) present=\(present.count)")
                if let changed = lastChanged(dir) { remnants[itemId] = changed }
                continue
            }
            ids.insert(itemId)
            sizes[itemId] = contents(of: files).bytes
        }
        return (ids, sizes, true, remnants)
    }

    /// The name of a download's folder: the item id in its `utf16` view,
    /// each unit of A-Z, a-z, 0-9, "-" and "_" as it is and every other one
    /// as "_", the first 64 of them, then "-" and `PodcastIdentity.stableHash`
    /// of the id as 16 hex digits, zeros in front. It holds no separator and
    /// no dot, so on every file system it is one folder directly in the
    /// downloads. The name cannot be read back: the id lies in the folder's
    /// `.item-id`.
    nonisolated static func folderName(of itemId: String) -> String {
        let safe = itemId.utf16.prefix(64).map { unit -> Character in
            switch unit {
            case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0x2D, 0x5F: Character(Unicode.Scalar(UInt8(unit)))
            default: "_"
            }
        }
        let hash = PodcastIdentity.stableHash(itemId)
        return String(safe) + "-" + String(repeating: "0", count: max(0, 16 - hash.count)) + hash
    }

    /// The file in a download folder that carries its item id.
    nonisolated static let idFileName = ".item-id"

    /// Whether an id is itself the name of one folder directly in the
    /// downloads, the form of a folder older than `folderName`.
    nonisolated static func isDirectChildName(_ itemId: String) -> Bool {
        !itemId.isEmpty && itemId != "." && itemId != ".." && !itemId.contains("/")
            && itemId.utf8.count <= 255
    }

    /// The item id a download folder stands for. A folder with `.item-id`
    /// stands for the id in it when its name is that id's name; the file is
    /// outside input like the guid it came from, so one naming another
    /// folder is refused with a line. A folder without the file stands for
    /// the id among `known` whose folder it is (a folder in the form whose
    /// file could not be written), and otherwise for its name (an older
    /// folder).
    nonisolated static func itemId(ofFolder dir: URL, known: [String: String] = [:]) -> String? {
        let file = dir.appendingPathComponent(idFileName)
        guard FileManager.default.fileExists(atPath: file.path) else {
            return known[dir.lastPathComponent] ?? dir.lastPathComponent
        }
        guard let itemId = readIdFile(file), folderName(of: itemId) == dir.lastPathComponent else {
            Logger.library.error("DOWNLOADS folder refused, its \(idFileName, privacy: .public) does not name it")
            return nil
        }
        return itemId
    }

    /// The most bytes an `.item-id` holds. `settle` writes no longer id, and
    /// a longer file is not read.
    nonisolated static let idFileLimit = 65_536

    /// The text of an `.item-id`, nil when the file cannot be read, is
    /// longer than `idFileLimit` or is no UTF-8. At most one byte past the
    /// limit is read, whatever the size of the file.
    nonisolated private static func readIdFile(_ file: URL) -> String? {
        do {
            let handle = try FileHandle(forReadingFrom: file)
            // bearable, because the handle only reads and closes with its last reference anyway
            defer { try? handle.close() }
            let data = try handle.read(upToCount: idFileLimit + 1) ?? Data()
            return data.count <= idFileLimit ? String(data: data, encoding: .utf8) : nil
        } catch {
            Logger.library.error("DOWNLOADS \(idFileName, privacy: .public) unreadable: \(FailureReason.of(error), privacy: .public)")
            return nil
        }
    }

    /// The ids by the name of their folder in the form: the id of a folder
    /// that lacks its `.item-id`.
    nonisolated static func knownFolders(of itemIds: some Sequence<String>) -> [String: String] {
        Dictionary(itemIds.map { (folderName(of: $0), $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// The folder of a download, directly in the downloads: the folder in
    /// the form of `folderName`, or an older folder named by the id itself
    /// while that one is there and the new one is not. Anything else is
    /// refused with a line.
    nonisolated static func folder(of itemId: String, in downloads: URL) -> URL? {
        let named = downloads.appendingPathComponent(folderName(of: itemId), isDirectory: true)
        if !FileManager.default.fileExists(atPath: named.path), isDirectChildName(itemId) {
            let before = downloads.appendingPathComponent(itemId, isDirectory: true)
            if FileManager.default.fileExists(atPath: before.path) { return directChild(before, of: downloads) }
        }
        return directChild(named, of: downloads)
    }

    /// The folder when it lies directly in the downloads, otherwise nil with a line.
    nonisolated private static func directChild(_ dir: URL, of downloads: URL) -> URL? {
        guard dir.standardizedFileURL.deletingLastPathComponent().path == downloads.standardizedFileURL.path else {
            Logger.library.error("DOWNLOADS refused a folder outside the downloads")
            return nil
        }
        return dir
    }

    /// Creates the folder in the form of `folderName` and writes the id into
    /// its `.item-id`. False with a line when either fails or the id is
    /// longer than `idFileLimit`. The folder of a marked id is found
    /// without the file too (`itemId(ofFolder:known:)`); the folder of an
    /// unmarked one then stands for its name, a remnant no id claims.
    nonisolated static func settle(_ dir: URL, for itemId: String) -> Bool {
        guard itemId.utf8.count <= idFileLimit else {
            Logger.library.error("DOWNLOADS folder not settled: the id is longer than \(idFileLimit) bytes")
            return false
        }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(itemId.utf8).write(to: dir.appendingPathComponent(idFileName), options: .atomic)
            return true
        } catch {
            Logger.library.error("DOWNLOADS folder not settled: \(FailureReason.of(error), privacy: .public)")
            return false
        }
    }

    /// An older folder is named by the raw id, so an id with "/" lies as
    /// folders inside folders, and the start walk sees only the outermost
    /// name: the download does not count after a restart. Each marked id
    /// whose nested folder lies inside the downloads (no "." or ".." among
    /// its parts) moves to its folder in the form, once.
    nonisolated static func rescueNested(downloadsDir: URL, marked: Set<String>) {
        for itemId in marked.sorted() where itemId.contains("/") {
            let parts = itemId.split(separator: "/", omittingEmptySubsequences: true)
            guard parts.count > 1, !parts.contains(where: { $0 == "." || $0 == ".." }) else { continue }
            let nested = parts.reduce(downloadsDir) { $0.appendingPathComponent(String($1), isDirectory: true) }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: nested.path, isDirectory: &isDirectory), isDirectory.boolValue,
                  let target = directChild(downloadsDir.appendingPathComponent(folderName(of: itemId), isDirectory: true),
                                           of: downloadsDir),
                  !FileManager.default.fileExists(atPath: target.path) else { continue }
            do {
                try FileManager.default.moveItem(at: nested, to: target)
                // The id is marked: the scan finds the folder also when its file is not written.
                let settled = settle(target, for: itemId)
                // The folders the nested one lay in go when they hold nothing else.
                var parent = nested.deletingLastPathComponent()
                while parent.standardizedFileURL.path != downloadsDir.standardizedFileURL.path,
                      parent.standardizedFileURL.path.hasPrefix(downloadsDir.standardizedFileURL.path + "/"),
                      // bearable, because a folder that cannot be listed stays where it is
                      (try? FileManager.default.contentsOfDirectory(atPath: parent.path))?.isEmpty == true {
                    do { try FileManager.default.removeItem(at: parent) } catch {
                        Logger.library.error("DOWNLOADS emptied folder not removed: \(FailureReason.of(error), privacy: .public)")
                        break
                    }
                    parent = parent.deletingLastPathComponent()
                }
                Logger.library.notice("DOWNLOADS nested folder moved to its own name settled=\(settled) item=\(itemId, privacy: .private(mask: .hash))")
            } catch {
                Logger.library.error("DOWNLOADS nested folder not moved: \(FailureReason.of(error), privacy: .public)")
            }
        }
    }

    /// A move to a new id renames the folder, stores the mark under the new
    /// id and then writes that id into `.item-id`. When the app ended in
    /// between, the folder's name and its `.item-id` stand for two ids, and
    /// the one that is marked holds the download: the folder takes that
    /// one's name or carries its id. Two marks or none decide nothing, and
    /// the folder stays as it is.
    nonisolated static func joinCutOffMoves(downloadsDir: URL, marked: Set<String>) {
        let known = knownFolders(of: marked)
        let dirs: [URL]
        do {
            dirs = try FileManager.default.contentsOfDirectory(at: downloadsDir, includingPropertiesForKeys: nil)
        } catch {
            Logger.library.error("DOWNLOADS cut off moves not looked for: \(FailureReason.of(error), privacy: .public)")
            return
        }
        for dir in dirs {
            let file = dir.appendingPathComponent(idFileName)
            guard FileManager.default.fileExists(atPath: file.path), let carried = readIdFile(file),
                  folderName(of: carried) != dir.lastPathComponent else { continue }
            let named = known[dir.lastPathComponent]
            if let named, !marked.contains(carried) {
                let settled = settle(dir, for: named)
                Logger.library.notice("DOWNLOADS cut off move ended settled=\(settled) item=\(LogId.of(named), privacy: .public)")
            } else if named == nil, marked.contains(carried) {
                let target = downloadsDir.appendingPathComponent(folderName(of: carried), isDirectory: true)
                guard !FileManager.default.fileExists(atPath: target.path) else { continue }
                do {
                    try FileManager.default.moveItem(at: dir, to: target)
                    Logger.library.notice("DOWNLOADS cut off move taken back item=\(LogId.of(carried), privacy: .public)")
                } catch {
                    Logger.library.error("DOWNLOADS cut off move not taken back: \(FailureReason.of(error), privacy: .public)")
                }
            }
        }
    }

    /// The files directly in a download folder and their bytes; the hidden
    /// `.item-id` is no part of the download.
    nonisolated static func folderContents(_ dir: URL) -> (files: Int, bytes: Int64) {
        contents(of: folderFiles(dir))
    }

    /// The number and bytes of a folder's files as `folderFiles` lists them.
    nonisolated static func contents(of files: [URL]) -> (files: Int, bytes: Int64) {
        let bytes = files.reduce(Int64(0)) { sum, url in
            // bearable, because a size that cannot be read only makes the shown sum smaller
            sum + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        return (files.count, bytes)
    }

    /// When a download folder last changed, read from the disk now (a fresh
    /// URL, so no cached value); nil when it cannot be read.
    nonisolated static func lastChanged(_ dir: URL) -> Date? {
        // bearable, because a missing age decides nothing (`remnantClears`)
        (try? URL(fileURLWithPath: dir.path).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    /// How long an unfinished download is kept for a resume.
    nonisolated static let remnantKeepSeconds: TimeInterval = 7 * 24 * 3600

    /// Whether an unfinished download folder is cleared at the start: the
    /// marks were read, there is no mark of a complete download, nothing runs
    /// or is paused for it in this session, and it is untouched for seven
    /// days. Marks not read make every complete download look unfinished,
    /// so then nothing is cleared; a folder whose last change is unknown
    /// stays too: no age, no verdict.
    nonisolated static func remnantClears(marksRead: Bool, complete: Bool, active: Bool,
                                          changed: Date?, now: Date) -> Bool {
        guard marksRead, !complete, !active, let changed else { return false }
        return now.timeIntervalSince(changed) >= remnantKeepSeconds
    }

    /// Whether a download runs, is paused or is being resumed for this item
    /// in this session. A resume clears `phase` before its download starts
    /// while `controls` stands, so both are asked.
    private func downloadHolds(_ itemId: String) -> Bool {
        phase[itemId] != nil || controls[itemId] != nil
    }

    /// The remnants of the start scan that are old enough go through the one
    /// delete of the downloads, with a line per folder: its size and file
    /// count tell a complete download that lost its mark from a remnant.
    /// The scan's age only picks the candidates: a folder can change between
    /// the scan and now, so the age that decides is read when clearing.
    /// `marksRead`: whether every mark was read when the walk began.
    private func clearOldRemnants(_ remnants: [String: Date], marksRead: Bool, now: Date) {
        let marksRead = marksRead && !startIncomplete
        var old: [String: Date] = [:]
        for (itemId, scanned) in remnants
        where Self.remnantClears(marksRead: marksRead, complete: false, active: false, changed: scanned, now: now) {
            let changed = itemDirectory(itemId).flatMap(Self.lastChanged)
            if Self.remnantClears(marksRead: marksRead, complete: details[itemId] != nil,
                                  active: downloadHolds(itemId), changed: changed, now: now),
               let changed {
                old[itemId] = changed
            }
        }
        guard !old.isEmpty else { return }
        for (itemId, changed) in old {
            let contents = itemDirectory(itemId).map(Self.folderContents) ?? (files: 0, bytes: 0)
            let days = Int(now.timeIntervalSince(changed) / 86_400)
            Logger.library.notice("DOWNLOADS remnant cleared item=\(itemId, privacy: .private(mask: .hash)) files=\(contents.files) bytes=\(contents.bytes) untouched=\(days)d")
        }
        deleteDownloads(Set(old.keys))
    }

    #if DEBUG
    /// For witnesses: a download held as between a resume and its start
    /// (`controls` stands, `phase` is clear), and the clearing of the start
    /// scan run on remnants handed in.
    func _testHoldAsResuming(_ detail: LibraryItemDetail) { controls[detail.id] = DownloadControl(detail: detail) }
    /// For witnesses: a download paused with the source it began with.
    func _testHoldAsPaused(_ detail: LibraryItemDetail, provider: (any AudioProvider)?) {
        controls[detail.id] = DownloadControl(detail: detail, provider: provider)
        phase[detail.id] = .paused(0)
    }
    func _testClearRemnants(_ remnants: [String: Date], marksRead: Bool? = nil, now: Date) {
        clearOldRemnants(remnants, marksRead: marksRead ?? !startIncomplete, now: now)
    }
    /// For witnesses: whether the running transfer may go over cellular;
    /// nil without one.
    func _testAllowsCellular(_ itemId: String) -> Bool? {
        controls[itemId]?.currentTask?.originalRequest?.allowsCellularAccess
    }
    /// For witnesses: whether the running download may go over cellular,
    /// also before its transfer; nil without one.
    func _testMayUseCellular(_ itemId: String) -> Bool? { controls[itemId].map { !$0.wifiOnly } }
    /// For witnesses: whether the running transfer may go over the hotspot
    /// of a phone; nil without one.
    func _testAllowsHotspot(_ itemId: String) -> Bool? {
        controls[itemId]?.currentTask?.originalRequest?.allowsExpensiveNetworkAccess
    }
    /// For witnesses: a download held as running, without a transfer or
    /// with one handed in that never started.
    func _testHoldAsDownloading(_ detail: LibraryItemDetail, provider: (any AudioProvider)?,
                                task: URLSessionDownloadTask? = nil) {
        var control = DownloadControl(detail: detail, provider: provider)
        control.currentTask = task
        controls[detail.id] = control
        phase[detail.id] = .downloading(0)
    }
    #endif

    /// The size of every download, measured on the disk, and their sum. Run
    /// after every way that changes a download's files, so `sizeByItem` is
    /// the disk's answer and no view has to walk a folder while it renders.
    private func recalculateTotalSize() {
        sizeMeasurements += 1
        stock.setSizes(Dictionary(uniqueKeysWithValues: downloadedItemIds.map { ($0, downloadSize(forItemId: $0)) }))
    }

    /// How often the sizes were measured, for the witnesses: a pass that
    /// moved no complete download measures nothing.
    private(set) var sizeMeasurements = 0

    /// Free space iOS would grant for user-important data (more generous
    /// than plain free space. Includes purgeable caches). The download while
    /// listening keeps its reserve by it (`AudiobookPreloader`).
    func freeDiskBytes() -> Int64? {
        // bearable, because nil says the space is unknown, and each caller decides for that
        let values = try? downloadsDirectory.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey]
        )
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// The folder of a download, always directly in the downloads (`folder(of:in:)`).
    private func itemDirectory(_ itemId: String) -> URL? {
        Self.folder(of: itemId, in: downloadsDirectory)
    }

    // (The startup scan lives in `scanDownloads` above. Each title has its
    // own folder, named by `folderName` and carrying its id in `.item-id`.)

    /// Can this play without a network? The name says „downloaded", the
    /// question is OFFLINE AVAILABILITY, and the two are not the same: an
    /// imported local file is available offline and was never downloaded.
    /// For the other question ask `isDeletableDownload`.
    func isDownloaded(itemId: String) -> Bool {
        // A chapter entry lies here when its book does.
        if let entry = ItemNamespace.chapterEntry(itemId) { return isDownloaded(itemId: entry.bookId) }
        // Offline available is what LIES here: an own file, or a completed
        // download. The rule used to read "cannot be downloaded, therefore
        // already here". Which is true for local files and false for every
        // stream. Catalogue items and radio carry no download capability
        // either, so they counted as offline available while nothing of them
        // plays without a network.
        if source(of: itemId).capabilities.contains(.alwaysLocal) { return true }
        // A download made under another music server is another title's
        // file: it is not here for this server (`MusicServerStampBook`).
        if MusicServerStampBook.isElsewhere(itemId, kind: .download) { return false }
        // A server song that lies here as a track of a downloaded album or
        // playlist is here too. The player and the tile both ask this line.
        if songPlace(itemId) != nil { return true }
        return downloadedItemIds.contains(itemId)
    }

    /// Did WE fetch this, so that deleting it frees space and gives something
    /// back? The question every „Delete Download" control has to ask.
    ///
    /// Six of them asked `isDownloaded` instead, which is true for an
    /// imported local file as well. On such a book the menu offered „Delete
    /// Download", the tap removed a `Downloads/` folder that never existed,
    /// the entry stayed, the control stayed, and nothing said a word. No file
    /// was lost (local audio lives in `LocalAudio/`, downloads in
    /// `Downloads/`), but a destructive control that does nothing and reports
    /// nothing is exactly what rule 3 forbids.
    ///
    /// Deliberately NOT „is it downloaded": the difference to the predicate
    /// above is the whole reason this exists, and a reader has to see it.
    func isDeletableDownload(itemId: String) -> Bool {
        downloadedItemIds.contains(itemId)
    }

    func isDownloading(itemId: String) -> Bool {
        if case .downloading = phase[itemId] { return true }
        return false
    }

    /// The phase of a download, running, paused or failed; nil without one.
    func downloadPhase(itemId: String) -> DownloadPhase? { phase[itemId] }

    /// True if an incomplete download folder exists (aborted/failed earlier).
    /// A new download will only fetch the missing files.
    func hasPartialDownload(itemId: String) -> Bool {
        guard !downloadedItemIds.contains(itemId), let dir = itemDirectory(itemId) else { return false }
        return !Self.folderFiles(dir).isEmpty
    }

    /// Downloads paused by hand. The phase lives in memory; this lasts a
    /// start, so the automatic run leaves a paused episode until the person
    /// resumes, cancels or deletes it. This device's own record.
    static let pausedByHandKey = "downloadsPausedByHand"
    static var pausedByHand: Set<String> {
        get { Set(AppStorageKeys.stringArray(pausedByHandKey) ?? []) }
        set { AppStorageKeys.set(Array(newValue), for: pausedByHandKey) }
    }

    /// A download by hand that failed: the person wanted the episode, and
    /// the automatic run may fetch it (`PodcastAutoDownloadRules.takes`).
    /// Set by the ways by hand after a failure (`noteOutcomeByHand`); gone
    /// with a new start, a finished download, a pause, a cancel and a
    /// delete. This device's own record, read like the pause.
    static let failedByHandKey = "downloadsFailedByHand"
    static var failedByHand: Set<String> {
        get { Set(AppStorageKeys.stringArray(failedByHandKey) ?? []) }
        set { AppStorageKeys.set(Array(newValue), for: failedByHandKey) }
    }

    /// Pause: cancel the current track transfer, keeping resume data.
    func pauseDownload(itemId: String) {
        guard case .downloading = phase[itemId], var control = controls[itemId] else { return }
        Self.pausedByHand.insert(itemId)
        Self.failedByHand.remove(itemId)
        control.pendingPause = true
        controls[itemId] = control
        control.currentTask?.cancel { _ in /* resume data arrives via delegate */ }
    }

    /// Resume a paused download (continues mid-file via resume data). The
    /// resume's task is handed back (nil when nothing resumes): a witness
    /// waits for it instead of a time; the app does not.
    @discardableResult
    func resumeDownload(itemId: String) -> Task<Void, Never>? {
        guard case .paused = phase[itemId], let control = controls[itemId] else { return nil }
        Self.pausedByHand.remove(itemId)
        guard let provider = control.provider else {
            // The source this download began with is gone: the title says
            // so instead of staying paused without a way on.
            Logger.library.notice("DOWNLOAD resume without its source: \(LogId.of(itemId), privacy: .public)")
            controls[itemId] = nil
            phase[itemId] = .failed(String(localized: "Not available on this device: the source is not set up here"))
            return nil
        }
        // Clear the paused phase so the isDownloading guard lets us restart.
        let paused = phase[itemId]
        phase[itemId] = nil
        AudiobookPreloader.disown([itemId])
        // The kind recorded at the start carries over; resuming names none.
        return Task {
            // Another account by now: its server would be asked for the
            // title of the one before. The loaded tracks stay.
            guard control.accounts.hold(for: itemId) else {
                Logger.library.notice("DOWNLOAD not resumed, its account was left: \(LogId.of(itemId), privacy: .public)")
                controls[itemId] = nil
                return
            }
            let ran = await download(item: control.detail, provider: provider, kind: kinds[itemId])
            noteOutcomeByHand(itemId)
            // A resume that sent nothing (the sign-in cannot be read now)
            // stays the pause it was: without a phase the title showed
            // nothing while its control, with the resume data, stood.
            if !ran, phase[itemId] == nil, controls[itemId] != nil, !downloadedItemIds.contains(itemId) {
                phase[itemId] = paused
            }
        }
    }

    /// Abort: stop the transfer, keep completed tracks (a later download
    /// fetches only the missing files), clear the visible state.
    func cancelDownload(itemId: String) {
        Self.pausedByHand.remove(itemId)
        Self.failedByHand.remove(itemId)
        guard var control = controls[itemId] else {
            phase[itemId] = nil
            return
        }
        switch phase[itemId] {
        case .failed where control.currentTask != nil, .downloading, nil:
            // Also a transfer that runs behind a failure: it answers the cancel.
            control.pendingCancel = true
            controls[itemId] = control
            control.currentTask?.cancel()
        case .paused, .failed:
            // Nothing in flight that would answer the cancel. Clear state
            // directly, or the next start only clears it and loads nothing.
            controls[itemId] = nil
            phase[itemId] = nil
        }
    }

    /// All locally downloaded audio files of a book, sorted by track order
    /// (filename = track index). Preferred by the player to avoid streaming (and
    /// thus latency/data volume).
    /// Strict per-track lookup: filename base MUST be the track index.
    /// Positional sorting silently mapped the wrong files to tracks as soon
    /// as the folder contained anything unexpected (duplicate extensions
    /// after a server rescan, hidden files). Track 0 became junk and
    /// playback failed silently.
    nonisolated private static func trackMap(in dir: URL) -> [Int: URL] {
        var map: [Int: URL] = [:]
        for file in folderFiles(dir) {
            guard let index = Int(file.deletingPathExtension().lastPathComponent) else { continue }
            // Corruption guard + extension repair: reject non-audio garbage,
            // and rename files whose extension lies about the container.
            guard let playable = Self.repairedAudioURL(file) else { continue }
            let file = playable
            // Duplicate variants (e.g. 3.mp3 + 3.m4b): keep the newest.
            if let existing = map[index] {
                if (lastChanged(file) ?? .distantPast) > (lastChanged(existing) ?? .distantPast) { map[index] = file }
            } else {
                map[index] = file
            }
        }
        return map
    }

    /// Magic-byte sniff: real container type of the file, nil if it is no
    /// plausible audio at all (HTML/JSON error pages, any size).
    /// An ID3 tag says NOTHING about the codec. It can prefix MP3 *or*
    /// ADTS-AAC. Skip the tag and classify the first real frame header
    /// (layer bits 00 = ADTS/AAC, otherwise MPEG audio = mp3).
    // internal (not private): unit-tested with synthetic byte patterns.
    nonisolated static func sniffedAudioExtension(_ url: URL) -> String? {
        if case .audio(let ext) = sniffAudio(url) { return ext }
        return nil
    }

    /// What the first bytes of a file say: its audio container, no audio at
    /// all, or nothing, because the file could not be read. A read that
    /// fails is no verdict about the file.
    nonisolated enum AudioSniff: Equatable {
        case audio(String)
        case notAudio
        case unreadable
    }

    nonisolated static func sniffAudio(_ url: URL) -> AudioSniff {
        let handle: FileHandle
        let head: Data
        do {
            handle = try FileHandle(forReadingFrom: url)
            head = try handle.read(upToCount: 12) ?? Data()
        } catch {
            return .unreadable
        }
        // bearable, because the bytes are read and the handle ends with its owner
        defer { try? handle.close() }
        guard head.count >= 4 else { return .notAudio }
        let b = [UInt8](head)
        // MP4/M4A/M4B: "ftyp" at offset 4
        if head.count >= 8, b[4] == 0x66, b[5] == 0x74, b[6] == 0x79, b[7] == 0x70 { return .audio("m4b") }
        if Array(b[0..<4]) == [0x66, 0x4C, 0x61, 0x43] { return .audio("flac") }
        if Array(b[0..<4]) == [0x4F, 0x67, 0x67, 0x53] { return .audio("ogg") }
        if Array(b[0..<4]) == [0x52, 0x49, 0x46, 0x46] { return .audio("wav") }
        if Array(b[0..<4]) == [0x46, 0x4F, 0x52, 0x4D] { return .audio("aiff") }
        if Array(b[0..<4]) == [0x63, 0x61, 0x66, 0x66] { return .audio("caf") }
        // ID3v2 tags, some files carry more than one; the frame header follows
        // the last. More than eight in a row are no tags.
        var frame = b
        var offset: UInt64 = 0
        for _ in 0..<8 {
            guard let size = id3TagSize(frame) else { break }
            offset += UInt64(size)
            do {
                try handle.seek(toOffset: offset)
                frame = [UInt8](try handle.read(upToCount: 10) ?? Data())
            } catch {
                return .unreadable
            }
        }
        return classifyFrameSync(frame).map { .audio($0) } ?? .notAudio
    }

    /// The bytes an ID3v2 tag at the start of `b` takes, its head included
    /// (syncsafe size at bytes 6-9); nil without a tag there.
    nonisolated private static func id3TagSize(_ b: [UInt8]) -> Int? {
        guard b.count >= 10, b[0] == 0x49, b[1] == 0x44, b[2] == 0x33 else { return nil }
        return 10 + ((Int(b[6]) << 21) | (Int(b[7]) << 14) | (Int(b[8]) << 7) | Int(b[9]))
    }

    /// 0xFFEx/Fx sync word: layer bits 00 → ADTS (AAC), else MPEG audio.
    /// FF FE is the mark of a text of two bytes a letter and counts as one. As a frame it
    /// would be Layer I with a checksum, which is refused with it.
    nonisolated static func classifyFrameSync(_ b: [UInt8]) -> String? {
        guard b.count >= 2, b[0] == 0xFF, (b[1] & 0xE0) == 0xE0, b[1] != 0xFE else { return nil }
        return (b[1] & 0x06) == 0 ? "aac" : "mp3"
    }

    /// The extension MUST match the real container: for local file URLs
    /// AVFoundation trusts the extension. An MP3 stored as ".m4b" (ABS
    /// content URLs often carry no extension, the download defaulted to m4b)
    /// fails to parse (-12864) and plays silence. Renames if needed and
    /// returns the playable URL; nil for non-audio garbage. A file that
    /// cannot be read keeps its name and stays: the folder's self-heal
    /// removes what is not in the track map, and a read error must never
    /// make a good track garbage.
    nonisolated static func repairedAudioURL(_ url: URL) -> URL? {
        let real: String
        switch sniffAudio(url) {
        case .audio(let ext): real = ext
        case .notAudio: return nil
        case .unreadable:
            Logger.library.error("DOWNLOAD sniff unreadable file=\(url.lastPathComponent, privacy: .public), kept as it is")
            return url
        }
        // mp4-family extensions are interchangeable for the parser.
        let mp4Family = ["m4b", "m4a", "mp4"]
        let current = url.pathExtension.lowercased()
        if current == real || (mp4Family.contains(current) && real == "m4b") { return url }
        let target = url.deletingPathExtension().appendingPathExtension(real)
        if FileManager.default.fileExists(atPath: target.path) {
            // bearable, because the move below then fails and says so
            try? FileManager.default.removeItem(at: target)
        }
        do {
            try FileManager.default.moveItem(at: url, to: target)
            return target
        } catch {
            Logger.library.error("DOWNLOADS file kept under its old ending, the rename failed: \(FailureReason.of(error), privacy: .public)")
            return url
        }
    }

    /// Local audio files of a COMPLETE download, keyed by track index. A
    /// server song held in another download gets its one file as track 0.
    /// The files of another music server's title are none of this one's.
    func localTrackMap(forItemId itemId: String) -> [Int: URL] {
        if MusicServerStampBook.isElsewhere(itemId, kind: .download) { return [:] }
        if downloadedItemIds.contains(itemId) { return itemDirectory(itemId).map(Self.trackMap) ?? [:] }
        guard let place = songPlace(itemId), let dir = itemDirectory(place.downloadId),
              let file = Self.trackMap(in: dir)[place.trackIndex] else { return [:] }
        return [0: file]
    }

    /// Cached book details (chapters, duration, tracks) for the offline case.
    /// Loaded when the server is unreachable but the book was downloaded locally.
    /// A server song held in another download gets its one-track detail cut
    /// from that download's.
    func loadCachedDetail(forItemId itemId: String) -> LibraryItemDetail? {
        if MusicServerStampBook.isElsewhere(itemId, kind: .download) { return nil }
        if let own = details[itemId] { return own }
        guard let place = songPlace(itemId), let holder = details[place.downloadId] else { return nil }
        return SongInDownload.detail(songId: itemId, place: place, in: holder)
    }

    /// Where a server song lies inside a complete download of today's music
    /// server, if it does. The index is rebuilt when the set of complete downloads changes, which is
    /// also when a detail arrives or leaves (`saveDetail` precedes the mark),
    /// and when `rekey` rewrites the songs of a download that stays.
    private func songPlace(_ itemId: String) -> SongInDownload.Place? {
        guard ItemNamespace.isServerSong(itemId) else { return nil }
        let downloaded = downloadedItemIds
        if songIndexFor != downloaded {
            songIndex = SongInDownload.index(details: details, downloaded: downloaded)
            songIndexFor = downloaded
        }
        return songIndex[itemId].flatMap {
            MusicServerStampBook.isElsewhere($0.downloadId, kind: .download) ? nil : $0
        }
    }
    private var songIndex: [String: SongInDownload.Place] = [:]
    private var songIndexFor: Set<String>?

    /// What of several ids is here, by the one rule per id. For a tile that
    /// stands for more than one download (a Mär playlist); asked by views
    /// that observe `stock` themselves.
    func downloadState(of ids: [String]) -> PlaylistPresentation.DownloadState {
        PlaylistPresentation.downloadState(downloaded: ids.map { isDownloaded(itemId: $0) })
    }

    /// The cached detail is the START SOURCE of a
    /// downloaded book. And it was written exactly ONCE, at download time.
    /// Its progress therefore stayed frozen at whatever it was back then,
    /// forever. Generated data must not freeze a derived value. The flushed
    /// witness fixed only the case where THIS
    /// device pushed; a book downloaded here and listened to on ANOTHER
    /// device has no witness at all and still opened at 0 offline.
    ///
    /// Only the progress field is rewritten, deliberately: chapters, tracks
    /// and duration are the reason this file exists, and a partial answer
    /// must never shrink them.
    func updateCachedProgress(itemId: String, progress: MediaProgress) async {
        guard downloadedItemIds.contains(itemId),
              let existing = details[itemId] else { return }
        await saveDetail(LibraryItemDetail(id: existing.id, media: existing.media,
                                           userMediaProgress: progress))
    }

    /// The places the server named for the downloaded books `owns` names are
    /// of a user who left. The next answer of the server names those of the
    /// one signed in; until then the stock alone begins such a book.
    func forgetPlaces(of owns: (String) -> Bool) async {
        await ensureScanned()
        let theirs = details.filter { owns($0.key) && $0.value.userMediaProgress != nil }
        guard !theirs.isEmpty else { return }
        for (id, detail) in theirs {
            details[id] = LibraryItemDetail(id: detail.id, media: detail.media, userMediaProgress: nil)
        }
        keeper.write(emptying: .refused) { [weak self] in self?.details }
        await keeper.awaitPendingWrites()
    }

    /// The row is the mark of a complete download and the offline start
    /// source; the memory answers at once, the keeper writes the diff and
    /// logs a failure, and the next download writes the row again. The call
    /// returns only once the row has landed: a download counts as finished
    /// after its mark is on disk, or a kill between the last track and the
    /// write would leave a complete folder without a mark, counted as an
    /// aborted remnant at the next start. The register in `RowKeepers`
    /// covers the way into the background; this covers the kill after it.
    private func saveDetail(_ detail: LibraryItemDetail) async {
        details[detail.id] = detail
        keeper.write(emptying: .refused) { [weak self] in self?.details }
        await keeper.awaitPendingWrites()
    }

    /// Waits for every queued write of the rows (tests, teardown).
    func awaitPendingWrites() async {
        await keeper.awaitPendingWrites()
    }

    /// Downloads all tracks of a book (one for M4B books, several for multi-file
    /// books). Sequentially, with overall progress weighted across all tracks.
    /// Fetch an item's detail from ITS OWN source and start the download.
    ///
    /// Six surfaces wrote these three steps by hand, and they did not agree.
    /// Two asked the player coordinator for a provider, which answers for the
    /// library and not for the item, so an entry from another source got the
    /// wrong one. And all six swallowed a failed fetch with `try?` and a
    /// return: the button did nothing and said nothing, while the automatic
    /// download loop right next door caught the error and reported it.
    ///
    /// The failure travels the way every other download failure does, through
    /// `phase`, so every surface that already shows a download state shows
    /// this one too. No new channel for a case that has one.
    ///
    /// A button is the way by hand, so it ends a pause before the fetch, also
    /// when the fetch then fails: the page offers „Download“ either way, and
    /// a pause left standing would keep the automatic download from the title
    /// for good. `provider` is the item's own source; nil asks `source(of:)`.
    func startDownload(itemId: String, kind: DownloadKind, provider: (any AudioProvider)? = nil) async {
        let provider = provider ?? source(of: itemId)
        endPauseByHand(itemId)
        let accounts = Accounts()
        do {
            let detail = try await provider.fetchItemDetail(itemId: itemId)
            guard accounts.hold(for: itemId) else {
                Logger.library.notice("DOWNLOAD not begun, its account was left: \(LogId.of(itemId), privacy: .public)")
                return
            }
            await downloadByHand(item: detail, provider: provider, kind: kind)
        } catch {
            // The tap was the former account's: the next one sees no failure of it.
            guard accounts.hold(for: itemId) else { return }
            phase[itemId] = .failed(Self.failureSentence(for: error))
            noteOutcomeByHand(itemId)
            Logger.library.error("DOWNLOAD detail fetch failed for \(LogId.of(itemId), privacy: .public): \(FailureReason.of(error), privacy: .public)")
        }
    }

    /// The detail a download keeps for offline: never one with estimated
    /// durations. It reads the real ones first; when they cannot be read the
    /// download fails with Gutenberg's sentence, its files stay, and the next
    /// download asks again.
    static func detailToKeep(_ item: LibraryItemDetail, provider: any AudioProvider) async throws -> LibraryItemDetail {
        guard provider.estimatesDurations(itemId: item.id, beforeTrack: .max) else { return item }
        guard await provider.resolveDurations(itemId: item.id) else {
            Logger.library.error("DOWNLOADS real durations unread, the detail is not kept")
            throw GutenbergUnavailable()
        }
        return try await provider.fetchItemDetail(itemId: item.id)
    }

    /// A download a person started with a button: after a start the paused
    /// phase is gone and the page offers „Download“, so this is the resume
    /// then, and the pause is over. An automatism goes `download(item:)`,
    /// which leaves a pause by hand standing.
    @discardableResult
    func downloadByHand(item: LibraryItemDetail, provider: any AudioProvider, kind: DownloadKind?) async -> Bool {
        endPauseByHand(item.id)
        let began = await download(item: item, provider: provider, kind: kind)
        noteOutcomeByHand(item.id)
        return began
    }

    /// The one place a start by hand ends a pause by hand. What the person
    /// starts is theirs from here on, also when an automatic run began it.
    func endPauseByHand(_ itemId: String) {
        Self.pausedByHand.remove(itemId)
        AudiobookPreloader.disown([itemId])
    }

    /// After a way by hand: a failure leaves the mark for the automatic run.
    func noteOutcomeByHand(_ itemId: String) {
        if case .failed = phase[itemId] { Self.failedByHand.insert(itemId) }
    }

    /// A download over any network.
    @discardableResult
    func download(item: LibraryItemDetail, provider: any AudioProvider, kind: DownloadKind?) async -> Bool {
        await download(item: item, provider: provider, kind: kind, wifiOnly: false)
    }

    /// Fetches the tracks a downloaded title lacks, for the player that found
    /// them missing. Nobody asked for it, so it waits for a network where
    /// something may load by itself; until then those tracks stream, and
    /// the next start of the title asks again.
    @discardableResult
    func fetchMissing(item: LibraryItemDetail, provider: any AudioProvider) async -> Bool {
        guard await onWiFi() else {
            Logger.library.notice("DOWNLOAD missing tracks wait for Wi-Fi: \(LogId.of(item.id), privacy: .public)")
            return false
        }
        return await download(item: item, provider: provider, kind: nil, wifiOnly: true)
    }

    /// `kind` is the kind the surface that starts the download shows the
    /// title as. `nil` only where no surface is involved (the player healing
    /// its own tracks); such a download is left out of every deletion per
    /// kind and falls only with its own delete or with deleting everything.
    ///
    /// Returns whether this call began the download: true once it set the
    /// phase to downloading, also when the transfer fails afterwards; false
    /// on every return before that, where it began nothing.
    ///
    /// `wifiOnly` is for an automatism that promises Wi-Fi: its transfers
    /// never go over cellular, also when the device leaves the Wi-Fi in the
    /// middle, and one that stands still without Wi-Fi is held like a pause.
    @discardableResult
    func download(item: LibraryItemDetail, provider: any AudioProvider, kind: DownloadKind?,
                  wifiOnly: Bool) async -> Bool {
        guard !isDownloading(itemId: item.id) else { return false }
        // The offer asks the same question; a way past it (a self-heal, an
        // automatism) still takes no copy the source's rights do not allow.
        guard provider.mayKeep(itemId: item.id) else {
            Logger.library.notice("DOWNLOAD not taken, the source may not keep this title: \(LogId.of(item.id), privacy: .public)")
            return false
        }
        // A finished download of another music server lies under this id
        // (`MusicServerStampBook`): a tap of the person takes its place, what
        // loads by itself leaves it. Marks that are not read say nothing.
        let isOfAnother = !startIncomplete && (downloadedItemIds.contains(item.id) || details[item.id] != nil)
            && MusicServerStampBook.isElsewhere(item.id, kind: .download)
        if isOfAnother, kind == nil || wifiOnly {
            Logger.library.notice("DOWNLOAD not taken by itself, a download of another music server lies there: \(LogId.of(item.id), privacy: .public)")
            return false
        }
        if let kind, kinds[item.id] != kind {
            kinds[item.id] = kind
            writeKinds()
        }
        // The player's order (`ChapterModel.ordered`): download naming and
        // playback order must agree.
        let tracks = ChapterModel.ordered(item.media.tracks ?? [])
        guard !tracks.isEmpty else {
            phase[item.id] = .failed(String(localized: "No downloadable track found."))
            return false
        }

        let itemId = item.id
        guard let dir = itemDirectory(itemId) else {
            phase[itemId] = .failed(String(localized: "Download failed"))
            return false
        }
        // "Downloaded" alone is not enough: corrupted/undersized tracks are
        // excluded from the map, and every index must lie there by the one
        // count (`isComplete`). A re-download run replaces exactly those.
        if !isOfAnother, downloadedItemIds.contains(itemId),
           Self.isComplete(trackCount: tracks.count, present: Set(Self.trackMap(in: dir).keys)) {
            return false
        }
        // A sign-in the tracks need that cannot be read now sends nothing
        // without it, and nothing failed: no request, no phase. A later
        // start asks again; the automatic run picks every episode it wants
        // that is not on the disk.
        guard provider.streamAuthHeaders(forItemId: itemId) != nil else {
            Logger.library.notice("DOWNLOAD waits, the sign-in cannot be read now: \(LogId.of(itemId), privacy: .public)")
            return false
        }
        // Files of the same id from another music server are another title's:
        // they go, or the title would mix two (`MusicServerStampBook`). A
        // title with a mark of this server, or while the marks are not read,
        // keeps its files.
        let isKept = !isOfAnother && (downloadedItemIds.contains(itemId) || details[itemId] != nil || startIncomplete)
        let goes = !isKept && MusicServerStampBook.isElsewhere(itemId, kind: .download)
            && FileManager.default.fileExists(atPath: dir.path)
        // Fail fast when the disk clearly cannot hold the remaining tracks.
        // A mid-download abort would otherwise surface as a cryptic write
        // error. Tracks without size metadata are skipped in the sum; 200 MB
        // margin keeps the system from running into its own low-space state.
        let alreadyPresent = goes ? [:] : Self.trackMap(in: dir)
        let freed = goes ? Self.folderFiles(dir).compactMap { TrackFileSize.bytes(at: $0) }.reduce(0, +) : 0
        let missingBytes = tracks.enumerated()
            .filter { alreadyPresent[$0.offset] == nil }
            .compactMap { $0.element.metadata?.size }
            .reduce(Int64(0), +)
        if missingBytes > 0, let free = freeDiskBytes(),
           free + freed < missingBytes + 200 * 1024 * 1024 {
            phase[itemId] = .failed(String(localized: "Not enough free storage for this download."))
            return false
        }
        // Only once the new download may begin.
        if goes {
            Logger.library.notice("DOWNLOAD files of another music server go item=\(itemId, privacy: .private(mask: .hash)) finished=\(isOfAnother)")
            do { try FileManager.default.removeItem(at: dir) } catch {
                Logger.library.error("DOWNLOADS folder not removed: \(FailureReason.of(error), privacy: .public)")
                phase[itemId] = .failed(String(localized: "Download failed"))
                return false
            }
        }
        if isOfAnother { dropMark(itemId) }

        // An older folder named by the id keeps its form; a new one carries
        // its id, and a folder that cannot carry it is no place to load into.
        // A folder left by a move that was cut off still carries the former
        // id, and the next start would refuse it.
        if dir.lastPathComponent == Self.folderName(of: itemId) {
            let idFile = dir.appendingPathComponent(Self.idFileName)
            if !FileManager.default.fileExists(atPath: idFile.path) || Self.readIdFile(idFile) != itemId,
               !Self.settle(dir, for: itemId) {
                phase[itemId] = .failed(String(localized: "Download failed"))
                return false
            }
        } else if !FileManager.default.fileExists(atPath: dir.path) {
            // The first track's move into the folder fails on its own and
            // fails the download; the line says why the folder is missing.
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            } catch {
                Logger.library.error("DOWNLOADS folder not made: \(FailureReason.of(error), privacy: .public)")
            }
        }

        // What an account before left held here is not this start's: its
        // resume data goes on with its access.
        if let held = controls[itemId], !held.pendingCancel, !held.accounts.hold(for: itemId) { controls[itemId] = nil }
        // Carry mid-file resume data over from a pause. Used once, and ONLY
        // for the exact track it was captured from (see resumeTrackIndex).
        var carriedResumeData = controls[itemId]?.wifiOnly == wifiOnly ? controls[itemId]?.resumeData : nil
        let carriedResumeIndex = controls[itemId]?.resumeTrackIndex
        // A cancel that met the control before any transfer (a server left
        // between a resume and this start) ends the download here; a fresh
        // control would drop it and ask the source of the left server.
        if controls[itemId]?.pendingCancel == true {
            Logger.library.notice("DOWNLOAD cancelled before its start: \(LogId.of(itemId), privacy: .public)")
            controls[itemId] = nil
            phase[itemId] = nil
            return false
        }
        controls[itemId] = DownloadControl(detail: item, provider: provider, wifiOnly: wifiOnly)
        phase[itemId] = .downloading(0)
        // Its parts belong to this server from their first byte on.
        if !isKept { MusicServerStampBook.stamp(itemId, kind: .download) }
        // A new start: an earlier failure by hand is over.
        Self.failedByHand.remove(itemId)

        let perTrackWeight = 1.0 / Double(tracks.count)
        var completedFraction: Double = 0
        // Index-keyed presence check: a track counts as present no matter
        // which extension an earlier attempt used.
        let existingTracks = Self.trackMap(in: dir)

        do {
            for (index, track) in tracks.enumerated() {
                // Pause/cancel can be requested before the current task handle
                // is known or exactly between two tracks. Honor it here, not
                // only via the in-flight task cancellation.
                if endsNow(itemId) || controls[itemId]?.pendingPause == true {
                    throw DownloadCancelledError(resumeData: nil)
                }
                guard let remoteURL = provider.streamURL(forContentPath: track.contentUrl) else { continue }
                let ext = remoteURL.pathExtension.isEmpty ? "m4b" : remoteURL.pathExtension
                let destination = dir.appendingPathComponent("\(index).\(ext)")
                let stated = TrackFileSize.stated(
                    track.metadata?.size, downloadsTheOriginalFile: provider.capabilities.contains(.downloadsTheOriginalFile))
                // A source that may transcode holds the file to its size only
                // once the answer shows the original (Subsonic states a type).
                let claim = stated == nil
                    ? TrackFileSize.claim(size: track.metadata?.size, contentType: track.metadata?.contentType) : nil

                // Resume-by-skip: tracks from an earlier attempt are kept,
                // unless one holds fewer bytes than its source states; that
                // one is loaded again.
                if let existing = existingTracks[index] {
                    let bytes = TrackFileSize.bytes(at: existing)
                    let verdict = TrackFileSize.verdict(bytes: bytes, stated: stated)
                    if verdict == .short {
                        Logger.library.error("DOWNLOAD resume short track=\(index) bytes=\(bytes ?? 0) stated=\(stated ?? 0), loaded again")
                        // bearable, because the new download replaces the file and a file left here is held to its size again before it plays
                        try? FileManager.default.removeItem(at: existing)
                    } else {
                        // A size that cannot be read is no verdict: the track stays.
                        if verdict == .unread {
                            Logger.library.error("DOWNLOAD resume size unread track=\(index) stated=\(stated ?? 0), kept")
                        }
                        completedFraction += perTrackWeight
                        phase[itemId] = .downloading(completedFraction)
                        continue
                    }
                }

                var request = URLRequest(url: remoteURL)
                request.allowsCellularAccess = !wifiOnly
                // The hotspot of a phone is Wi-Fi to this device and mobile data to the phone.
                request.allowsExpensiveNetworkAccess = !wifiOnly
                // The headers for THIS address: a sign-in bound to a host
                // travels only there. A sign-in that stops being readable
                // between two tracks holds the download like a pause: the
                // track is not requested without it.
                guard let trackHeaders = provider.streamAuthHeaders(forItemId: itemId, to: remoteURL) else {
                    Logger.library.notice("DOWNLOAD holds, the sign-in cannot be read now: \(LogId.of(itemId), privacy: .public) track=\(index)")
                    throw DownloadCancelledError(resumeData: nil)
                }
                for (field, value) in trackHeaders {
                    request.setValue(value, forHTTPHeaderField: field)
                }

                let baseProgress = completedFraction
                // Resume data only for ITS track (a resumed transfer ignores the
                // request URL. Applied to another index it would store the
                // wrong audio under that file name).
                let resumeData = carriedResumeIndex == index ? carriedResumeData : nil
                if resumeData != nil { carriedResumeData = nil }
                controls[itemId]?.inFlightTrackIndex = index
                var asked = 0
                while true {
                    do {
                        try await (ownDownloader ?? FileDownloader.shared).download(
                            request: request,
                            to: destination,
                            resumeData: resumeData,
                            statedBytes: stated,
                            claim: claim,
                            // The manager running this loop takes its own reports
                            // and task, so a witness's manager sees them too.
                            onProgress: { [weak self] fraction in
                                Task { @MainActor in
                                    // -1 = indeterminate (no server size); pass the
                                    // sentinel through instead of scaling it.
                                    let value = fraction < 0 ? -1 : baseProgress + fraction * perTrackWeight
                                    self?.publishProgress(itemId: itemId, fraction: value)
                                }
                            },
                            onTask: { [weak self] task in
                                Task { @MainActor in self?.takeTask(task, for: itemId) }
                            }
                        )
                        break
                    } catch where FileDownloader.neverBegan(error) {
                        if await isConnected() { asked += 1 }
                        guard try await waitsForServer(itemId, asked: asked, wifiOnly: wifiOnly, resumeData: resumeData) else { throw error }
                    }
                }
                controls[itemId]?.currentTask = nil
                // The backup exclusion sits on the Downloads directory, once.

                completedFraction += perTrackWeight
                // The end of the track goes out through the rule, so the ring
                // does not wait for the next track's first piece.
                publishProgress(itemId: itemId, fraction: completedFraction, trackEnd: true)
            }

            // Loaded means every track lies here as audio under the ending of
            // its container (`trackMap` sets it right): a track the source
            // gave no address for, that did not land, or that is a page of
            // text makes the download fail, and the title does not count as
            // offline.
            let present = Self.trackMap(in: dir)
            guard Self.isComplete(trackCount: tracks.count, present: Set(present.keys)) else {
                Logger.library.error("DOWNLOADS incomplete tracks=\(tracks.count) present=\(present.count), not marked")
                throw URLError(.resourceUnavailable)
            }

            // Kept for offline only with real durations (`detailToKeep`).
            let item = try await Self.detailToKeep(item, provider: provider)
            if endsNow(itemId) { throw DownloadCancelledError(resumeData: nil) }
            // Save book details (chapters, duration, tracks) for real offline
            // opening. Without it even a downloaded book would still need a
            // server request on open. The row lands before anything below
            // runs; the cover persist can go to the network.
            await saveDetail(item)

            // Self-heal the folder: drop duplicate-extension leftovers and
            // foreign files so the strict index mapping stays unambiguous.
            let keep = Set(present.values.map(\.lastPathComponent))
            for file in Self.folderFiles(dir) where !keep.contains(file.lastPathComponent) {
                // bearable, because the track map leaves a file it does not name out of the title
                try? FileManager.default.removeItem(at: file)
            }

            // Persist the cover in both forms (`keptCoverURLs`). Survives iOS
            // cache purges offline. Both forms are remembered beside the
            // downloads (`noteSessionCovers`), so a later session or another
            // server's client still names them.
            let grid = provider.coverURL(forItemId: itemId)
            let large = provider.largeCoverURL(forItemId: itemId)
            for url in Self.keptCoverURLs(grid: grid, large: large) {
                await Artwork.persist(url)
            }
            // A cancel, a delete or a change of the account that came after
            // the last track, while the details and the covers were stored:
            // the mark goes again.
            if endsNow(itemId) {
                if !downloadedItemIds.contains(itemId), details.removeValue(forKey: itemId) != nil {
                    keeper.write(emptying: .allowed) { [weak self] in self?.details }
                }
                throw DownloadCancelledError(resumeData: nil)
            }
            noteSessionCovers(of: itemId, grid: grid, large: large)

            // Nothing waits since the question above: the server of now is
            // the one the files came from.
            MusicServerStampBook.stamp(itemId, kind: .download)
            downloadedItemIds.insert(itemId)
            // A finished download is no pause any more, and no failure.
            Self.pausedByHand.remove(itemId)
            Self.failedByHand.remove(itemId)
            phase[itemId] = nil
            controls[itemId] = nil
            lastPublishedFraction[itemId] = nil
            recalculateTotalSize()
        } catch let cancelled as DownloadCancelledError {
            let progress = phase[itemId]?.progress ?? 0
            if controls[itemId]?.pendingCancel == true {
                // Abort: clear visible state, keep completed tracks on disk.
                phase[itemId] = nil
                controls[itemId] = nil
                lastPublishedFraction[itemId] = nil
            } else {
                // Pause: remember resume data for a mid-file continuation.
                let inFlight = controls[itemId]?.inFlightTrackIndex
                controls[itemId]?.resumeData = cancelled.resumeData
                controls[itemId]?.resumeTrackIndex = inFlight
                controls[itemId]?.pendingPause = false
                phase[itemId] = .paused(progress)
                // Reset the coalescing anchor so the first ticks after a resume
                // are published again (purely visual).
                lastPublishedFraction[itemId] = nil
            }
        } catch {
            // Without Wi-Fi a transfer over Wi-Fi only that found no server
            // waits for the next run; with it that is a failure.
            var holds = false
            if wifiOnly, Self.foundNoServer(error) { holds = await !onWiFi() }
            // A cancel that met another failure of the transfer clears as a
            // cancel does: it showed failed, and its control with the cancel
            // stood, so the next tap on download did nothing once.
            if Self.failureClears(pendingCancel: endsNow(itemId)) {
                phase[itemId] = nil
                controls[itemId] = nil
                lastPublishedFraction[itemId] = nil
                return true
            }
            // Keep partial files: the next attempt fetches only missing tracks,
            // and a track that ended with resume data (a silent host, the
            // session's resource limit) continues at its byte, as after a pause.
            if let data = Self.resumeData(of: error) {
                let inFlight = controls[itemId]?.inFlightTrackIndex
                controls[itemId]?.resumeData = data
                controls[itemId]?.resumeTrackIndex = inFlight
            }
            phase[itemId] = holds
                ? .paused(phase[itemId]?.progress ?? 0) : .failed(Self.failureSentence(for: error))
            controls[itemId]?.currentTask = nil
            lastPublishedFraction[itemId] = nil
        }
        return true
    }

    /// Waits before a track is asked for again whose server had no answer to
    /// the question before the transfer (`DownloadRetry`): without a network
    /// until there is one. False where the download ends instead; one over
    /// Wi-Fi only is held for the next run then. A pause or a cancel ends the
    /// wait and keeps what a pause before it left.
    private func waitsForServer(_ itemId: String, asked: Int, wifiOnly: Bool, resumeData: Data?) async throws -> Bool {
        if wifiOnly, await !onWiFi() { return false }
        guard DownloadRetry.asksAgain(isConnected: await isConnected(), asked: asked) else { return false }
        Logger.library.notice("DOWNLOAD waits, its server could not be asked: \(LogId.of(itemId), privacy: .public) asked=\(asked)")
        repeat {
            await pausesBeforeAsking()
            if endsNow(itemId) || controls[itemId]?.pendingPause == true { throw DownloadCancelledError(resumeData: resumeData) }
        } while await !isConnected()
        return true
    }

    /// The task of a running transfer. A cancel or a pause that came before
    /// it existed (the way out was still being asked) reaches it here.
    private func takeTask(_ task: URLSessionDownloadTask, for itemId: String) {
        controls[itemId]?.currentTask = task
        if controls[itemId]?.pendingCancel == true {
            task.cancel()
        } else if controls[itemId]?.pendingPause == true {
            task.cancel { _ in /* resume data arrives via delegate */ }
        }
    }

    /// Whether a transfer ended because no server answered: it fell silent,
    /// or a server with headers could not be asked for the end of its
    /// redirects (`FileDownloader`), which happens at once without Wi-Fi.
    nonisolated static func foundNoServer(_ error: Error) -> Bool {
        error is SilentHostError || (error as? URLError)?.code == .cannotConnectToHost
    }

    /// Whether a failure of a download clears it as a cancel does: when a
    /// cancel was asked for, whatever error the transfer then ended with.
    nonisolated static func failureClears(pendingCancel: Bool?) -> Bool {
        pendingCancel == true
    }

    /// The sentence of a download that failed, on a track or on its details.
    /// A status the server or the source answered (`ReportedStatus`: the
    /// file's `DownloadStatusError`, a source's own error with a number)
    /// says only that it failed, with the number: right for a 404 and a 503
    /// alike. Every other failure, a system error among them, says its own
    /// sentence.
    nonisolated static func failureSentence(for error: Error) -> String {
        if let status = (error as? ReportedStatus)?.reportedStatus {
            return ErrorSentence.with(String(localized: "Download failed."), code: status)
        }
        return String(localized: "Download failed: \(ErrorSentence.of(error))")
    }

    /// The resume data a failed download left: from the silence rule, or
    /// in the error's own information (the resource limit).
    nonisolated static func resumeData(of error: Error) -> Data? {
        if let silent = error as? SilentHostError { return silent.resumeData }
        return (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
    }

    /// Used storage of a book in bytes (0 if nothing is stored).
    func downloadSize(forItemId itemId: String) -> Int64 {
        itemDirectory(itemId).map { Self.folderContents($0).bytes } ?? 0
    }

    /// Every download of every kind: the finished ones, the ones that run,
    /// stand paused or failed, and the ones a pause or a failure by hand of
    /// an earlier start is recorded for.
    var everyDownload: Set<String> {
        downloadedItemIds.union(phase.keys).union(controls.keys).union(Self.pausedByHand).union(Self.failedByHand)
    }

    func deleteAllDownloads() { deleteDownloads(everyDownload) }

    func deleteDownload(itemId: String) {
        deleteDownloads([itemId])
    }

    /// Deletes the finished download of a playlist its server named as empty
    /// (`LibraryItemDetail.namesNoTitles`), and says whether it did. No other
    /// answer deletes, nor one of an account that was left since it was asked
    /// for (`accounts`), nor one about the list another server keeps under
    /// the same id. Only the folder of this list goes: a title that also
    /// lies here as itself or with an album stays there.
    func deleteEmptied(_ answer: LibraryItemDetail, askedAs accounts: Accounts) -> Bool {
        guard answer.namesNoTitles, accounts.hold(for: answer.id), isDeletableDownload(itemId: answer.id),
              !MusicServerStampBook.isElsewhere(answer.id, kind: .download) else { return false }
        Logger.library.notice("DOWNLOAD deleted, the server names its list empty: \(LogId.of(answer.id), privacy: .public)")
        deleteDownload(itemId: answer.id)
        return true
    }

    /// The mark of a finished download whose files gave way to the title of
    /// the server signed in now, and the covers kept for it. Its kind stays:
    /// the new download has set its own.
    private func dropMark(_ itemId: String) {
        for url in coverURLs(of: itemId, grid: nil, large: nil) { Artwork.forget(url) }
        if sessionCovers.removeValue(forKey: itemId) != nil { writeSessionCovers() }
        details.removeValue(forKey: itemId)
        downloadedItemIds.remove(itemId)
        AudiobookPreloader.disown([itemId])
        keeper.write(emptying: .allowed) { [weak self] in self?.details }
        recalculateTotalSize()
    }

    /// Deletes several downloads with one write of the marks, one of the
    /// kinds and one measurement: per item they made a delete of many a
    /// freeze of many walks over every folder.
    func deleteDownloads(_ itemIds: Set<String>) {
        guard !itemIds.isEmpty else { return }
        // A transfer still running for a deleted download stops first, as
        // a cancel does: left alone it wrote and reported for a title that
        // is gone.
        for itemId in itemIds where downloadHolds(itemId) { cancelDownload(itemId: itemId) }
        // A deleted download is no pause any more, also when the cleanup of
        // the automatic run deletes it: no record stays behind.
        Self.pausedByHand.subtract(itemIds)
        Self.failedByHand.subtract(itemIds)
        // Loaded again after a delete it is the person's own.
        AudiobookPreloader.disown(itemIds)
        var kindsChanged = false
        var sessionCoversChanged = false
        for itemId in itemIds {
            if let dir = itemDirectory(itemId), FileManager.default.fileExists(atPath: dir.path) {
                do {
                    try FileManager.default.removeItem(at: dir)
                } catch {
                    Logger.library.error("DOWNLOADS folder not removed: \(FailureReason.of(error), privacy: .public)")
                }
            }
            // The mark leaves with the files, whether or not the folder went.
            details.removeValue(forKey: itemId)
            if kinds.removeValue(forKey: itemId) != nil { kindsChanged = true }
            let owner = source(of: itemId)
            for url in coverURLs(of: itemId, grid: owner.coverURL(forItemId: itemId),
                                 large: owner.largeCoverURL(forItemId: itemId)) {
                Artwork.forget(url)
            }
            if sessionCovers.removeValue(forKey: itemId) != nil { sessionCoversChanged = true }
            downloadedItemIds.remove(itemId)
        }
        // The marks leave with the deleted downloads, the last one too.
        keeper.write(emptying: .allowed) { [weak self] in self?.details }
        if kindsChanged { writeKinds() }
        if sessionCoversChanged { writeSessionCovers() }
        recalculateTotalSize()
    }

    /// The covers the downloads hold, for the cover store's maintenance: the
    /// answer to "which covers are active?". It waits for the scan (before
    /// it, no download is known), and it counts every download whose cover
    /// address cannot be built now (a music title while its server's client
    /// is missing), because then the answer is incomplete and nothing may
    /// be demoted on it. The answer is incomplete as well while a music
    /// download waits for Navidrome's id move (`movePending`): the address
    /// built now names the new form, the kept cover still stands under the
    /// old one until the move renames it. And it is incomplete when the walk
    /// could not list the download folder or the start could not read the
    /// marks: zero downloads then is no answer, it is a blind spot.
    struct ActiveCovers: Sendable {
        let urls: [URL]
        let unresolved: Int
        let movePending: Bool
        /// The folder walk or the marks could not be read, all of them or a
        /// row that did not decode: the downloads then are "unknown", and
        /// nothing may be demoted on it.
        var unreadable = false
        var knowsAll: Bool { unresolved == 0 && !movePending && !unreadable }
    }

    /// The covers a download keeps: the grid's form and the large views'
    /// form where they differ. The large form alone is not enough: an
    /// archive item names its original only while the session holds it
    /// (`FreeCatalogProvider.largeCoverURL`), and after a restart both views
    /// ask the item image service until the files are read again.
    nonisolated static func keptCoverURLs(grid: URL?, large: URL?) -> [URL] {
        var urls: [URL] = []
        for url in [grid, large].compactMap({ $0 }) where !urls.contains(url) { urls.append(url) }
        return urls
    }

    /// Every cover a download holds: the forms built now and the ones it
    /// kept when it was stored.
    private func coverURLs(of itemId: String, grid: URL?, large: URL?) -> [URL] {
        var urls = Self.keptCoverURLs(grid: grid, large: large)
        let builtKept = urls.map(ImageCache.addressWithoutSignIn)
        for url in sessionCovers[itemId] ?? [] where !builtKept.contains(url) { urls.append(url) }
        return urls
    }

    func activeCovers(address: (String) -> URL? = { AppSession.shared.coverURL(forItemId: $0) },
                      largeAddress: (String) -> URL? = { AppSession.shared.largeCoverURL(forItemId: $0) },
                      idMovePending: () -> Bool = { NavidromeRekeyRun.isPending() }) async -> ActiveCovers {
        await ensureScanned()
        let itemIds = downloadedItemIds.sorted()
        var urls: [URL] = []
        var unresolved = 0
        for itemId in itemIds {
            guard let url = address(itemId) else { unresolved += 1; continue }
            urls += coverURLs(of: itemId, grid: url, large: largeAddress(itemId))
        }
        let movePending = itemIds.contains(where: SubsonicProvider.owns(itemId:)) && idMovePending()
        return ActiveCovers(urls: urls, unresolved: unresolved, movePending: movePending,
                            unreadable: scanUnreadable || keeper.startIncomplete)
    }

    /// Re-key a finished download from the old item id
    /// to its successor (folder + metadata move) so the file stays offline
    /// usable under the new id instead of orphaning. No-op unless the source is
    /// downloaded and the target is free. Returns whether an adoption happened.
    @discardableResult
    func adoptDownload(from oldItemId: String, to newItemId: String) -> Bool {
        guard let kindMoved = moveDownload(from: oldItemId, to: newItemId) else { return false }
        keeper.write(emptying: .refused) { [weak self] in self?.details }
        if kindMoved { writeKinds() }
        Task { await settleMoved(newItemId) }
        // The folder moved whole: its size moves with the key.
        recalculateTotalSize()
        return true
    }

    /// The last step of a move, once the mark stands in the rows under the
    /// new id: the folder carries it too. Until then its `.item-id` names the
    /// former id, so a start after an end in between knows whose folder it
    /// is (`joinCutOffMoves`).
    private func settleMoved(_ itemId: String) async {
        await keeper.awaitPendingWrites()
        // Deleted or moved on while the write ran: no folder is made again.
        guard details[itemId] != nil, let dir = itemDirectory(itemId),
              dir.lastPathComponent == Self.folderName(of: itemId),
              FileManager.default.fileExists(atPath: dir.path) else { return }
        // `settle` says in its line when the id file is missing.
        _ = Self.settle(dir, for: itemId)
    }

    /// The move itself, without the stock's writes and measurement; the
    /// caller writes the mark and then ends the move (`settleMoved`). Nil
    /// when nothing moved; otherwise whether a kind moved along.
    private func moveDownload(from oldItemId: String, to newItemId: String) -> Bool? {
        guard downloadedItemIds.contains(oldItemId),
              !downloadedItemIds.contains(newItemId) else { return nil }
        do {
            // An older folder carries no id yet: it gets its own first, so
            // it can be told whose it is while the move runs.
            if let from = itemDirectory(oldItemId),
               !FileManager.default.fileExists(atPath: from.appendingPathComponent(Self.idFileName).path) {
                _ = Self.settle(from, for: oldItemId)
            }
            _ = try moveFolder(of: oldItemId, to: newItemId)
        } catch {
            Logger.rss.error("download adopt failed: \(FailureReason.of(error), privacy: .public)")
            return nil
        }
        // The mark moves with the folder, and carries the new id inside (the
        // document used to keep the old one).
        if let old = details.removeValue(forKey: oldItemId) {
            details[newItemId] = LibraryItemDetail(id: newItemId, media: old.media,
                                                   userMediaProgress: old.userMediaProgress)
        }
        // The kind moves with the download, or the successor would fall out
        // of its kind's deletion.
        var kindMoved = false
        if let kind = kinds.removeValue(forKey: oldItemId) {
            kinds[newItemId] = kind
            kindMoved = true
        }
        // The remembered session covers move too, or the delete and the
        // maintenance of the successor would miss them.
        if let covers = sessionCovers.removeValue(forKey: oldItemId) {
            sessionCovers[newItemId] = covers
            writeSessionCovers()
        }
        downloadedItemIds.remove(oldItemId)
        downloadedItemIds.insert(newItemId)
        return kindMoved
    }

    /// Whether a complete download would move under `map`.
    func wouldMove(_ map: (String) -> String) -> Bool {
        details.keys.contains { map($0) != $0 }
    }

    /// Moves every complete download to the ids `map` gives (folder, mark
    /// and kind) and rewrites the song ids in its tracks; then every folder
    /// without a mark, an interrupted download, whose resume finds its parts
    /// by the folder name alone. A download whose new id is already taken
    /// stays under its old one. The mark and the kind of a moved download
    /// are written before the next one moves, so an end of the app in
    /// between leaves at most one move open, which the next start ends or
    /// takes back (`joinCutOffMoves`); the sizes are measured once for the
    /// whole pass. `onMove` hears every
    /// complete download that moved, so what hangs on its id beside the
    /// folder (the persistent cover) can follow. Returns how many downloads
    /// changed and how many there are; nil while the start could not read
    /// the marks, which may name downloads the memory lacks.
    func rekey(_ map: (String) -> String,
               onMove: (_ oldId: String, _ newId: String) -> Void = { _, _ in }) async -> (changed: Int, total: Int)? {
        if keeper.startReadFailed { return nil }
        let total = details.count
        var changed = 0
        var marksChanged = false
        var moved = false
        for oldId in details.keys.sorted() {
            let newId = map(oldId)
            var kindMovedHere: Bool?
            if newId != oldId {
                guard let kindMoved = moveDownload(from: oldId, to: newId) else {
                    Logger.library.notice("REKEY download stays under its old id: the new one is taken or the move failed")
                    continue
                }
                moved = true
                kindMovedHere = kindMoved
                onMove(oldId, newId)
            }
            guard let detail = details[newId] else { continue }
            let rekeyed = NavidromeRekey.downloadDetail(detail, id: newId, holder: oldId, map)
            if rekeyed != detail {
                details[newId] = rekeyed
                songIndexFor = nil
                if kindMovedHere == nil { marksChanged = true }
            }
            if newId != oldId || rekeyed != detail { changed += 1 }
            if let kindMovedHere {
                keeper.write(emptying: .refused) { [weak self] in self?.details }
                if kindMovedHere { writeKinds() }
                await settleMoved(newId)
            }
        }
        let remnants = rekeyRemnants(map)
        if marksChanged {
            keeper.write(emptying: .refused) { [weak self] in self?.details }
        }
        // Only a complete download is measured: an interrupted one is no
        // download (`downloadedItemIds`), so its move changes no size.
        if moved { recalculateTotalSize() }
        // A folder that could not be listed is "not now": the pass stays
        // open and runs again, what moved above stays moved.
        guard let remnants else { return nil }
        if remnants.found > 0 {
            Logger.library.notice("REKEY interrupted downloads moved=\(remnants.moved) stayed=\(remnants.found - remnants.moved)")
        }
        return (changed + remnants.moved, total + remnants.found)
    }

    /// The folders without a mark (interrupted downloads, kept for resume)
    /// move to the ids `map` gives, so a resume under the new id finds its
    /// parts. One that is downloading or held for a resume right now
    /// (`phase` or `controls`: a resume clears the phase before its download
    /// runs), or whose new folder exists, stays. Returns how many such
    /// folders there were and how many moved; nil when the folder of the
    /// downloads exists but could not be listed. A missing one holds none.
    private func rekeyRemnants(_ map: (String) -> String) -> (found: Int, moved: Int)? {
        let fm = FileManager.default
        let folders: [String]
        if fm.fileExists(atPath: downloadsDirectory.path) {
            do {
                folders = try fm.contentsOfDirectory(atPath: downloadsDirectory.path)
            } catch {
                Logger.library.error("REKEY interrupted downloads not listed, the pass runs again: \(FailureReason.of(error), privacy: .public)")
                return nil
            }
        } else {
            folders = []
        }
        var found = 0
        var moved = 0
        let known = Self.knownFolders(of: details.keys)
        let ids = folders.compactMap {
            Self.itemId(ofFolder: downloadsDirectory.appendingPathComponent($0, isDirectory: true), known: known)
        }
        for oldId in ids.sorted() where details[oldId] == nil && !downloadedItemIds.contains(oldId) {
            let newId = map(oldId)
            guard newId != oldId else { continue }
            found += 1
            guard !downloadHolds(oldId), let target = itemDirectory(newId),
                  !fm.fileExists(atPath: target.path) else { continue }
            do {
                // No mark to wait for. `settle` says in its line when the id file is missing.
                _ = Self.settle(try moveFolder(of: oldId, to: newId), for: newId)
                moved += 1
            } catch {
                Logger.library.error("REKEY interrupted download not moved: \(FailureReason.of(error), privacy: .public)")
            }
        }
        return (found, moved)
    }

    /// Moves a download's folder to the folder of another id in the form of
    /// `folderName` and returns it; the caller writes the new id into it.
    private func moveFolder(of oldItemId: String, to newItemId: String) throws -> URL {
        guard let from = itemDirectory(oldItemId),
              let to = Self.folder(of: newItemId, in: downloadsDirectory),
              to.lastPathComponent == Self.folderName(of: newItemId) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        try FileManager.default.moveItem(at: from, to: to)
        return to
    }
}

/// The downloaded stock: which items are here and how big they are. It
/// changes when a download finishes, is deleted, moves, or the disk is
/// scanned, never on a progress step. Written only by `DownloadManager`.
@MainActor
final class DownloadStock: ObservableObject {
    @Published fileprivate(set) var downloadedItemIds: Set<String> = []
    @Published fileprivate(set) var totalDownloadsSize: Int64 = 0
    /// The size of each download as the disk had it at the last change of
    /// its files; the sum is `totalDownloadsSize`.
    @Published fileprivate(set) var sizeByItem: [String: Int64] = [:]

    fileprivate func setSizes(_ sizes: [String: Int64]) {
        sizeByItem = sizes
        totalDownloadsSize = sizes.values.reduce(0, +)
    }
}

/// The progress of running downloads, one step per percent. Written only by
/// `DownloadManager`. Which items it holds is `held`. Nobody observes the
/// steps whole: a view observes the object
/// of ITS item (`item(_:)`), which notifies only when that item's phase
/// changes, so a cover wakes for its own download and no other.
@MainActor
final class DownloadProgress {
    let held = HeldDownloads()
    fileprivate(set) var phase: [String: DownloadManager.DownloadPhase] = [:] {
        didSet {
            let ids = Set(phase.keys)
            if held.ids != ids { held.ids = ids }
            for id in Set(oldValue.keys).union(phase.keys) where oldValue[id] != phase[id] {
                items[id]?.object?.phase = phase[id]
            }
        }
    }

    /// Held weakly: an item's object lives as long as a view holds it. It
    /// can leave this table only when nobody holds it any more, so a view
    /// that took it before a download ended sees how it ended.
    private struct Held { weak var object: ItemDownloadProgress? }
    private var items: [String: Held] = [:]

    func item(_ itemId: String) -> ItemDownloadProgress {
        if let held = items[itemId]?.object { return held }
        let made = ItemDownloadProgress(phase: phase[itemId])
        items[itemId] = Held(object: made)
        // Entries whose views are gone are dropped now and then, never one
        // that is still held.
        if items.count > 256 { items = items.filter { $0.value.object != nil } }
        return made
    }
}

/// Which items a download runs for, stands paused or has failed: it changes
/// when one begins or ends, never on a step. Written only by
/// `DownloadProgress`.
@MainActor
final class HeldDownloads: ObservableObject {
    @Published fileprivate(set) var ids: Set<String> = []
}

/// The phase of ONE item's download, for the views that show it.
@MainActor
final class ItemDownloadProgress: ObservableObject {
    @Published fileprivate(set) var phase: DownloadManager.DownloadPhase?

    fileprivate init(phase: DownloadManager.DownloadPhase?) { self.phase = phase }
}

extension ScrobbleBook {
    /// The book of a music provider: a downloaded title plays in the order
    /// it was downloaded in, whatever its list at the server says by now.
    static func overDownloads() -> ScrobbleBook {
        ScrobbleBook(kept: { itemId in
            let downloads = DownloadManager.shared
            guard downloads.isDownloaded(itemId: itemId) else { return nil }
            return downloads.loadCachedDetail(forItemId: itemId)?.media.tracks?.map { ($0.contentUrl, $0.startOffset ?? 0) }
        })
    }
}
