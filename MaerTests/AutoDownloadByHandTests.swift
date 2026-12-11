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
@Suite(.serialized)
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
        func download(item: LibraryItemDetail, provider: any AudioProvider, kind: DownloadKind?) async -> Bool {
            asked.append(item.id)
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
    /// `e[0]` the newest. Its keys and the note of the own downloads are
    /// put back afterwards.
    @MainActor
    private struct Show {
        let show: PodcastShow
        var e: [String] { show.episodes.map(\.guid) }
        let ownedBefore: Set<String>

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
            ownedBefore = PodcastAutoDownload.ownedByAutomation
            let defaults = UserDefaults.standard
            defaults.set(true, forKey: PodcastAutoDownload.flagKey(id))
            defaults.set(keep, forKey: PodcastAutoDownload.keepKey(id))
            defaults.set(direction.rawValue, forKey: PodcastAutoDownload.directionKey(id))
        }

        func own(_ ids: Set<String>) {
            PodcastAutoDownload.ownedByAutomation = ownedBefore.union(ids)
        }

        var owned: Set<String> { PodcastAutoDownload.ownedByAutomation.intersection(Set(e)) }

        func run(_ disk: Disk, wifi: Bool = true,
                 source: @escaping @MainActor @Sendable () -> any AudioProvider = { Source() }) async {
            var router = ItemRouter.empty
            router.provider = { _ in source() }
            await PodcastAutoDownload.run(shows: [show], router: router, disk: disk, wifi: { wifi })
        }

        func end() {
            let defaults = UserDefaults.standard
            for key in [PodcastAutoDownload.flagKey(show.id), PodcastAutoDownload.keepKey(show.id),
                        PodcastAutoDownload.directionKey(show.id), PodcastAutoDownload.errorKey(show.id)] {
                defaults.removeObject(forKey: key)
            }
            PodcastAutoDownload.ownedByAutomation = ownedBefore
        }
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

    @Test("between the details and the download the run asks the rule again, before its note of the session, with no wait after it", .needsTheSources)
    func theRuleIsAskedAgainAfterTheDetails() throws {
        let helpers = try #require(ProjectFileIntegrityTests.sourceTexts(in: ["Sources"])
            .first { $0.name == "PodcastHelpers.swift" }?.text, "the source of the run")
        let details = try #require(helpers.range(of: "try await provider.fetchItemDetail(itemId: item.id)"), "the details of the run")
        let load = try #require(helpers.range(of: "let began = await dm.download(item:", range: details.upperBound..<helpers.endIndex),
                                "the download of the run")
        let between = helpers[details.upperBound..<load.lowerBound]
        let ask = try #require(between.range(of: "PodcastAutoDownloadRules.takes("), "the run does not ask the rule after the details")
        let note = try #require(between.range(of: "begunThisSession.insert("), "the note of the session")
        #expect(ask.lowerBound < note.lowerBound, "the note of the session stands before the second question")
        #expect(!between.contains("await "), "a wait stands between the second question and the download")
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

    // MARK: - The answer of a download

    private func manager() throws -> (DownloadManager, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("auto-hand-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let database = MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path)
        return (DownloadManager(documents: directory, database: database), directory)
    }

    private static let track = ABSAudioTrack(index: 0, startOffset: 0, duration: 60,
                                             contentUrl: "/nowhere/0.mp3", metadata: nil)

    @Test("a download says it began nothing: the source may not keep the title, no track, the sign-in cannot be read")
    func aDownloadSaysWhenItBeganNothing() async throws {
        let (dm, directory) = try manager()
        defer { try? FileManager.default.removeItem(at: directory) }
        await dm.ensureScanned()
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
        let (dm, directory) = try manager()
        defer { try? FileManager.default.removeItem(at: directory) }
        await dm.ensureScanned()
        let began = await dm.download(item: Self.detail("auto-hand-began", tracks: [Self.track]),
                                      provider: Refusing(), kind: .podcasts)
        #expect(began)
    }

    @Test("every return of a download before its phase is set says false, and the one after says true", .needsTheSources)
    func everyEarlyReturnSaysFalse() throws {
        let text = try #require(ProjectFileIntegrityTests.sourceTexts(in: ["Sources"])
            .first { $0.name == "DownloadManager.swift" }?.text, "the source of the downloads")
        let start = try #require(text.range(of: "func download(item: LibraryItemDetail, provider: any AudioProvider, kind: DownloadKind?) async -> Bool"),
                                 "the download that answers")
        let rest = text[start.upperBound...]
        let begin = try #require(rest.range(of: "phase[itemId] = .downloading(0)"), "the line where the download begins")
        let before = rest[..<begin.lowerBound]
        let returns = before.components(separatedBy: "return").dropFirst()
            .map { $0.prefix { !$0.isNewline && $0 != "}" }.trimmingCharacters(in: .whitespaces) }
        #expect(returns.count >= 8, "the precondition: the early returns were read, \(returns.count)")
        #expect(returns.allSatisfy { $0 == "false" }, "an early return does not say false: \(returns)")
        let end = try #require(rest.range(of: "\n    }\n"), "the end of the download")
        let after = rest[begin.upperBound..<end.lowerBound]
        #expect(after.contains("return true"), "the download does not say it began")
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

    @Test("the run reads the answer of its download, and writes its entry in one place", .needsTheSources)
    func theRunReadsTheAnswer() throws {
        let sources = ProjectFileIntegrityTests.sourceTexts(in: ["Sources"])
        #expect(!sources.isEmpty, "the precondition: the sources were read")
        let inserts = sources.reduce(0) { $0 + $1.text.components(separatedBy: "ownedByAutomation.insert(").count - 1 }
        #expect(inserts == 1, "the entry is written in \(inserts) places")
        let helpers = try #require(sources.first { $0.name == "PodcastHelpers.swift" }?.text)
        #expect(helpers.contains("let began = await dm.download(item:"), "the run does not read whether its download began")
        #expect(helpers.contains("PodcastAutoDownloadRules.takes("), "the run does not ask the rule")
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
        #expect(!disk.deleted.isEmpty, "nothing went over the count")
        #expect(s.owned.isSubset(of: [s.e[3], s.e[4]]))
    }

    // MARK: - A download by hand that failed

    /// The mark of a download by hand that failed, put back afterwards.
    private func withMark(_ ids: Set<String>, _ body: () async -> Void) async {
        let kept = DownloadManager.failedByHand
        DownloadManager.failedByHand = kept.union(ids)
        await body()
        DownloadManager.failedByHand = kept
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
        await withMark([s.e[0]]) { await s.run(disk) }
        #expect(disk.asked == [s.e[0]], "the run left a download by hand that failed: \(disk.asked)")
        #expect(s.owned == [s.e[0]])
    }

    @Test("after a launch the run takes a partial folder whose download by hand failed with its mark")
    func theRunTakesAFailureByHandAfterALaunch() async {
        let s = Show(keep: 1)
        defer { s.end() }
        let disk = Disk()
        disk.partials = [s.e[0]]
        await withMark([s.e[0]]) { await s.run(disk) }
        #expect(disk.asked == [s.e[0]], "the run left the partial folder of a failure by hand: \(disk.asked)")
    }

    @Test("the mark lifts only the claim by hand: a switched off show, an episode beyond the count and no Wi-Fi still hold")
    func theMarkLiftsOnlyTheClaimByHand() async {
        let off = Show(keep: 1)
        defer { off.end() }
        UserDefaults.standard.set(false, forKey: PodcastAutoDownload.flagKey(off.show.id))
        let offDisk = Disk()
        offDisk.partials = [off.e[0]]
        await withMark([off.e[0]]) { await off.run(offDisk) }
        #expect(offDisk.asked.isEmpty, "a show without automatic download took a marked episode")

        let beyond = Show(keep: 1)
        defer { beyond.end() }
        let beyondDisk = Disk()
        beyondDisk.downloaded = [beyond.e[0]]
        beyondDisk.partials = [beyond.e[3]]
        await withMark([beyond.e[3]]) { await beyond.run(beyondDisk) }
        #expect(!beyondDisk.asked.contains(beyond.e[3]), "a marked episode beyond the count was loaded")

        let cellular = Show(keep: 1)
        defer { cellular.end() }
        let cellularDisk = Disk()
        cellularDisk.partials = [cellular.e[0]]
        await withMark([cellular.e[0]]) { await cellular.run(cellularDisk, wifi: false) }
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
        await withMark([s.e[0]]) {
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
