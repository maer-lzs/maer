// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Combine
@testable import Maer

/// The one channel of playback notices: which notice shows as the pill, how
/// long, what stays behind it, and the log of all of them.
@MainActor
struct PlaybackNoticesTests {
    /// A channel with its own folder; its timers stand until the case ends them.
    private func channel(timer: HandTimer = HandTimer()) -> (PlaybackNotices, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("notices-\(UUID().uuidString)")
        return (PlaybackNotices(expirySeconds: 4, ablage: Ablage(directory: folder), pause: { await timer.pause($0) }), folder)
    }

    /// The short time of the pill is over.
    private func endTheShortTime(_ timer: HandTimer, of notices: PlaybackNotices) async {
        await eventually("the pill has its timer") { !timer.seconds.isEmpty }
        #expect(timer.seconds.allSatisfy { $0 == 4 }, "the pill has another time than the channel's: \(timer.seconds)")
        timer.end()
        await eventually("the pill is gone") { notices.shown == nil }
    }

    @Test("every case has its line: sync infos only into the log, jumps short, conflict short as an error, halt errors until play")
    func everyCaseHasItsRow() {
        typealias Row = (pops: Bool, holds: Bool, error: Bool)
        let table: [PlaybackNotice.Kind: Row] = [
            .saved: (false, false, false), .queued: (false, false, false), .offline: (false, false, false),
            .bookmarkRefused: (false, false, false),
            .serverAdopted: (true, false, false), .localUsed: (true, false, false),
            .conflict: (true, false, true), .downloadUnreadable: (true, false, true),
            .trackFailed: (true, true, true), .streamFailed: (true, true, true),
            .loadFailed: (true, true, true), .downloadUnreadableOffline: (true, true, true),
            .syncFailed: (true, false, true), .openFailed: (true, false, true), .cannotPlay: (true, true, true),
            .waitingForNetwork: (true, true, false),
            .songSkipped: (true, false, false),
        ]
        #expect(Set(table.keys) == Set(PlaybackNotice.Kind.allCases), "a case without a row, or a row without a case")
        for (kind, row) in table {
            let answer = NoticeRule.answer(kind)
            #expect(answer == NoticeRule.Answer(pops: row.pops, holdsUntilPlay: row.holds, isError: row.error), "\(kind)")
        }
    }

    @Test("sync infos do not pop up and are still in the log")
    func syncInfosOnlyGoToTheLog() {
        let (notices, folder) = channel()
        defer { try? FileManager.default.removeItem(at: folder) }
        for notice in [PlaybackNotice.saved, .queued, .offline] { notices.show(notice, title: "Buch") }
        #expect(notices.shown == nil, "a sync info popped up")
        #expect(notices.log.map(\.kind) == [.saved, .queued, .offline])
        #expect(notices.log.allSatisfy { $0.title == "Buch" })
    }

    @Test("an error that halted playback: the pill goes after the short deadline, the error stays held and falls only on play")
    func aStoppingErrorHoldsUntilPlay() async {
        let timer = HandTimer()
        let (notices, folder) = channel(timer: timer)
        defer { try? FileManager.default.removeItem(at: folder) }
        notices.show(.loadFailed(.network), title: nil)
        #expect(notices.shown == .loadFailed(.network) && notices.held == .loadFailed(.network))
        await endTheShortTime(timer, of: notices)
        #expect(notices.held == .loadFailed(.network), "the stopping error went with its pill")
        notices.played()
        #expect(notices.shown == nil && notices.held == nil, "a start did not let the stopping error fall")
        notices.show(.serverAdopted, title: nil)
        #expect(notices.shown == .serverAdopted)
        await endTheShortTime(timer, of: notices)
    }

    @Test("an info after an error does not replace it")
    func anInfoDoesNotReplaceAnError() {
        let (notices, folder) = channel()
        defer { try? FileManager.default.removeItem(at: folder) }
        notices.show(.conflict, title: nil)
        notices.show(.serverAdopted, title: nil)
        #expect(notices.shown == .conflict)
        #expect(notices.log.map(\.kind) == [.conflict, .serverAdopted], "the info is not in the log")
    }

    @Test("a short error over a halt error: after its deadline the pill is empty, the halt error stays held")
    func aHeldErrorOutlastsAShortOne() async {
        let timer = HandTimer()
        let (notices, folder) = channel(timer: timer)
        defer { try? FileManager.default.removeItem(at: folder) }
        notices.show(.loadFailed(.server), title: nil)
        notices.show(.conflict, title: nil)
        #expect(notices.shown == .conflict, "the precondition: the short error lies over the held one")
        await eventually("both notices have their timer") { timer.seconds.count == 2 }
        await endTheShortTime(timer, of: notices)
        #expect(notices.held == .loadFailed(.server), "the player still stands, but the channel forgot why")
    }

    @Test("another title takes the halt error of the previous one along")
    func anotherTitleTakesTheHeldError() {
        let (notices, folder) = channel()
        defer { try? FileManager.default.removeItem(at: folder) }
        notices.show(.trackFailed, title: nil)
        notices.titleChanged()
        #expect(notices.shown == nil && notices.held == nil)
    }

    /// Every held error alike: its pill goes after the short time, then the
    /// error stands outside the pill (the bar's second line, the line under
    /// the full player's controls) until the next start or change of title.
    /// Only the wait keeps its pill.
    @Test("every halt error: pill short, afterwards it stands outside the pill until the next start or title change; only waiting holds the pill")
    func everyHeldErrorLeavesThePillAndStaysHeld() {
        let held: [PlaybackNotice] = [.trackFailed, .streamFailed, .loadFailed(.network), .downloadUnreadableOffline,
                                      .cannotPlay("Kein Titel")]
        #expect(Set(held.map(\.kind)) == Set(PlaybackNotice.Kind.allCases.filter {
            NoticeRule.answer($0).holdsUntilPlay && NoticeRule.answer($0).isError
        }), "the list of held errors is not the rule's")
        for notice in held {
            let answer = NoticeRule.answer(notice.kind)
            #expect(answer.pillExpires, "\(notice.kind) keeps its pill")
            let shown = NoticeRule.next(NoticeRule.State(), .show(notice))
            #expect(NoticePlacement.heldOutsidePill(shown: shown.shown, held: shown.held) == nil,
                    "\(notice.kind) stands twice while its pill shows")
            let after = NoticeRule.next(shown, .expired(notice))
            #expect(after == NoticeRule.State(shown: nil, held: notice), "\(notice.kind) after its time: \(after)")
            #expect(NoticePlacement.heldOutsidePill(shown: after.shown, held: after.held) == notice,
                    "\(notice.kind) said nothing after its pill")
            // An info and the wait push aside no held error, not even one
            // whose pill is gone.
            for info in [PlaybackNotice.serverAdopted, .waitingForNetwork] {
                #expect(NoticeRule.next(after, .show(info)) == after, "\(info.kind) pushed \(notice.kind) aside")
            }
            #expect(NoticeRule.next(after, .streamResumed) == after, "the stream running again took \(notice.kind)")
            for event in [NoticeRule.Event.played, .titleChanged] {
                let gone = NoticeRule.next(after, event)
                #expect(gone == NoticeRule.State(), "\(notice.kind) stayed over \(event)")
                #expect(NoticePlacement.heldOutsidePill(shown: gone.shown, held: gone.held) == nil)
            }
            #expect(notice.barWords != nil, "\(notice.kind) has no words for the bar")
        }
        // Only held errors have words for the bar.
        let others: [PlaybackNotice] = [.saved, .serverAdopted, .localUsed, .queued, .offline, .conflict,
                                        .downloadUnreadable, .syncFailed, .openFailed("x", .network), .waitingForNetwork,
                                        .bookmarkRefused, .songSkipped]
        #expect(Set(others.map(\.kind)).union(held.map(\.kind)) == Set(PlaybackNotice.Kind.allCases))
        for notice in others { #expect(notice.barWords == nil, "\(notice.kind) speaks on the bar") }
        let wait = NoticeRule.answer(.waitingForNetwork)
        #expect(!wait.pillExpires, "the wait lost its pill")
        let waiting = NoticeRule.next(NoticeRule.State(), .show(.waitingForNetwork))
        #expect(NoticeRule.next(waiting, .expired(.waitingForNetwork)) == waiting)
        #expect(NoticePlacement.heldOutsidePill(shown: nil, held: .waitingForNetwork) == nil, "the wait stood on the bar")
        // A short notice over the wait gives the pill back to it.
        let over = NoticeRule.next(waiting, .show(.serverAdopted))
        #expect(NoticeRule.next(over, .expired(.serverAdopted)).shown == .waitingForNetwork)
    }

    /// The error forms measured at a host that answers 401, 403, 404, 500,
    /// at a closed port and at a missing local file (AVPlayerItem.error).
    @Test("the cause of a load error by the measured form, an unknown error is not the network")
    func theCauseOfALoadFailure() {
        func error(_ domain: String, _ code: Int, under: Int? = nil) -> NSError {
            let info: [String: Any] = under.map { [NSUnderlyingErrorKey: NSError(domain: NSOSStatusErrorDomain, code: $0)] } ?? [:]
            return NSError(domain: domain, code: code, userInfo: info)
        }
        let table: [(String, NSError?, Bool, NoticeCause)] = [
            ("401", error(NSURLErrorDomain, -1013, under: -16840), true, .server),
            ("403", error("AVFoundationErrorDomain", -11849, under: -12873), true, .unknown),
            ("404", error(NSURLErrorDomain, -1100, under: -12938), true, .server),
            ("500", error(NSURLErrorDomain, -1008, under: -16847), true, .server),
            ("closed port", error(NSURLErrorDomain, -1004, under: -1004), true, .server),
            ("no internet", error(NSURLErrorDomain, -1009), true, .network),
            ("timeout", error(NSURLErrorDomain, -1001), true, .unknown),
            ("missing file", error("AVFoundationErrorDomain", -11800, under: -17913), true, .file),
            ("no error", nil, true, .unknown),
            ("offline, whatever it says", error(NSURLErrorDomain, -1008), false, .network),
        ]
        for (name, error, online, cause) in table {
            #expect(NoticeCause.of(error, online: online) == cause, "\(name)")
        }
        #expect(NoticeCause.network.icon == "wifi.exclamationmark")
        for cause in [NoticeCause.server, .file, .unknown] { #expect(cause.icon == "exclamationmark.triangle") }
        #expect(NoticeCause.nothingYet.icon == "info.circle", "nothing played yet draws a fault")
        #expect(PlaybackNotice.loadFailed(.unknown).icon == "exclamationmark.triangle", "not knowing drew the network")
    }

    /// The name of a home server is unknown while its VPN is off, and the
    /// device is online all the while.
    @Test("a server whose name is not found sends nobody online who is online, and still leaves out no song")
    func aNameNotFoundIsNoMissingNetwork() {
        func cause(_ code: Int, online: Bool = true) -> NoticeCause {
            NoticeCause.of(NSError(domain: NSURLErrorDomain, code: code), online: online)
        }
        for code in [NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed] {
            #expect(PlaybackNotice.loadFailed(cause(code)).label == String(localized: "Could not load. Tap play to try again."), "\(code)")
            #expect(PlaybackNotice.loadFailed(cause(code, online: false)).label == String(localized: "No connection. Tap play once you are online again."), "\(code)")
            #expect(!FailedLoad.goesPastASong(at: 0, lost: [0], online: true, cause: cause(code)), "\(code)")
        }
        #expect(PlaybackNotice.loadFailed(cause(NSURLErrorNotConnectedToInternet)).label == String(localized: "No connection. Tap play once you are online again."))
    }

    @Test("the log lies on disk, a new start reads it, old lines and too many lines drop")
    func theLogLastsAndStaysSmall() async {
        let (notices, folder) = channel()
        defer { try? FileManager.default.removeItem(at: folder) }
        notices.show(.conflict, title: "A")
        await notices.awaitPendingSave()
        let again = PlaybackNotices(ablage: Ablage(directory: folder))
        #expect(again.log.map(\.kind) == [.conflict], "a restart lost the log")
        let now = 1_000_000_000.0
        func entry(_ at: Double) -> NoticeLogEntry {
            NoticeLogEntry(id: UUID(), at: at, kind: .saved, label: "", icon: "", title: nil)
        }
        let old = entry(now - NoticeLogEntry.maxAge - 1)
        let kept = NoticeLogEntry.trimmed([old, entry(now - 10)], now: now)
        #expect(kept.count == 1 && kept.first?.at == now - 10, "an entry older than the limit stayed")
        let many = (0..<(NoticeLogEntry.limit + 5)).map { entry(now - Double($0)) }.reversed()
        #expect(NoticeLogEntry.trimmed(Array(many), now: now).count == NoticeLogEntry.limit)
    }

    /// A bookmark the server refused for good is
    /// said under Notices too, once per refusal, without a pill.
    @Test("every refused bookmark is one line in the log, with its book where known, and no pill")
    func refusedBookmarksAreLines() {
        let (notices, folder) = channel()
        defer { try? FileManager.default.removeItem(at: folder) }
        notices.bookmarksRefused([(itemId: "li_a", title: "Buch A"), (itemId: "li_b", title: nil)])
        #expect(notices.log.map(\.kind) == [.bookmarkRefused, .bookmarkRefused], "lines: \(notices.log.map(\.kind))")
        #expect(notices.log.map(\.title) == ["Buch A", nil])
        #expect(notices.log.first?.label == String(localized: "The server refused a bookmark made on this device. It stays on this device and is not sent again."))
        #expect(notices.shown == nil, "a refused bookmark popped up over playback")
    }

    /// A later build writes a kind this one does not know. The log is one
    /// document of lines; one line that does not read is that line, not
    /// the whole log.
    @Test("a line of an unknown kind drops alone, the lines around it stay")
    func aLineOfAnUnknownKindDropsAlone() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("notices-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let at = Date().timeIntervalSince1970 - 60
        func line(_ kind: String, _ title: String) -> String {
            #"{"id":"\#(UUID().uuidString)","at":\#(at),"kind":"\#(kind)","label":"L","icon":"i","title":"\#(title)"}"#
        }
        let document = "[" + [line("conflict", "A"), line("fromALaterBuild", "B"), line("saved", "C")].joined(separator: ",") + "]"
        try Data(document.utf8).write(to: folder.appendingPathComponent(PlaybackNotices.documentName))

        let notices = PlaybackNotices(ablage: Ablage(directory: folder))

        #expect(notices.log.map(\.kind) == [.conflict, .saved], "one unknown line took the log: \(notices.log.map(\.kind))")
        #expect(notices.log.map(\.title) == ["A", "C"])
    }

    @Test("every start of playback drops the halt error, also from the lock screen and headphones")
    func everyStartLetsTheStoppingErrorFall() throws {
        let id = "rss:notice-start:\(UUID().uuidString)"
        let media = LibraryItemMedia(metadata: nil, duration: 100, chapters: nil, tracks: nil)
        let (notices, folder) = channel()
        defer { try? FileManager.default.removeItem(at: folder) }
        let coordinator = CoordinatorRig.make(provider: MockProvider(), notices: notices)
        coordinator._seedActivePlayerForUITest(item: LibraryItem(id: id, media: media, addedAt: nil),
                                               detail: LibraryItemDetail(id: id, media: media, userMediaProgress: nil),
                                               chapters: [], currentChapterIndex: 0, isFallback: false)
        let model = try #require(coordinator.viewModel)
        model.showSourceHint(.loadFailed(.network))
        #expect(notices.shown == .loadFailed(.network), "the precondition: the stopping error stands")
        // The seeded model built no player: its play is no start, and the
        // error of the load stays (a load that failed starts nothing).
        model.play(caller: "remote")
        #expect(notices.shown == .loadFailed(.network), "a play that started nothing let the error fall")
        // Every start, from any way in, passes the one signal of a start.
        model.playbackStarts.send()
        #expect(notices.shown == nil, "a start did not let the stopping error fall")
        model.pause()
    }

    /// A start is a start by whichever door: the play itself, the button,
    /// and the check with the server that the lock screen, the headphones
    /// and the car go through. Who may call the bare play is
    /// `ResumeStandTests.everyWayToPlayOnAsksFirst`.
    @Test("every door to playback says one start", .heldTrack, .ownStores)
    func everyStartGoesThroughPlay() async throws {
        let id = "notice-doors-\(UUID().uuidString)"
        let server = CutOffServer(file: try HeldTrack.address(), position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        defer { model.stop(); ListeningStore.clearBackup(id) }
        try #require(model.player != nil, "the precondition: the load built a player")
        model.takesTheSession = {}
        var starts = 0
        let heard = model.playbackStarts.sink { starts += 1 }
        defer { heard.cancel() }
        model.play(caller: "witness")
        #expect(starts == 1, "the play itself")
        model.pause()
        await model.playWithServerCheck(caller: "remote play")
        #expect(starts == 2, "the check with the server")
        model.pause()
        model.togglePlayPause()
        await eventually("the button says a start") { starts == 3 }
    }

    /// The real attach: a title that cannot play says so over the change of
    /// title that brings it, and the next title takes that error with it.
    @Test("the halt error from loading survives the title change that brings it; the next title takes it along")
    func aStoppingErrorOfTheLoadOutlivesTheChange() throws {
        let media = LibraryItemMedia(metadata: nil, duration: 100, chapters: nil, tracks: nil)
        let (notices, folder) = channel()
        defer { try? FileManager.default.removeItem(at: folder) }
        let coordinator = CoordinatorRig.make(provider: MockProvider(), notices: notices)
        func seed(_ id: String, _ notice: PlaybackNotice?) {
            coordinator._seedActivePlayerForUITest(item: LibraryItem(id: id, media: media, addedAt: nil),
                                                   detail: LibraryItemDetail(id: id, media: media, userMediaProgress: nil),
                                                   chapters: [], currentChapterIndex: 0, isFallback: false,
                                                   noticeBeforeAttach: notice)
        }
        seed("rss:notice-a:\(UUID().uuidString)", .cannotPlay("Kein Titel"))
        #expect(notices.shown == .cannotPlay("Kein Titel"), "the change of title swallowed its own stopping error")
        seed("rss:notice-b:\(UUID().uuidString)", nil)
        #expect(notices.shown == nil, "the previous title's stopping error stayed over the next title")
    }

    @Test("a message from loading arrives even though the model attaches to the coordinator only afterwards")
    func aNoticeOfTheLoadArrives() throws {
        let id = "rss:notice-load:\(UUID().uuidString)"
        let media = LibraryItemMedia(metadata: nil, duration: 100, chapters: nil, tracks: nil)
        let (notices, folder) = channel()
        defer { try? FileManager.default.removeItem(at: folder) }
        let coordinator = CoordinatorRig.make(provider: MockProvider(), notices: notices)
        coordinator._seedActivePlayerForUITest(item: LibraryItem(id: id, media: media, addedAt: nil),
                                               detail: LibraryItemDetail(id: id, media: media, userMediaProgress: nil),
                                               chapters: [], currentChapterIndex: 0, isFallback: false,
                                               noticeBeforeAttach: .localUsed)
        #expect(notices.shown == .localUsed, "a notice said during the load was lost at the attach")
        #expect(notices.log.map(\.kind) == [.localUsed])
    }

    @Test("a title without a track says so in the pill until the next start, in the large player exactly once", .ownStores)
    func aTitleThatCannotPlaySaysSo() async {
        let id = "rss:notice-cannot:\(UUID().uuidString)"
        let detail = LibraryItemDetail(id: id, media: LibraryItemMedia(metadata: nil, duration: 100, chapters: nil, tracks: nil),
                                       userMediaProgress: nil)
        let model = PlayerViewModel(provider: MockProvider(), stats: OwnStats.make())
        await model.load(item: detail)
        #expect(model.sourceHint?.kind == .cannotPlay, "the load error stayed in the full player only")
        let line = model.errorMessage
        #expect(line == nil, "the full player says the sentence twice, in the pill and on the line: \(String(describing: line))")
        #expect(NoticeRule.answer(.cannotPlay).holdsUntilPlay)
    }

    @Test("a failed opening is the pill of the channel, the large player shows the same sentence")
    func aFailedOpenIsThePill() {
        let (notices, folder) = channel()
        defer { try? FileManager.default.removeItem(at: folder) }
        let coordinator = CoordinatorRig.make(provider: MockProvider(), notices: notices)
        coordinator.sayOpenFailure("Offline. Nicht geladen.", cause: .network, title: "Buch")
        #expect(notices.shown == .openFailed("Offline. Nicht geladen.", .network))
        #expect(notices.shown?.icon == "wifi.exclamationmark")
        #expect(coordinator.loadError == "Offline. Nicht geladen.")
        #expect(notices.log.last?.title == "Buch")
    }

    /// The two ways a stand of a title goes to its server.
    nonisolated enum Write: CaseIterable, Sendable { case position, mark }

    /// A save that fails for another reason than the network: the pill says
    /// it once per change into the failure, and because the pill goes after
    /// its time, the sentence with its code stays as the line under the
    /// controls until a save lands.
    @Test("a save the server refuses is said once, and its sentence outlasts the pill", .heldTrack, .ownStores, arguments: Write.allCases)
    func aFailedSaveIsSaidOnceAndItsSentenceStays(write: Write) async throws {
        let id = "notice-sync-\(UUID().uuidString)"
        let server = CutOffServer(file: try HeldTrack.address(), position: 5)
        let refusal = APIError.http(500, "refused")
        server.write = { _, _, _, _ in throw refusal }
        let timer = HandTimer()
        let (notices, folder) = channel(timer: timer)
        defer { try? FileManager.default.removeItem(at: folder) }
        let coordinator = CoordinatorRig.make(provider: server, notices: notices)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        coordinator._testAdopt(model)
        await model.reconcileWithServer()
        #expect(model.startSourceResolved, "the precondition: the server answered the start, so a save goes out")
        // The loaded player's own ticks would write its place back.
        model.player = nil
        for round in 1...2 {
            switch write {
            case .position:
                model.isPlaying = true
                model.currentTime = 20 + Double(round)
                await model.syncProgress(.pause)
            case .mark:
                await model.toggleFinished()
            }
        }
        #expect(model.syncStatus == .failed)
        #expect(notices.log.filter { $0.kind == .syncFailed }.count == 1, "said on every round, or not at all: \(notices.log.map(\.kind))")
        // Every timer ends until no pill stands.
        await eventually("the pill is gone") {
            timer.end()
            return notices.shown == nil
        }
        let line = try #require(model.errorMessage, "the failure went with its pill")
        #expect(line.contains(ErrorSentence.of(refusal)), "the line does not say why: \(line)")
        #expect(NoticePlacement.linesUnderControls(shown: nil, held: notices.held, pillHasRoom: true, error: line).contains(line),
                "the line has no place under the controls")
        model.stop()
        // may be nil: a stop of a silent player keeps no round, nothing is asked of it here
        await model.stopRound?.value
        await SyncQueue.shared.remove(itemId: id, ifStill: SyncQueue.shared.pendingUpdate(itemId: id))
        ListeningStore.clearBackup(id)
        ListeningStore.forgetUserDeleted(id)
    }

    /// The real open, not the door alone: offline, a title that is not on
    /// the device says so with the network symbol; an open nobody asked for
    /// says nothing.
    @Test("offline the real opening of a title not downloaded says so with the Wi-Fi symbol, an opening without a gesture stays silent", .ownStores)
    func theRealOpenSaysOfflineWithTheNetwork() async {
        let (notices, folder) = channel()
        defer { try? FileManager.default.removeItem(at: folder) }
        let coordinator = CoordinatorRig.make(provider: MockProvider(), notices: notices)
        let item = LibraryItem(id: "notice-open-\(UUID().uuidString)", media: Self.media, addedAt: nil)
        await Reachability.$assumed.withValue(false) {
            await coordinator.open(item: item, origin: .restore)
        }
        #expect(notices.shown == nil, "an open nobody asked for spoke")
        await Reachability.$assumed.withValue(false) {
            await coordinator.open(item: item, origin: .gesture)
        }
        guard case .openFailed(_, let cause)? = notices.shown else {
            Issue.record("the offline open said nothing in the channel: \(String(describing: notices.shown))")
            return
        }
        #expect(cause == .network, "offline open drew \(cause)")
        #expect(notices.shown?.icon == "wifi.exclamationmark")
        #expect(coordinator.loadError != nil, "the full player's screen lost the sentence")
    }

    private static let media = LibraryItemMedia(metadata: nil, duration: 100, chapters: nil, tracks: nil)

    @Test("a tap on the pill leads to the question only for a conflict, and only where the question can be opened")
    func thePillTakesOnlyItsOwnCapsule() {
        let notices: [PlaybackNotice] = [.saved, .serverAdopted, .localUsed, .queued, .offline, .conflict, .trackFailed, .streamFailed,
                                         .loadFailed(.network), .downloadUnreadable, .downloadUnreadableOffline, .syncFailed,
                                         .openFailed("x", .network), .cannotPlay("x"), .waitingForNetwork, .bookmarkRefused, .songSkipped]
        #expect(Set(notices.map(\.kind)) == Set(PlaybackNotice.Kind.allCases), "a notice is missing here")
        for notice in notices {
            #expect(ResumeMessageBanner.opensQuestion(notice, canDecide: true) == (notice.kind == .conflict), "\(notice.kind)")
            #expect(!ResumeMessageBanner.opensQuestion(notice, canDecide: false), "\(notice.kind) opens a question nobody holds")
        }
    }

    /// The sentences themselves, in German too, stand in the fence
    /// `PlayerWordsFenceTests` over the catalog.
    @Test("the two messages of an unreadable download say what becomes of the title")
    func theUnreadableDownloadSentencesStandAsDecided() {
        #expect(PlaybackNotice.downloadUnreadable.label == String(localized: "Download unreadable, playing from the server"))
        #expect(PlaybackNotice.downloadUnreadableOffline.label == String(localized: "Download unreadable. Online it plays from the server."))
        #expect(PlaybackNotice.downloadUnreadable.label != PlaybackNotice.downloadUnreadableOffline.label)
    }
}
#endif
