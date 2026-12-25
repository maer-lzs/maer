// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The automatic run owns only what it began itself. An episode with a
/// download by hand, running, paused or failed, or a partial folder the run
/// does not name, is neither loaded nor written as its own. What the run
/// began goes on as before: the newest up to the count, in the show's
/// direction, the oldest own over the count deleted, an own attempt that
/// failed tried again.
@MainActor
struct AutoDownloadByHandTests {
    /// The downloads as the run sees them, held in memory.
    @MainActor
    final class Disk: AutoDownloadDisk {
        var downloaded: Set<String> = []
        var phases: [String: DownloadManager.DownloadPhase] = [:]
        var partials: Set<String> = []
        /// The disk was read: the run's sweep may tell gone from not yet seen.
        var hasScanned = true
        var asked: [String] = []
        /// What the run asked for over Wi-Fi only.
        var askedOverWiFiOnly: [String] = []
        /// What the run asked for while a download by hand held it.
        var askedWhileHeld: [String] = []
        var deleted: [String] = []
        /// What a download asked by the run does: whether it begins, and
        /// whether its bytes land. A download that is running already
        /// begins nothing, as `DownloadManager.download` does.
        var begins: (String) -> Bool = { _ in true }
        var lands: (String) -> Bool = { _ in true }
        var onAsk: (String) -> Void = { _ in }

        func isDownloaded(itemId: String) -> Bool { downloaded.contains(itemId) }
        func downloadPhase(itemId: String) -> DownloadManager.DownloadPhase? { phases[itemId] }
        func hasPartialDownload(itemId: String) -> Bool { partials.contains(itemId) }
        func loadCachedDetail(forItemId itemId: String) -> LibraryItemDetail? { nil }
        func download(item: LibraryItemDetail, provider: any AudioProvider, kind: DownloadKind?, wifiOnly: Bool) async -> Bool {
            asked.append(item.id)
            if wifiOnly { askedOverWiFiOnly.append(item.id) }
            if phases[item.id] != nil { askedWhileHeld.append(item.id) }
            onAsk(item.id)
            if case .downloading = phases[item.id] { return false }
            guard begins(item.id) else { return false }
            if lands(item.id) {
                downloaded.insert(item.id)
                partials.remove(item.id)
                phases[item.id] = nil
            } else {
                partials.insert(item.id)
                phases[item.id] = .failed("torn")
            }
            return true
        }
        func deleteDownload(itemId: String) {
            deleted.append(itemId)
            downloaded.remove(itemId)
            partials.remove(itemId)
        }
    }

    /// A source that answers every episode with one track.
    final class Source: AudioProvider {
        var providerId: String { "auto-hand" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
            AutoDownloadByHandTests.detail(itemId, tracks: [
                ABSAudioTrack(index: 0, startOffset: 0, duration: 60, contentUrl: "/nowhere/0.mp3", metadata: nil),
            ])
        }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { nil }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    /// A source whose details take a moment, in which a download by hand of
    /// one episode begins, as when the user taps it while the run waits.
    final class Window: AudioProvider {
        let disk: Disk
        let byHand: String?
        init(disk: Disk, byHand: String?) {
            self.disk = disk
            self.byHand = byHand
        }
        var providerId: String { "auto-hand-window" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
            await Task.yield()
            if itemId == byHand {
                let disk = disk
                await MainActor.run { disk.phases[itemId] = .downloading(0.1) }
            }
            return AutoDownloadByHandTests.detail(itemId, tracks: [
                ABSAudioTrack(index: 0, startOffset: 0, duration: 60, contentUrl: "/nowhere/0.mp3", metadata: nil),
            ])
        }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { nil }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    /// A source that answers the details without a wait and lets a download
    /// by hand of one episode begin at the first wait after them.
    final class NextTurn: AudioProvider {
        let disk: Disk
        let byHand: String
        init(disk: Disk, byHand: String) {
            self.disk = disk
            self.byHand = byHand
        }
        var providerId: String { "auto-hand-next-turn" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
            if itemId == byHand {
                let disk = disk
                Task { @MainActor in disk.phases[itemId] = .downloading(0.1) }
            }
            return AutoDownloadByHandTests.detail(itemId, tracks: [
                ABSAudioTrack(index: 0, startOffset: 0, duration: 60, contentUrl: "/nowhere/0.mp3", metadata: nil),
            ])
        }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { nil }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    /// A source whose answers a case chooses: whether it may keep a title,
    /// and whether the sign-in of its tracks can be read now.
    final class Refusing: AudioProvider {
        let keeps: Bool
        let signInReadable: Bool
        init(keeps: Bool = true, signInReadable: Bool = true) {
            self.keeps = keeps
            self.signInReadable = signInReadable
        }
        var providerId: String { "auto-hand-refusing" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { [:] }
        func mayKeep(itemId: String) -> Bool { keeps }
        func streamAuthHeaders(forItemId itemId: String) -> [String: String]? { signInReadable ? [:] : nil }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail { throw NSError(domain: "refusing", code: 404) }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { nil }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    nonisolated static func detail(_ id: String, tracks: [ABSAudioTrack]?) -> LibraryItemDetail {
        LibraryItemDetail(
            id: id,
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(title: "Episode \(id)", authorName: nil, narratorName: nil,
                                              seriesName: nil, genres: nil, publishedYear: nil, description: nil),
                duration: 60, chapters: nil, tracks: tracks),
            userMediaProgress: nil)
    }

    /// One show switched on with its own count and direction, five episodes,
    /// `e[0]` the newest, in settings of its own.
    @MainActor
    struct Show {
        /// The lines the runs said.
        @MainActor
        final class Lines { var said: [String] = [] }

        let show: PodcastShow
        let settings = OwnDefaults()
        let lines = Lines()
        let place: PodcastAutoDownload.Place
        var e: [String] { show.episodes.map(\.guid) }

        init(keep: Int, direction: PodcastAutoDownload.Direction = .newest) {
            let tag = UUID().uuidString
            let id = "auto-hand-\(tag)"
            let episodes = (0..<5).map { index in
                PodcastEpisode(guid: "auto-hand-\(tag)-\(index)", title: "Episode \(index)",
                               audioURL: "https://feed.example/\(index).mp3",
                               pubDate: Double(5_000_000 - index * 1000), duration: 60)
            }
            show = PodcastShow(id: id, title: "Show", author: nil, artworkURL: nil, description: nil,
                               feedURL: "https://feed.example/\(tag).xml", episodes: episodes)
            place = PodcastAutoDownload.Place(defaults: settings.defaults, note: { [lines] in lines.said.append($0) })
            settings.defaults.set(true, forKey: PodcastAutoDownload.flagKey(id))
            settings.defaults.set(keep, forKey: PodcastAutoDownload.keepKey(id))
            settings.defaults.set(direction.rawValue, forKey: PodcastAutoDownload.directionKey(id))
        }

        func own(_ ids: Set<String>) { place.ownedByAutomation = ids }

        var owned: Set<String> { place.ownedByAutomation }

        func run(_ disk: Disk, with others: [PodcastShow] = [], wifi: @escaping @autoclosure () -> Bool = true,
                 source: @escaping @MainActor @Sendable () -> any AudioProvider = { Source() },
                 state: ((LibraryItem) -> EpisodePlayState)? = { _ in .unplayed }) async {
            var router = ItemRouter.empty
            router.provider = { _ in source() }
            await PodcastAutoDownload.run(shows: [show] + others, router: router, disk: disk, wifi: { wifi() },
                                          place: place, playState: state)
        }

        func end() { settings.remove() }
    }

    // MARK: - What the run does not take

    @Test("an episode loading by hand is not loaded and not owned, also when it lands before the run ends")
    func aRunningDownloadByHandStaysByHand() async {
        let s = Show(keep: 3)
        defer { s.end() }
        let disk = Disk()
        disk.phases[s.e[0]] = .downloading(0.3)
        disk.onAsk = { id in
            if id == s.e[1] {
                disk.phases[s.e[0]] = nil
                disk.downloaded.insert(s.e[0])
            }
        }
        await s.run(disk)
        #expect(disk.asked.contains(s.e[1]), "the precondition: the run loaded the next episode")
        #expect(!disk.asked.contains(s.e[0]), "the run asked to load an episode loading by hand")
        #expect(!s.owned.contains(s.e[0]), "an episode loaded by hand became the run's own")
    }

    @Test("an episode paused by hand is not loaded and not owned")
    func aPausedDownloadByHandStaysByHand() async {
        let s = Show(keep: 3)
        defer { s.end() }
        let disk = Disk()
        disk.phases[s.e[0]] = .paused(0.5)
        await s.run(disk)
        #expect(disk.asked.contains(s.e[1]), "the precondition: the run loaded the next episode")
        #expect(!disk.asked.contains(s.e[0]), "the run took a download paused by hand")
        #expect(!s.owned.contains(s.e[0]))
    }

    @Test("an episode whose download by hand failed without the mark of that failure (before the mark existed) is not loaded and not owned")
    func aFailedDownloadByHandStaysByHand() async {
        let s = Show(keep: 3)
        defer { s.end() }
        let disk = Disk()
        disk.phases[s.e[0]] = .failed("by hand")
        await s.run(disk)
        #expect(disk.asked.contains(s.e[1]), "the precondition: the run loaded the next episode")
        #expect(!disk.asked.contains(s.e[0]), "the run took a download that failed by hand")
        #expect(!s.owned.contains(s.e[0]))
    }

    @Test("a partial folder the note does not name counts as begun by hand: not loaded, not owned")
    func aPartialFolderWithoutAnEntryStaysByHand() async {
        let s = Show(keep: 3)
        defer { s.end() }
        let disk = Disk()
        disk.partials = [s.e[0]]
        await s.run(disk)
        #expect(disk.asked.contains(s.e[1]), "the precondition: the run loaded the next episode")
        #expect(!disk.asked.contains(s.e[0]), "the run took a partial folder it never began")
        #expect(!s.owned.contains(s.e[0]))
    }

    @Test("a download that began nothing, because the source may not keep the title, is not owned, not even until the run ends")
    func aDownloadThatDidNothingIsNotOwned() async {
        let s = Show(keep: 3)
        defer { s.end() }
        let disk = Disk()
        disk.begins = { $0 != s.e[0] }
        var ownedWhileRunning: Set<String> = []
        disk.onAsk = { id in if id == s.e[1] { ownedWhileRunning = s.owned } }
        await s.run(disk)
        #expect(disk.asked.contains(s.e[0]), "the precondition: the run asked for the episode")
        #expect(!ownedWhileRunning.contains(s.e[0]), "the episode was owned while the run went on")
        #expect(!s.owned.contains(s.e[0]), "an episode the run never began is its own")
    }

    @Test("the run writes its entry before the download starts, so a crash while loading leaves an own folder")
    func theEntryStandsBeforeTheLoad() async {
        let s = Show(keep: 1)
        defer { s.end() }
        let disk = Disk()
        var ownedAtTheStart = false
        disk.onAsk = { id in if id == s.e[0] { ownedAtTheStart = s.owned.contains(s.e[0]) } }
        await s.run(disk)
        #expect(disk.asked == [s.e[0]], "the precondition: the run loaded the newest")
        #expect(ownedAtTheStart, "the entry was written only after the load")
    }

    @Test("an own download torn in the middle keeps its entry after the run, beside its partial folder")
    func aTornOwnDownloadStaysOwn() async {
        let s = Show(keep: 1)
        defer { s.end() }
        let disk = Disk()
        disk.lands = { _ in false }
        await s.run(disk)
        #expect(disk.partials == [s.e[0]], "the precondition: the load tore and left its folder")
        #expect(s.owned.contains(s.e[0]), "the sweep forgot an own partial folder")
    }

    // MARK: - The window while the run waits for the details

    @Test("a download by hand begun while the run waits for the details is not loaded and not owned, and after a pause not on the next run either")
    func aDownloadByHandInTheWindowStaysByHand() async {
        let s = Show(keep: 3)
        defer { s.end() }
        let disk = Disk()
        let hand = s.e[0]
        await s.run(disk, source: { Window(disk: disk, byHand: hand) })
        #expect(disk.asked.contains(s.e[1]), "the precondition: the run loaded the next episode")
        #expect(disk.phases[hand] != nil, "the precondition: the download by hand began in the window")
        #expect(!disk.asked.contains(hand), "the run asked to load an episode begun by hand while it waited")
        #expect(!s.owned.contains(hand), "an episode begun by hand while the run waited became the run's own")
        disk.phases[hand] = .paused(0.4)
        disk.asked = []
        await s.run(disk)
        #expect(!disk.asked.contains(hand), "the next run took the download by hand the user paused")
        #expect(!s.owned.contains(hand), "the next run owns the download by hand the user paused")
    }

    @Test("between its question after the details and the download the run does not wait: a download by hand that begins there never meets it")
    func theRuleIsAskedAgainAfterTheDetails() async {
        let s = Show(keep: 3)
        defer { s.end() }
        let disk = Disk()
        let hand = s.e[0]
        await s.run(disk, source: { NextTurn(disk: disk, byHand: hand) })
        await eventually("the download by hand began") { disk.phases[hand] != nil || disk.downloaded.contains(hand) }
        #expect(disk.asked.contains(s.e[1]), "the precondition: the run loaded the next episode")
        #expect(disk.askedWhileHeld.isEmpty, "a wait between the question and the download let one by hand in: \(disk.askedWhileHeld)")
    }

    @Test("an episode nobody touches while the run waits for its details is loaded and owned")
    func anUntouchedWindowIsLoaded() async {
        let s = Show(keep: 1)
        defer { s.end() }
        let disk = Disk()
        await s.run(disk, source: { Window(disk: disk, byHand: nil) })
        #expect(disk.asked == [s.e[0]], "asked: \(disk.asked)")
        #expect(s.owned == [s.e[0]])
    }

    // MARK: - The network

    @Test("every episode the run loads goes over Wi-Fi only")
    func everyEpisodeGoesOverWiFiOnly() async {
        let s = Show(keep: 3)
        defer { s.end() }
        let disk = Disk()
        await s.run(disk)
        #expect(disk.asked == Array(s.e[..<3]), "the precondition: the run loaded the newest three")
        #expect(disk.askedOverWiFiOnly == disk.asked, "an episode may go on over cellular when the Wi-Fi goes in the middle")
    }

    @Test("the Wi-Fi gone after the first episode ends the loading; the shows after it are still tidied")
    func theNetworkIsAskedBeforeEveryEpisode() async {
        let s = Show(keep: 3), next = Show(keep: 2)
        defer { s.end(); next.end() }
        s.settings.defaults.set(true, forKey: PodcastAutoDownload.flagKey(next.show.id))
        s.settings.defaults.set(2, forKey: PodcastAutoDownload.keepKey(next.show.id))
        s.settings.defaults.set("before", forKey: PodcastAutoDownload.errorKey(s.show.id))
        let older = Set(next.e[2...])
        s.own(older)
        let disk = Disk()
        disk.downloaded = older
        await s.run(disk, with: [next.show], wifi: disk.asked.isEmpty)
        #expect(disk.asked == [s.e[0]], "an episode is loaded after the Wi-Fi is gone")
        #expect(s.owned.intersection(s.e) == [s.e[0]], "an episode nobody loaded became the run's own")
        #expect(disk.deleted == [next.e[4]], "the show after it keeps more than its count")
        #expect(s.settings.defaults.string(forKey: PodcastAutoDownload.errorKey(s.show.id)) == "before",
                "a run cut off takes the sentence of the show away")
    }

    @Test("a failure before the Wi-Fi went still says so at its show")
    func aFailureBeforeTheWiFiWentIsSaid() async {
        let s = Show(keep: 3)
        defer { s.end() }
        let disk = Disk()
        var answers = [true, true]
        await s.run(disk, wifi: answers.isEmpty ? false : answers.removeFirst(), source: { Refusing() })
        #expect(disk.asked.isEmpty, "the precondition: no detail was answered")
        #expect(s.settings.defaults.string(forKey: PodcastAutoDownload.errorKey(s.show.id)) != nil, "the failure left no trace")
    }

    // MARK: - The answer of a download

    private func manager(in own: OwnFolder) async -> DownloadManager {
        let manager = DownloadManager(documents: own.url, database: own.database())
        await manager.ensureScanned()
        return manager
    }

    private static let track = ABSAudioTrack(index: 0, startOffset: 0, duration: 60,
                                             contentUrl: "/nowhere/0.mp3", metadata: nil)

    @Test("a download says it began nothing: the source may not keep the title, no track, the sign-in cannot be read")
    func aDownloadSaysWhenItBeganNothing() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let dm = await manager(in: own)
        let notKept = await dm.download(item: Self.detail("auto-hand-kept", tracks: [Self.track]),
                                        provider: Refusing(keeps: false), kind: .podcasts)
        #expect(!notKept, "the source may not keep the title, and the download says it began")
        let noTrack = await dm.download(item: Self.detail("auto-hand-empty", tracks: []),
                                        provider: Refusing(), kind: .podcasts)
        #expect(!noTrack, "a title without a track, and the download says it began")
        let noSignIn = await dm.download(item: Self.detail("auto-hand-sign-in", tracks: [Self.track]),
                                         provider: Refusing(signInReadable: false), kind: .podcasts)
        #expect(!noSignIn, "the sign-in cannot be read, and the download says it began")
    }

    @Test("a download that set its phase says it began")
    func aDownloadThatBeganSaysSo() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let dm = await manager(in: own)
        let began = await dm.download(item: Self.detail("auto-hand-began", tracks: [Self.track]),
                                      provider: Refusing(), kind: .podcasts)
        #expect(began)
    }

    /// The ways a download begins nothing beside the three above, each with
    /// what it leaves to see.
    nonisolated enum Hindrance: CaseIterable, Sendable {
        case running, complete, noRoom, folderCannotCarryTheId, cancelledBeforeItsStart
    }

    @Test("a download that is running, complete, without room, without a folder for its id or cancelled before its start says it began nothing",
          arguments: Hindrance.allCases)
    func everyEarlyReturnSaysFalse(_ hindrance: Hindrance) async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        var item = Self.detail("auto-hand-\(UUID().uuidString)", tracks: [Self.track])
        if hindrance == .complete { try await PlantedStores.plant([(item.id, [Self.track.contentUrl])], in: own.url) }
        let dm = await manager(in: own)
        switch hindrance {
        case .running: dm._testHoldAsDownloading(item, provider: nil)
        case .complete: #expect(dm.isDownloaded(itemId: item.id), "the precondition: the download lies here")
        case .noRoom:
            item = Self.detail(item.id, tracks: [
                ABSAudioTrack(index: 0, startOffset: 0, duration: 60, contentUrl: "/nowhere/0.mp3",
                              metadata: ABSFileMetadata(size: Int64.max / 2)),
            ])
        case .folderCannotCarryTheId:
            item = Self.detail(String(repeating: "x", count: DownloadManager.idFileLimit + 1), tracks: [Self.track])
        case .cancelledBeforeItsStart:
            dm._testHoldAsResuming(item)
            dm.cancelDownload(itemId: item.id)
        }
        let before = dm.downloadPhase(itemId: item.id)
        let began = await dm.download(item: item, provider: Refusing(), kind: nil)
        #expect(!began, "\(hindrance): the download began nothing and says it did")
        let after = dm.downloadPhase(itemId: item.id)
        switch hindrance {
        case .running: #expect(after == before, "the running download was touched")
        case .complete, .cancelledBeforeItsStart: #expect(after == nil, "nothing failed, and it shows \(String(describing: after))")
        case .noRoom, .folderCannotCarryTheId:
            guard case .failed = after else {
                Issue.record("\(hindrance): the title does not say that it failed: \(String(describing: after))")
                return
            }
        }
    }

    // MARK: - The rule and its one place

    @Test("the rule: a phase or a partial folder the run did not begin is not taken, everything else is")
    func theRule() {
        #expect(PodcastAutoDownloadRules.takes(hasPhase: false, partial: false, begunByRun: false, pausedByHand: false, failedByHand: false))
        #expect(!PodcastAutoDownloadRules.takes(hasPhase: true, partial: false, begunByRun: false, pausedByHand: false, failedByHand: false), "a phase by hand")
        #expect(!PodcastAutoDownloadRules.takes(hasPhase: false, partial: true, begunByRun: false, pausedByHand: false, failedByHand: false), "a partial folder by hand")
        #expect(!PodcastAutoDownloadRules.takes(hasPhase: true, partial: true, begunByRun: false, pausedByHand: false, failedByHand: false))
        #expect(PodcastAutoDownloadRules.takes(hasPhase: true, partial: false, begunByRun: true, pausedByHand: false, failedByHand: false), "an own running phase")
        #expect(!PodcastAutoDownloadRules.takes(hasPhase: true, partial: false, begunByRun: true, pausedByHand: true, failedByHand: false), "an own phase paused by hand")
        #expect(PodcastAutoDownloadRules.takes(hasPhase: false, partial: true, begunByRun: true, pausedByHand: false, failedByHand: false), "an own partial folder")
    }

    @Test("a pause by hand that outlived a start holds the episode, also over the run's own partial folder")
    func aRecordedPauseHolds() async {
        let s = Show(keep: 1)
        defer { s.end() }
        let disk = Disk()
        disk.partials = [s.e[0]]
        s.own([s.e[0]])
        s.settings.defaults.set([s.e[0]], forKey: DownloadManager.pausedByHandKey)
        await s.run(disk)
        #expect(disk.asked.isEmpty, "the run took an episode paused by hand: \(disk.asked)")
        s.settings.defaults.removeObject(forKey: DownloadManager.pausedByHandKey)
        await s.run(disk)
        #expect(disk.asked == [s.e[0]], "without the pause it is the run's own again: \(disk.asked)")
    }

    @Test("two runs do not overlap: one started while another waits returns and does nothing")
    func twoRunsDoNotOverlap() async {
        let s = Show(keep: 1)
        defer { s.end() }
        let first = Disk(), second = Disk()
        var router = ItemRouter.empty
        router.provider = { _ in Source() }
        await PodcastAutoDownload.run(shows: [s.show], router: router, disk: first, wifi: {
            await s.run(second)
            return true
        }, place: s.place, playState: { _ in .unplayed })
        #expect(second.asked.isEmpty, "the second run went beside the first: \(second.asked)")
        #expect(first.asked == [s.e[0]])
        await s.run(second)
        #expect(second.asked == [s.e[0]], "after the first ended a run goes again")
    }

    // MARK: - What must keep working

    @Test("the newest episodes up to the count are loaded and each is the run's own")
    func theNewestUpToTheCount() async {
        let s = Show(keep: 3)
        defer { s.end() }
        let disk = Disk()
        await s.run(disk)
        #expect(disk.asked == Array(s.e.prefix(3)))
        #expect(s.owned == Set(s.e.prefix(3)))
    }

    @Test("in order the run loads the first unheard episodes, oldest first")
    func inOrder() async {
        let s = Show(keep: 3, direction: .inOrder)
        defer { s.end() }
        let disk = Disk()
        await s.run(disk)
        #expect(disk.asked == [s.e[4], s.e[3], s.e[2]])
        #expect(s.owned == [s.e[4], s.e[3], s.e[2]])
    }

    @Test("over the count the oldest own downloads go, a download by hand stays")
    func overTheCount() async {
        let s = Show(keep: 2)
        defer { s.end() }
        let disk = Disk()
        disk.downloaded = [s.e[2], s.e[3], s.e[4]]
        s.own([s.e[2], s.e[4]])
        await s.run(disk)
        #expect(Set(disk.deleted) == [s.e[2], s.e[4]], "deleted: \(disk.deleted)")
        #expect(disk.downloaded.contains(s.e[3]), "a download by hand went")
        #expect(disk.asked == [s.e[0], s.e[1]])
    }

    @Test("an own download that tore in this session is tried again on the next run")
    func aTornOwnDownloadIsTriedAgain() async {
        let s = Show(keep: 1)
        defer { s.end() }
        let disk = Disk()
        disk.lands = { _ in false }
        await s.run(disk)
        disk.lands = { _ in true }
        await s.run(disk)
        #expect(disk.asked == [s.e[0], s.e[0]], "asked: \(disk.asked)")
        #expect(s.owned == [s.e[0]])
    }

    @Test("an own attempt that began nothing (no room) is tried again on the next run")
    func anOwnAttemptThatBeganNothingIsTriedAgain() async {
        let s = Show(keep: 1)
        defer { s.end() }
        let disk = Disk()
        disk.begins = { id in disk.phases[id] = .failed("no room"); return false }
        await s.run(disk)
        disk.begins = { _ in true }
        await s.run(disk)
        #expect(disk.asked == [s.e[0], s.e[0]], "asked: \(disk.asked)")
        #expect(s.owned == [s.e[0]])
    }

    @Test("an own partial folder after a launch is loaded on and stays the run's own")
    func anOwnPartialFolderGoesOn() async {
        let s = Show(keep: 1)
        defer { s.end() }
        let disk = Disk()
        disk.partials = [s.e[0]]
        s.own([s.e[0]])
        await s.run(disk)
        #expect(disk.asked == [s.e[0]])
        #expect(s.owned == [s.e[0]])
    }

    @Test("an episode loaded by hand is not loaded again and not owned")
    func aLoadedEpisodeByHand() async {
        let s = Show(keep: 1)
        defer { s.end() }
        let disk = Disk()
        disk.downloaded = [s.e[0]]
        await s.run(disk)
        #expect(disk.asked.isEmpty)
        #expect(s.owned.isEmpty)
    }

    @Test("without Wi-Fi nothing is loaded or owned, and the own downloads over the count still go")
    func withoutWiFi() async {
        let s = Show(keep: 1)
        defer { s.end() }
        let disk = Disk()
        disk.downloaded = [s.e[3], s.e[4]]
        s.own([s.e[3], s.e[4]])
        await s.run(disk, wifi: false)
        #expect(disk.asked.isEmpty)
        #expect(disk.deleted == [s.e[4]], "the count is one, so of two the older goes and the other stays: \(disk.deleted)")
        #expect(s.owned.isSubset(of: [s.e[3], s.e[4]]))
    }

    // MARK: - An old one goes once its replacement is there

    @Test("without Wi-Fi the own downloads stay when new episodes would take their place")
    func withoutWiFiNothingMakesRoom() async {
        let s = Show(keep: 2)
        defer { s.end() }
        let disk = Disk()
        disk.downloaded = [s.e[2], s.e[3]]
        s.own([s.e[2], s.e[3]])
        await s.run(disk, wifi: false)
        #expect(disk.asked.isEmpty)
        #expect(disk.deleted.isEmpty, "episodes went for ones that were never fetched: \(disk.deleted)")
        #expect(s.owned == [s.e[2], s.e[3]])
    }

    @Test("a fetch that tears or cannot begin deletes nothing, and the next run that lands does")
    func aFailedFetchDeletesNothing() async {
        let s = Show(keep: 2)
        defer { s.end() }
        let disk = Disk()
        disk.downloaded = [s.e[2], s.e[3]]
        s.own([s.e[2], s.e[3]])
        disk.lands = { _ in false }
        disk.begins = { $0 != s.e[1] }
        await s.run(disk)
        #expect(disk.asked == [s.e[0], s.e[1]], "the precondition: the run tried both new episodes: \(disk.asked)")
        #expect(disk.deleted.isEmpty, "an episode went although its replacement never landed: \(disk.deleted)")
        #expect(disk.downloaded == [s.e[2], s.e[3]])

        disk.lands = { _ in true }
        disk.begins = { _ in true }
        await s.run(disk)
        #expect(disk.downloaded == [s.e[0], s.e[1]], "the new ones are there and the old ones went")
    }

    @Test("each replacement that lands lets one old episode go, the oldest first, and only after it landed")
    func oneForOne() async {
        let s = Show(keep: 2)
        defer { s.end() }
        let disk = Disk()
        disk.downloaded = [s.e[2], s.e[3]]
        s.own([s.e[2], s.e[3]])
        var goneWhenAsked: [Int] = []
        disk.onAsk = { _ in goneWhenAsked.append(disk.deleted.count) }
        disk.lands = { $0 == s.e[0] }
        await s.run(disk)
        #expect(goneWhenAsked == [0, 1], "deleted before the first and the second fetch: \(goneWhenAsked)")
        #expect(disk.deleted == [s.e[3]], "one landed, so one went: \(disk.deleted)")
        #expect(disk.downloaded == [s.e[0], s.e[2]])
    }

    @Test("the rule: as many go as stand over the count now, and one begun meanwhile stays")
    func theRuleOfTheDrop() {
        typealias Rules = PodcastAutoDownloadRules
        let own = [Rules.Owned(id: "old", pubDate: 1, isProtected: false),
                   Rules.Owned(id: "mid", pubDate: 2, isProtected: false),
                   Rules.Owned(id: "new", pubDate: 3, isProtected: false)]
        #expect(Rules.dropNow(["old", "mid"], own: own, limit: 3).isEmpty)
        #expect(Rules.dropNow(["old", "mid"], own: own, limit: 2) == ["old"])
        #expect(Rules.dropNow(["old", "mid"], own: own, limit: 1) == ["old", "mid"])
        #expect(Rules.dropNow(["gone", "old"], own: own, limit: 2) == ["old"], "one already gone takes no place")
        #expect(Rules.dropNow(["old"], own: own, limit: Rules.keepAll).isEmpty)
        let begun = [Rules.Owned(id: "old", pubDate: 1, isProtected: true)] + own.dropFirst()
        #expect(Rules.dropNow(["old", "mid"], own: begun, limit: 2) == ["mid"], "the begun one stays")
    }

    // MARK: - A download by hand that failed

    /// The mark of a download by hand that failed, put back afterwards.
    private func withMark(_ ids: Set<String>, of show: Show, _ body: () async -> Void) async {
        show.settings.defaults.set(Array(ids), forKey: DownloadManager.failedByHandKey)
        await body()
        show.settings.defaults.removeObject(forKey: DownloadManager.failedByHandKey)
    }

    @Test("the rule: a download by hand that failed is the run's to take, also over its partial folder; a pause by hand goes first")
    func theRuleOfAFailureByHand() {
        #expect(PodcastAutoDownloadRules.takes(hasPhase: true, partial: true, begunByRun: false, pausedByHand: false, failedByHand: true),
                "a failure by hand held the episode for good")
        #expect(!PodcastAutoDownloadRules.takes(hasPhase: true, partial: true, begunByRun: false, pausedByHand: true, failedByHand: true),
                "the mark took a pause by hand away")
        #expect(!PodcastAutoDownloadRules.takes(hasPhase: true, partial: false, begunByRun: false, pausedByHand: false, failedByHand: false))
    }

    @Test("in the same session the run takes an episode whose download by hand failed with its mark, and owns it")
    func theRunTakesAFailureByHandInTheSession() async {
        let s = Show(keep: 1)
        defer { s.end() }
        let disk = Disk()
        disk.phases[s.e[0]] = .failed("offline")
        disk.partials = [s.e[0]]
        await withMark([s.e[0]], of: s) { await s.run(disk) }
        #expect(disk.asked == [s.e[0]], "the run left a download by hand that failed: \(disk.asked)")
        #expect(s.owned == [s.e[0]])
    }

    @Test("after a launch the run takes a partial folder whose download by hand failed with its mark")
    func theRunTakesAFailureByHandAfterALaunch() async {
        let s = Show(keep: 1)
        defer { s.end() }
        let disk = Disk()
        disk.partials = [s.e[0]]
        await withMark([s.e[0]], of: s) { await s.run(disk) }
        #expect(disk.asked == [s.e[0]], "the run left the partial folder of a failure by hand: \(disk.asked)")
    }

    @Test("the mark lifts only the claim by hand: a switched off show, an episode beyond the count and no Wi-Fi still hold")
    func theMarkLiftsOnlyTheClaimByHand() async {
        let off = Show(keep: 1)
        defer { off.end() }
        off.settings.defaults.set(false, forKey: PodcastAutoDownload.flagKey(off.show.id))
        let offDisk = Disk()
        offDisk.partials = [off.e[0]]
        await withMark([off.e[0]], of: off) { await off.run(offDisk) }
        #expect(offDisk.asked.isEmpty, "a show without automatic download took a marked episode")

        let beyond = Show(keep: 1)
        defer { beyond.end() }
        let beyondDisk = Disk()
        beyondDisk.downloaded = [beyond.e[0]]
        beyondDisk.partials = [beyond.e[3]]
        await withMark([beyond.e[3]], of: beyond) { await beyond.run(beyondDisk) }
        #expect(!beyondDisk.asked.contains(beyond.e[3]), "a marked episode beyond the count was loaded")

        let cellular = Show(keep: 1)
        defer { cellular.end() }
        let cellularDisk = Disk()
        cellularDisk.partials = [cellular.e[0]]
        await withMark([cellular.e[0]], of: cellular) { await cellular.run(cellularDisk, wifi: false) }
        #expect(cellularDisk.asked.isEmpty, "a marked episode was loaded without Wi-Fi")
    }

    @Test("no storm: a marked episode that fails again is tried at most once a run, and not at all offline")
    func aMarkedEpisodeIsTriedOnceARun() async {
        let s = Show(keep: 1)
        defer { s.end() }
        let disk = Disk()
        disk.phases[s.e[0]] = .failed("offline")
        disk.partials = [s.e[0]]
        disk.begins = { id in disk.phases[id] = .failed("no room"); return false }
        await withMark([s.e[0]], of: s) {
            await s.run(disk, wifi: false)
            await s.run(disk, wifi: false)
            #expect(disk.asked.isEmpty, "a run without Wi-Fi tried the episode")
            await s.run(disk)
            await s.run(disk)
        }
        #expect(disk.asked == [s.e[0], s.e[0]], "not one try a run: \(disk.asked)")
    }

    @Test("the mark lies with the device like the pause and is read the same way")
    func theMarkIsTheDevicesLikeThePause() {
        #expect(UserChoiceCatalog.statics[DownloadManager.failedByHandKey] == UserChoiceCatalog.statics[DownloadManager.pausedByHandKey],
                "the mark is not classed like the pause")
    }
}
#endif
