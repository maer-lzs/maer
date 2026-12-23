// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AppIntents
import Foundation
import Testing
@testable import Maer

/// Continue listening has one decision (`ResumeTarget.pick`) and one door
/// (`PlayerCoordinator.resume`): Siri, the quick action and the widget's
/// link reach it through the library view, the widget's play command from
/// the app's process; neither carries a decision of its own.
@MainActor
struct ResumeTargetTests {
    @Test("the decision as a table: Siri title above all, open player before last heard, waiting only while the library loads")
    func theDecision() {
        typealias Row = (named: String?, namedKnown: Bool, active: Bool, last: String?, lastKnown: Bool, loading: Bool, want: ResumeTarget)
        let rows: [Row] = [
            ("a", true, true, "b", true, false, .item("a")),
            ("a", false, true, "b", true, true, .waitForLibrary),
            ("a", false, true, "b", true, false, .nothing(missing: .item)),
            (nil, false, true, "b", true, false, .resumeActive),
            (nil, false, true, nil, false, true, .resumeActive),
            (nil, false, false, "b", true, false, .lastPlayed("b")),
            (nil, false, false, "b", false, true, .waitForLibrary),
            (nil, false, false, "b", false, false, .nothing(missing: .lastPlayedNotFound)),
            (nil, false, false, nil, false, false, .nothing(missing: .noLastPlayed)),
            (nil, false, false, nil, false, true, .waitForLibrary),
        ]
        for row in rows {
            let got = ResumeTarget.pick(namedItemId: row.named, namedItemKnown: row.namedKnown, hasActivePlayer: row.active,
                                        lastPlayedId: row.last, lastPlayedKnown: row.lastKnown, libraryLoading: row.loading)
            #expect(got == row.want, "\(row) gave \(got)")
        }
    }

    /// Each way of finding nothing has its own catalog key, so a new
    /// sentence for one case is a catalog value; only a device without a
    /// last played title says there is nothing to continue yet.
    @Test("nothing found says its own key per case: without a pointer nothing to resume yet, a pointer without a title and an unknown title one each")
    func eachNothingHasItsSentence() async {
        #expect(ResumeTarget.Missing.noLastPlayed.sentence.key == "Nothing to continue yet.")
        #expect(ResumeTarget.Missing.lastPlayedNotFound.sentence.key == "Nothing to resume: last played not found")
        #expect(ResumeTarget.Missing.item.sentence.key == "Nothing to resume: title not found")
        // Nothing played yet is said with the info symbol, a title gone with the triangle.
        #expect(PlaybackNotice.openFailed("", ResumeTarget.Missing.noLastPlayed.cause).icon == "info.circle")
        #expect(PlaybackNotice.openFailed("", ResumeTarget.Missing.lastPlayedNotFound.cause).icon == "exclamationmark.triangle")
        #expect(PlaybackNotice.openFailed("", ResumeTarget.Missing.item.cause).icon == "exclamationmark.triangle")
        // The log names each case by the word it had as text.
        #expect([ResumeTarget.Missing.item, .noLastPlayed, .lastPlayedNotFound].map(\.rawValue)
                    == ["item", "no last played", "last played not found"])
        // The door keeps its answer, so the view and the command say the
        // case they met.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("resume-notices-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let coordinator = CoordinatorRig.make(provider: MockProvider(), notices: PlaybackNotices(ablage: Ablage(directory: folder)))
        let library = LibraryViewModel(provider: MockProvider(), database: OwnDatabase.make())
        let target = await coordinator.resume(namedItemId: nil, by: .view, library: library, lastPlayedId: nil)
        #expect(target == .nothing(missing: .noLastPlayed))
        #expect(coordinator.lastResumeTarget == target, "the door forgot the case it met")
        // The sentence the person sees is the one of that case, with its symbol.
        let said = PlaybackNotice.openFailed(String(localized: ResumeTarget.Missing.noLastPlayed.sentence), ResumeTarget.Missing.noLastPlayed.cause)
        coordinator.sayNothingToResume()
        #expect(coordinator.notices.shown == said, "said \(String(describing: coordinator.notices.shown))")
    }

    @Test("view and command make the same decision at the door: a title of the library is last heard, an unknown one is nothing")
    func theViewAndTheCommandDecideAlike() async throws {
        let known = "resume-known-\(UUID().uuidString)"
        let library = LibraryViewModel(provider: MockProvider(), database: OwnDatabase.make())
        library.entries = [LibraryEntry(item: LibraryItem(id: known, media: nil, addedAt: nil), progress: nil)]
        let unknown = "resume-unknown-\(UUID().uuidString)"
        for (lastPlayed, want) in [(unknown, ResumeTarget.nothing(missing: .lastPlayedNotFound)), (known, .lastPlayed(known))] {
            var targets: [ResumeTarget] = []
            for caller in [PlayerCoordinator.ResumeCaller.view, .command] {
                let coordinator = CoordinatorRig.make(provider: MockProvider())
                // The open after the decision asks a server this host has
                // not; it fails without touching the queue or the context.
                await Reachability.$assumed.withValue(true) {
                    targets.append(await coordinator.resume(namedItemId: nil, by: caller, library: library, lastPlayedId: lastPlayed))
                }
            }
            #expect(targets == [want, want], "the view and the command decided apart: \(targets)")
        }
    }

    @Test("last heard, not in the session store, but resolvable: every kind is found by view and command")
    func everyKindResolvesBeyondTheSessionsMemory() async {
        let library = LibraryViewModel(provider: MockProvider(), database: OwnDatabase.make())
        let suffix = UUID().uuidString
        // Each id in the form its source builds: the seam replaces the
        // restore's chain, so the forms prove the door passes every one on.
        let ids = [SubsonicProvider.itemId(songId: suffix), JellyfinProvider.itemId(songId: suffix),
                   "abspod:show\(suffix):episode\(suffix)", "rss:feed\(suffix):\(suffix)",
                   "radio:\(suffix)", "lva:\(suffix)", "book-\(suffix)"]
        for id in ids {
            #expect(AppSession.shared.libraryItem(forId: id) == nil, "the precondition: \(id) is in the session's memory")
            var asked: [String] = []
            var targets: [ResumeTarget] = []
            for caller in [PlayerCoordinator.ResumeCaller.view, .command] {
                let coordinator = CoordinatorRig.make(provider: MockProvider())
                await Reachability.$assumed.withValue(true) {
                    targets.append(await coordinator.resume(namedItemId: nil, by: caller, library: library, lastPlayedId: id,
                                                            resolve: { lastId, _, allowsShowNewest in
                                                                asked.append("\(lastId) \(allowsShowNewest)")
                                                                return LibraryItem(id: lastId, media: nil, addedAt: nil)
                                                            }))
                }
            }
            #expect(targets == [.lastPlayed(id), .lastPlayed(id)], "\(id) was not found: \(targets)")
            #expect(asked == ["\(id) false", "\(id) false"], "the door asked for \(id) with the neighbour, and plays what it finds")
        }
    }

    @Test("last heard, an episode that dropped out of feed and history: the door does not play the newest of the show, it finds nothing")
    func theLastPlayedEpisodeNeverPlaysItsNeighbour() async {
        let library = LibraryViewModel(provider: MockProvider(), database: OwnDatabase.make())
        let suffix = UUID().uuidString
        let gone = "rss:feed:\(suffix)#gone"
        let newest = LibraryItem(id: "rss:feed:\(suffix)#newest", media: nil, addedAt: nil)
        var targets: [ResumeTarget] = []
        for caller in [PlayerCoordinator.ResumeCaller.view, .command] {
            let coordinator = CoordinatorRig.make(provider: MockProvider())
            await Reachability.$assumed.withValue(true) {
                targets.append(await coordinator.resume(namedItemId: nil, by: caller, library: library, lastPlayedId: gone,
                                                        resolve: { _, _, allowsShowNewest in
                                                            PlayerCoordinator.standbyTail(fetched: nil, showNewest: newest,
                                                                                          allowsShowNewest: allowsShowNewest).0
                                                        }))
            }
            #expect(coordinator.viewModel == nil, "the door opened a player for the show's newest episode")
        }
        #expect(targets == [.nothing(missing: .lastPlayedNotFound), .nothing(missing: .lastPlayedNotFound)],
                "the door continued another title than the last played: \(targets)")
        #expect(targets.allSatisfy { $0.findsNothing }, "nothing found must bring the sentence")
    }

    @Test("a named title (Siri, row of a widget), not in the session store, is found through the chain, never the neighbor")
    func aNamedTitleResolvesWithoutItsNeighbour() async {
        let library = LibraryViewModel(provider: MockProvider(), database: OwnDatabase.make())
        let suffix = UUID().uuidString
        for id in ["sub:song:\(suffix)", "jf:item:\(suffix)", "rss:feed:\(suffix)#ep", "radio:\(suffix)", "book-\(suffix)"] {
            #expect(AppSession.shared.libraryItem(forId: id) == nil, "the precondition: \(id) is in the session's memory")
            var asked: [String] = []
            var targets: [ResumeTarget] = []
            for caller in [PlayerCoordinator.ResumeCaller.view, .command] {
                let coordinator = CoordinatorRig.make(provider: MockProvider())
                await Reachability.$assumed.withValue(true) {
                    targets.append(await coordinator.resume(namedItemId: id, by: caller, library: library,
                                                            lastPlayedId: "resume-last-\(suffix)",
                                                            resolve: { namedId, _, allowsShowNewest in
                                                                asked.append("\(namedId) \(allowsShowNewest)")
                                                                return LibraryItem(id: namedId, media: nil, addedAt: nil)
                                                            }))
                }
            }
            #expect(targets == [.item(id), .item(id)], "\(id) was not found: \(targets)")
            #expect(asked == ["\(id) false", "\(id) false"], "the door asked for \(id) another way than the play on a foreign claim")
        }
    }

    @Test("a title asked before the library is read waits, and is found once the cold start has read it", .ownStores)
    func aRequestOutlivesTheColdStart() async {
        let id = "li_cold-\(UUID().uuidString)"
        let server = MockProvider()
        server.items = [CatalogDatabaseTests.item(id, title: "Alpha")]
        let library = LibraryViewModel(provider: server, database: OwnDatabase.make())
        library.fullListLoaded = {}
        let coordinator = CoordinatorRig.make(provider: server)
        // Only the list of the library knows the title.
        func ask() async -> ResumeTarget {
            await coordinator.resume(namedItemId: id, by: .view, library: library, lastPlayedId: nil,
                                     resolve: { named, entries, _ in entries.first { $0.id == named }?.item })
        }
        await Reachability.$assumed.withValue(true) {
            library.isLoading = true
            #expect(await ask() == .waitForLibrary, "a request that came before the library is dropped as not found")
            #expect(coordinator.viewModel == nil)
            library.isLoading = false
            await coordinator.restoreAtColdStart(library: library)
            #expect(await ask() == .item(id), "the title is not found after the start")
        }
    }

    @Test("a command without a title leaves no request: no order for the view, no player")
    func aCommandLeavesNoRequest() async {
        let before = (ResumeRequest.pending, ResumeRequest.pendingItemId)
        defer { (ResumeRequest.pending, ResumeRequest.pendingItemId) = before }
        ResumeRequest.pending = false
        ResumeRequest.pendingItemId = nil
        let library = LibraryViewModel(provider: MockProvider(), database: OwnDatabase.make())
        library.entries = [LibraryEntry(item: LibraryItem(id: "known", media: nil, addedAt: nil), progress: nil)]
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        let target = await coordinator.resume(namedItemId: nil, by: .command, library: library,
                                              lastPlayedId: "resume-none-\(UUID().uuidString)")
        #expect(target == .nothing(missing: .lastPlayedNotFound))
        #expect(!ResumeRequest.pending && ResumeRequest.pendingItemId == nil, "the command left a request the view would play later")
        #expect(coordinator.viewModel == nil)
    }

    @Test("the command without the app's worker does nothing, with it the worker runs exactly once")
    func theCommandRunsTheAppsWork() async throws {
        let before = ResumeListeningIntent.handler
        defer { ResumeListeningIntent.handler = before }
        ResumeListeningIntent.handler = nil
        _ = try await ResumeListeningIntent().perform()
        var runs: [String?] = []
        ResumeListeningIntent.handler = { runs.append($0); return true }
        _ = try await ResumeListeningIntent().perform()
        _ = try await ResumeListeningIntent(itemId: "row-title").perform()
        #expect(runs == [nil, "row-title"], "the work did not run once per command, with the title a row names")
    }

    @Test("if the command finds nothing, it brings the app to the front and it says so; if it finds something, the app stays in the background",
          arguments: [(true, true, [String]()), (false, true, ["front", "says"]),
                      // Where the system cannot bring the app to the front, nothing is said into the dark.
                      (false, false, ["front"])])
    func aCommandThatFindsNothingSaysSo(finds: Bool, comesToTheFront: Bool, want: [String]) async throws {
        var steps: [String] = []
        try await ResumeListeningIntent.run(itemId: "row-title", handler: { _ in finds }, saysNothing: { steps.append("says") },
                                            bringsAppToFront: { steps.append("front"); return comesToTheFront })
        #expect(steps == want)
    }

    @Test("only a target without a title finds nothing")
    func whatFindsNothing() {
        #expect(ResumeTarget.nothing(missing: .item).findsNothing && !ResumeTarget.waitForLibrary.findsNothing
                    && !ResumeTarget.lastPlayed("a").findsNothing && !ResumeTarget.resumeActive.findsNothing)
    }

    @Test("the link of the widget: without a title resume, with a title exactly that one, every id arrives intact")
    func theWidgetsLink() throws {
        let plain = ResumeLink.url(itemId: nil)
        #expect(plain.absoluteString == "maer://resume")
        #expect(ResumeLink.asksToResume(plain) && ResumeLink.itemId(in: plain) == nil)
        for id in ["li_book-1", "rss:https://feed.example/a?b=c&d#ep 1/ä", "sub:song:1", "lva:x+y=z"] {
            #expect(ResumeLink.itemId(in: ResumeLink.url(itemId: id)) == id, "\(id) did not come back")
        }
        #expect(ResumeLink.itemId(in: try #require(URL(string: "maer://resume/"))) == nil, "an empty title is a title")
        let other = try #require(URL(string: "https://maer.fm/resume/a"))
        #expect(!ResumeLink.asksToResume(other) && ResumeLink.itemId(in: other) == nil)
    }

    @Test("Siri says what it knows beforehand: resuming without a last heard title and without a player is nothing; a request stands at most two minutes")
    func siriIsHonestAndARequestHasATime() {
        #expect(ResumeAsk.continueFindsNothing(lastPlayedId: nil, hasActivePlayer: false))
        #expect(ResumeAsk.continueFindsNothing(lastPlayedId: "", hasActivePlayer: false))
        #expect(!ResumeAsk.continueFindsNothing(lastPlayedId: "li_1", hasActivePlayer: false))
        #expect(!ResumeAsk.continueFindsNothing(lastPlayedId: nil, hasActivePlayer: true))
        let asked = Date(timeIntervalSince1970: 1_000)
        #expect(ResumeAsk.stillStands(askedAt: asked, now: asked.addingTimeInterval(ResumeAsk.standsAtMost)))
        #expect(!ResumeAsk.stillStands(askedAt: asked, now: asked.addingTimeInterval(ResumeAsk.standsAtMost + 1)),
                "a request started a title long after it was made")
        #expect(ResumeAsk.stillStands(askedAt: nil, now: asked))
        // Every request, for a title or to continue, notes when it was made.
        let kept = (ResumeRequest.pending, ResumeRequest.pendingItemId, ResumeRequest.askedAt)
        defer { (ResumeRequest.pending, ResumeRequest.pendingItemId, ResumeRequest.askedAt) = kept }
        let asks: [@MainActor () -> Void] = [{ ResumeRequest.pending = true }, { ResumeRequest.pendingItemId = "li_1" },
                                             { ResumeRequest.askContinue() }]
        for ask in asks {
            ResumeRequest.askedAt = nil
            ask()
            #expect(ResumeRequest.askedAt.map { abs($0.timeIntervalSinceNow) < 60 } == true, "a request waits without end")
        }
        ResumeRequest.askedAt = nil
        ResumeRequest.pending = false
        ResumeRequest.pendingItemId = nil
        #expect(ResumeRequest.askedAt == nil, "the end of a request counts as a new one")
    }

    @Test("a maer: link is read strictly: only the form of the widget and a known id, otherwise it asks nothing")
    func theLinkIsReadStrictly() throws {
        typealias Check = ResumeLinkCheck
        #expect(Check.ask(in: ResumeLink.url(itemId: nil)) == .resume)
        #expect(Check.ask(in: try #require(URL(string: "maer://resume/"))) == .resume)
        for id in ["li_book-1", "rss:https://feed.example/a?b=c&d#ep 1/ä", "sub:song:1", "jf:book:7"] {
            #expect(Check.ask(in: ResumeLink.url(itemId: id)) == .title(id), "\(id) was refused")
        }
        for raw in ["maer://play/li_1", "maer://resume/li_1?autoplay=1", "maer://resume/li_1#x", "maer://user:pw@resume/li_1",
                    "maer://resume:99/li_1", "maer:resume", "maer://resume/evil:payload", "MAER://resume/li_1"] {
            #expect(Check.ask(in: try #require(URL(string: raw))) == nil, "\(raw) was taken")
        }
        #expect(Check.ask(in: ResumeLink.url(itemId: "rss:a\u{0007}b")) == nil, "a control character was taken")
        #expect(Check.ask(in: ResumeLink.url(itemId: "li_" + String(repeating: "x", count: Check.longestId))) == nil,
                "an endless title was taken")
    }

    /// The text between a function's head and the next `func` of the file.
    private func body(of head: String, in file: String) throws -> String {
        let text = try FetchAnswerTests.squeezedSource(file)
        let start = try #require(text.range(of: head), "\(head) is gone from \(file)")
        let rest = text[start.upperBound...]
        let end = rest.range(of: " func ")?.lowerBound ?? rest.endIndex
        return String(rest[..<end])
    }

    @Test("the command of the widget does not sit beside Siri's action of the same name in Shortcuts and search")
    func theWidgetsCommandIsNotListed() {
        #expect(!ResumeListeningIntent.isDiscoverable)
        #expect(ContinueListeningIntent.isDiscoverable, "Siri's own action is hidden as well")
    }

    /// The door waits while the title resolves; another title opened
    /// meanwhile wins over it (`WaitWindow`), and the door opens nothing.
    @Test("the door to resuming opens nothing if another title was opened during the resolving")
    func theDoorYieldsToATitleOpenedMeanwhile() async {
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        let library = LibraryViewModel(provider: MockProvider(), database: OwnDatabase.make())
        let other = LibraryItem(id: "opened-meanwhile-\(UUID().uuidString)", media: nil, addedAt: nil)
        let named = LibraryItem(id: "named-\(UUID().uuidString)", media: nil, addedAt: nil)
        _ = await coordinator.resume(namedItemId: named.id, by: .command, library: library, lastPlayedId: nil) { _, _, _ in
            coordinator._seedActivePlayerForUITest(
                item: other,
                detail: LibraryItemDetail(id: other.id, media: LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: nil),
                                          userMediaProgress: nil),
                chapters: [], currentChapterIndex: 0, isFallback: false)
            return named
        }
        #expect(coordinator.activeItem?.id == other.id, "the door opened its title over the one opened meanwhile")
    }

    /// The start of the app waits while the last title resolves; a title
    /// opened meanwhile stays.
    @Test("the restore at the start opens the last title, but not over one opened while it resolved", .ownStores, arguments: [true, false])
    func theRestoreYieldsToATitleOpenedMeanwhile(opensMeanwhile: Bool) async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let last = "last-\(UUID().uuidString)", other = "meanwhile-\(UUID().uuidString)"
        let coordinator = host.coordinator()
        defer { coordinator.viewModel?.stop() }
        AppStorageKeys.lastPlayedItemIdValue = last
        coordinator._testStandbyAnswer = { [unowned coordinator] id in
            if opensMeanwhile { await coordinator.open(item: TitleHost.item(other), autoplay: false) }
            return TitleHost.item(id)
        }
        await Reachability.$assumed.withValue(true) { await coordinator.restoreLastSession(from: []) }
        #expect(coordinator.activeItem?.id == (opensMeanwhile ? other : last))
        #expect(host.asked == [opensMeanwhile ? other : last], "the restore asked for its title too")
    }

    /// Holds the first open that asks the network, and says when it does.
    @MainActor
    private final class FirstOpen {
        private var held = false
        private let arrived = AsyncStream.makeStream(of: Void.self)
        private let goes = AsyncStream.makeStream(of: Void.self)
        var tap: Task<Void, Never>?
        func asks() async {
            guard !held else { return }
            held = true
            arrived.continuation.yield()
            for await _ in goes.stream { break }
        }
        func untilItAsks() async { for await _ in arrived.stream { break } }
        func release() { goes.continuation.yield() }
    }

    /// An open names its title only after the download scan and the network
    /// question: until then no title is open and one is on its way.
    @Test("the restore at the start leaves an open that still asks the network its turn", .ownStores)
    func theRestoreYieldsToAnOpenOnItsWay() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let last = "last-\(UUID().uuidString)", other = "on-its-way-\(UUID().uuidString)"
        let coordinator = host.coordinator()
        defer { coordinator.viewModel?.stop() }
        AppStorageKeys.lastPlayedItemIdValue = last
        let first = FirstOpen()
        coordinator._testAfterNetworkQuestion = { await first.asks() }
        coordinator._testStandbyAnswer = { [unowned coordinator] id in
            first.tap = Task { await coordinator.open(item: TitleHost.item(other), autoplay: false) }
            await first.untilItAsks()
            return TitleHost.item(id)
        }
        try await Reachability.$assumed.withValue(true) {
            await coordinator.restoreLastSession(from: [])
            first.release()
            try await TaskWait.required(first.tap, "the tapped open")
        }
        #expect(coordinator.activeItem?.id == other, "the restore opened its title over the tapped one")
        #expect(host.asked == [other])
    }

    /// The play on a foreign claim waits while its title resolves; a title
    /// opened meanwhile wins over it (`WaitWindow`).
    @Test("the play on a foreign claim opens nothing over a title opened while it resolved", .ownStores)
    func theClaimYieldsToATitleOpenedMeanwhile() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let claimed = "claimed-\(UUID().uuidString)", other = "meanwhile-\(UUID().uuidString)"
        let coordinator = host.coordinator()
        defer { coordinator.viewModel?.stop() }
        coordinator._testStandbyAnswer = { [unowned coordinator] id in
            await coordinator.open(item: TitleHost.item(other), autoplay: false)
            return TitleHost.item(id)
        }
        await Reachability.$assumed.withValue(true) { await coordinator.playForeignClaim(claimed) }
        #expect(coordinator.activeItem?.id == other, "the claim opened its title over the one opened meanwhile")
        #expect(host.asked == [other])
    }

    /// The later wish wins: the title that resolves late opens nothing over
    /// a shuffle asked for after it.
    @Test("a shuffle asked for while the door or a foreign claim resolves its title plays, and the earlier title does not open",
          .ownStores, arguments: [false, true])
    func aLaterShuffleOutlastsTheDoor(claims: Bool) async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let early = "early-\(UUID().uuidString)", drawn = "drawn-\(UUID().uuidString)"
        let coordinator = host.coordinator()
        defer { coordinator.viewModel?.stop() }
        let gate = AsyncStream<Void>.makeStream()
        var resolves = false
        coordinator._testStandbyAnswer = { id in
            resolves = true
            for await _ in gate.stream {}
            return TitleHost.item(id)
        }
        let library = LibraryViewModel(provider: MockProvider(), database: OwnDatabase.make())
        await Reachability.$assumed.withValue(true) {
            let first = Task {
                if claims {
                    await coordinator.playForeignClaim(early)
                } else {
                    _ = await coordinator.resume(namedItemId: early, by: .view, library: library, lastPlayedId: nil)
                }
            }
            await eventually("the earlier title resolves") { resolves }
            await ShufflePlayButton.start(pool: {
                gate.continuation.finish()
                await first.value
                return .songs([TitleHost.item(drawn)])
            }, isOnline: true, coordinator: coordinator)
        }
        #expect(coordinator.activeItem?.id == drawn, "the later wish was dropped")
        #expect(!host.asked.contains(early), "the earlier title opened over it")
    }

    /// The mirror follows a later foreign pointer; a play that came while
    /// its title resolved wins over it.
    @Test("the standby mirror swaps the paused title, but not over a title that began to play while it resolved", .ownStores, arguments: [false, true])
    func theMirrorAndTheClaimAskTheWindow(playsMeanwhile: Bool) async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let held = "held-\(UUID().uuidString)", foreign = "foreign-\(UUID().uuidString)"
        let coordinator = host.coordinator()
        defer { coordinator.viewModel?.stop() }
        await Reachability.$assumed.withValue(true) {
            await coordinator.open(item: TitleHost.item(held), autoplay: false, origin: .restore)
            AppStorageKeys.lastPlayedItemIdValue = foreign
            coordinator._testStandbyAnswer = { [unowned coordinator] id in
                if playsMeanwhile { coordinator.viewModel?.isPlaying = true }
                return TitleHost.item(id)
            }
            await coordinator.refreshStandbyFromTruth()
        }
        #expect(coordinator.activeItem?.id == (playsMeanwhile ? held : foreign))
    }
}
#endif
