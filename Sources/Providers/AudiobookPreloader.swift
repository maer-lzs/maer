// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// Downloads audiobooks while you listen (`AudiobookPreload` decides): the
/// book started now, the books of Continue Listening and, with its switch,
/// the next book of a finished series, on Wi-Fi only, within the chosen
/// space. It records its own downloads and touches nothing downloaded by
/// hand. Finished automatic books go a day later, also with the switch
/// off and without Wi-Fi: deleting spends nothing.
@MainActor
enum AudiobookPreloader {
    /// What the download while listening itself downloaded or began.
    static var owned: Set<String> {
        get { Set(AppStorageKeys.stringArray(AppStorageKeys.audiobookAutoDownloadedIds) ?? []) }
        set { AppStorageKeys.set(Array(newValue).sorted(), for: AppStorageKeys.audiobookAutoDownloadedIds) }
    }

    /// Downloads the person deleted, or started by hand, are no longer the
    /// automatism's.
    static func disown(_ itemIds: Set<String>) {
        let held = owned
        if !held.isDisjoint(with: itemIds) { owned = held.subtracting(itemIds) }
    }

    /// The runs form a chain, one at a time (`SendChain`). The entries start
    /// each in a task of their own; a second run beside the first would not
    /// see the books the first one is loading, neither in the space nor in
    /// `owned`, and its write of `owned` would drop the first one's books.
    private static let runs = SendChain()

    /// Runs `body` after every run started before it.
    static func chained(_ body: @escaping @MainActor () async -> Void) async {
        await runs.run {
            await body()
            return 0
        }
    }

    /// One run: after a book starts (`started`), after one finished
    /// (`finished`, for the next of its series) and at the app's start.
    /// `downloads` and `onWiFi` are seams for the witness.
    static func run(started: String? = nil, finished: String? = nil,
                    library: LibraryViewModel = AppSession.shared.libraryViewModel,
                    router: ItemRouter = .live, downloads: DownloadManager = .shared,
                    onWiFi: @escaping () async -> Bool = { await NetworkStatus.mayLoadByItself() }) async {
        // Before the wait for the run before: the title heard is of now.
        let accounts = DownloadManager.Accounts()
        await chained {
            await once(started: started, finished: finished, accounts: accounts, library: library, router: router, dm: downloads, onWiFi: onWiFi)
        }
    }

    private static func once(started: String?, finished: String?, accounts: DownloadManager.Accounts,
                             library: LibraryViewModel, router: ItemRouter,
                             dm: DownloadManager, onWiFi isOnWiFi: () async -> Bool) async {
        // Before the folders are walked no download is known, and with no
        // mark or no folder read none is: a run on that would drop its own
        // books from its list and load the person's again.
        await dm.ensureScanned()
        guard !dm.scanUnreadable, !dm.marksUnread else {
            Logger.library.notice("PRELOAD waits: the downloads did not read")
            return
        }
        // Single marks did not decode: a folder with files and no mark may be
        // a whole download of the person, so the run leaves it, and it keeps
        // its own list as it stands.
        let partly = dm.startIncomplete
        let enabled = AppStorageKeys.bool(AppStorageKeys.audiobookPreloadEnabled, default: false)
        let onWiFi = await isOnWiFi()
        // A book half here takes no space yet.
        let mine = owned.filter { dm.isDeletableDownload(itemId: $0) }
        let held = mine.map {
            book(id: $0, bytes: dm.downloadSize(forItemId: $0),
                 duration: dm.loadCachedDetail(forItemId: $0)?.media.duration, library: library)
        }
        let series = finished.flatMap { id in
            AppStorageKeys.bool(AppStorageKeys.audiobookPreloadNextInSeries, default: false) ? library.nextInSeries(after: id)?.id : nil
        }
        let ids = AudiobookPreload.candidates(started: started, continueRow: library.continueListening.map(\.id), nextInSeries: series)
        var wanted: [AudiobookPreload.Book] = []
        var details: [String: LibraryItemDetail] = [:]
        if AudiobookPreload.mayLoad(enabled: enabled, onWiFi: onWiFi) {
            // A download the person paused stays paused.
            let paused = DownloadManager.pausedByHand
            for id in ids where MediaFamily.of(id) == .book && !paused.contains(id)
                && !(partly && dm.hasPartialDownload(itemId: id)) && !dm.isDownloaded(itemId: id) && !dm.isDownloading(itemId: id) {
                // A source that cannot keep the book offline is not asked.
                let provider = router.provider(id)
                // Another account's server is not asked for this one's books.
                guard accounts.hold(for: id) else { continue }
                guard MediaDownloadOffer.isPossible(provider.capabilities, mayKeep: provider.mayKeep(itemId: id)) else { continue }
                do {
                    let detail = try await provider.fetchItemDetail(itemId: id)
                    // A book whose source names no file sizes cannot be held
                    // to the space: it is left out and said so.
                    let sizes = (detail.media.tracks ?? []).map { $0.metadata?.size }
                    guard !sizes.isEmpty, !sizes.contains(where: { $0 == nil }) else {
                        Logger.library.notice("PRELOAD book=\(LogId.of(id), privacy: .public) left out: no file sizes")
                        continue
                    }
                    details[id] = detail
                    wanted.append(book(id: id, bytes: sizes.compactMap { $0 }.reduce(0, +), duration: detail.media.duration, library: library))
                } catch {
                    Logger.library.error("PRELOAD book=\(LogId.of(id), privacy: .public) detail failed: \(FailureReason.of(error), privacy: .public)")
                }
            }
        }
        let gb = AppStorageKeys.int(AppStorageKeys.audiobookPreloadBudgetGB) ?? AudiobookPreload.defaultBudgetGB
        // With the switch off the space is not asked: only finished books go.
        let plan = AudiobookPreload.plan(wanted: wanted, held: held, keep: Set(ids),
                                         budgetBytes: enabled ? AudiobookPreload.budgetBytes(gb: gb) : .max,
                                         freeBytes: dm.freeDiskBytes() ?? 0,
                                         nowMs: Date().timeIntervalSince1970 * 1000)
        // One the person deleted and loaded again meanwhile is theirs.
        dm.deleteDownloads(Set(plan.remove).intersection(owned))
        Logger.library.notice("PRELOAD on=\(enabled) wifi=\(onWiFi) space=\(gb) held=\(held.count) wanted=\(wanted.count) fetch=\(plan.download.count) remove=\(plan.remove.count)")
        // Ids of which nothing is here any more leave the list.
        owned = owned.filter { partly || dm.isDeletableDownload(itemId: $0) || dm.hasPartialDownload(itemId: $0) }
        for id in plan.download {
            guard let detail = details[id] else { continue }
            // Each book takes its time: the Wi-Fi may be gone since the last.
            guard await isOnWiFi() else {
                Logger.library.notice("PRELOAD ends: no Wi-Fi any more")
                return
            }
            // The books before took their time: another account may be
            // signed in, whose shelf this run did not read.
            guard accounts.hold(for: id) else {
                Logger.library.notice("PRELOAD book=\(LogId.of(id), privacy: .public) left out: its account was left")
                continue
            }
            // The person may have loaded, begun or paused it meanwhile.
            guard !dm.isDownloaded(itemId: id), !dm.isDownloading(itemId: id),
                  !DownloadManager.pausedByHand.contains(id) else { continue }
            // A book the person began stays theirs, also when the rest of it
            // comes here: a recorded failure by hand, or parts that no run
            // began. The list names a run's own book before its first byte.
            let theirs = DownloadManager.failedByHand.contains(id)
                || dm.hasPartialDownload(itemId: id) && !owned.contains(id)
            if !theirs { owned.insert(id) }
            await dm.download(item: detail, provider: router.provider(id), kind: .audiobooks, wifiOnly: true)
            // The start took the record of a failure by hand; it comes back
            // when this run did not finish the book either. Without a phase
            // the person cancelled it.
            if theirs, !dm.isDownloaded(itemId: id), dm.downloadPhase(itemId: id) != nil,
               !DownloadManager.pausedByHand.contains(id) {
                DownloadManager.failedByHand.insert(id)
            }
            if !dm.isDeletableDownload(itemId: id), !dm.hasPartialDownload(itemId: id) { disown([id]) }
        }
    }

    /// A book as the rule sees it: its size, the moment it was last heard
    /// and, once it is finished, that moment. The newer of two witnesses
    /// says it: what this device holds, after a sync what it sent, and the
    /// library's progress, where the server's answer stands.
    private static func book(id: String, bytes: Int64, duration: Double?, library: LibraryViewModel) -> AudiobookPreload.Book {
        let stored = ListeningStore.storedEntry(id)
        var heardMs = ProgressMark.timestamp(stored) ?? 0
        var finished = stored.map {
            ProgressMark.isPlayed(stored: $0, currentDuration: duration ?? 0, tail: PlayedTail.seconds(forItemId: id))
        } ?? false
        if let answered = library.entry(id: id)?.progress, answered.lastUpdate > heardMs {
            heardMs = answered.lastUpdate
            finished = answered.isFinished || answered.withinTail == true
        }
        return AudiobookPreload.Book(id: id, bytes: bytes, lastHeardMs: heardMs, finishedAtMs: finished ? heardMs : nil)
    }
}
