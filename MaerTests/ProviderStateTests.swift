// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
import os
@testable import Maer

/// Providers that write over what they do not know, or into the wrong
/// place: the rule of each way, and the way itself against a server on the
/// loopback, with settings of the case's own.
@Suite(.ownStores)
struct ProviderStateTests {
    /// An Audiobookshelf server with one podcast library, one show and one
    /// episode of it.
    private final class Shelf: Sendable {
        let server: LoopbackServer
        private init(server: LoopbackServer) { self.server = server }

        static let rssId = "rss:\(PodcastIdentity.feedKey("https://feeds.example/state.xml")):g1"

        static let episode = "abspod:i:e"

        /// The server's progress of the episode.
        static func progress(at position: Double, _ lastUpdate: Double, finished: Bool = false) -> String {
            #"{"mediaProgress": [{"libraryItemId": "i", "episodeId": "e", "currentTime": \#(position), "duration": 600, "progress": \#(position / 600), "isFinished": \#(finished), "lastUpdate": \#(lastUpdate)}]}"#
        }

        /// `me` answers the progress: nil refuses it.
        static func start(me: String?, onWrite: @escaping @Sendable () -> Void = {}) async throws -> Shelf {
            let shelf = Shelf(server: try await LoopbackServer.start { _ in .hangUp })
            shelf.answer(me: me, onWrite: onWrite)
            return shelf
        }

        /// `write` answers a write; without it the server takes every one.
        func answer(me: String?, write: LoopbackServer.Reply = .answer(.json("{}")), onWrite: @escaping @Sendable () -> Void = {}) {
            server.reply { request in
                switch request.path {
                case "/api/me": return .answer(me.map { .json($0) } ?? .status(404))
                case "/api/libraries": return .answer(.json(#"{"libraries": [{"id": "l", "name": "L", "mediaType": "podcast"}]}"#))
                case "/api/libraries/l/items": return .answer(.json(#"{"results": [{"id": "i"}]}"#))
                case "/api/items/i":
                    return .answer(.json(#"{"id": "i", "media": {"metadata": {"title": "Show", "feedUrl": "https://feeds.example/state.xml"}, "episodes": [{"id": "e", "title": "E", "duration": 600, "guid": "g1"}]}}"#))
                case let path where path.hasPrefix("/api/me/progress/") && request.method == "PATCH":
                    onWrite()
                    return write
                default: return .answer(.status(404))
                }
            }
        }

        var writes: [LoopbackServer.Request] { server.requests.filter { $0.method == "PATCH" } }

        @MainActor var provider: ABSPodcastProvider {
            ABSPodcastProvider(upNext: nil, known: ABSKnownEpisodes(database: nil),
                               heldUnfinished: HeldUnfinished(database: nil, kind: .absEpisodes),
                               server: APIClient(baseURL: server.url(), token: "token-1"))
        }
    }

    @MainActor private static var queuedMarks: [String: Bool] {
        AppStorageKeys.dictionary(AppStorageKeys.absPendingPlayedWrites) as? [String: Bool] ?? [:]
    }

    @Test("a mark written while the flush waited stays in the queue")
    func aMarkDuringTheFlushStays() {
        let sent = ["a": true, "b": true]
        let current = ["a": true, "b": false, "c": true]
        let after = ABSPlayedWriteRetry.remaining(sent: sent, settled: ["a", "b"], current: current)
        #expect(after["c"] == true, "a mark added while the flush waited went")
        #expect(after["b"] == false, "a mark changed while the flush waited went with the sent one")
        #expect(after["a"] == nil, "the sent mark that landed stays")
    }

    @Test("a mark set while the flush waits for the server stays queued")
    @MainActor
    func theFlushAsksTheQueueRule() async throws {
        AppStorageKeys.absPodcastsEnabledValue = true
        let own = try #require(OwnStores.current)
        let key = AppStorageKeys.absPendingPlayedWrites
        AppStorageKeys.set(["abspod:i:sent": true], for: AppStorageKeys.absPendingPlayedWrites)
        let shelf = try await Shelf.start(me: #"{"mediaProgress": []}"#, onWrite: {
            own.defaults.set(["abspod:i:sent": true, "abspod:i:late": true], forKey: key)
        })
        defer { shelf.server.stop() }
        await shelf.provider.refresh()
        #expect(shelf.writes.map(\.path) == ["/api/me/progress/i/sent"])
        #expect(Self.queuedMarks == ["abspod:i:late": true], "the flush wrote back what it read before it waited: \(Self.queuedMarks)")
    }

    /// What happened to the episode after a mark the server did not take.
    nonisolated enum After: CaseIterable, Sendable { case nothing, heardOnHere, heardOnElsewhere }

    @Test("a mark that waited goes to the server only while it is the last word about the episode",
          .timeLimit(.minutes(1)), arguments: After.allCases, [true, false])
    @MainActor
    func aQueuedMarkIsNotOlderThanTheStand(after: After, played: Bool) async throws {
        AppStorageKeys.absPodcastsEnabledValue = true
        let marked = 1_800_000_000_000.0
        let onServer = after == .heardOnElsewhere ? marked + 60_000 : marked - 60_000
        let shelf = try await Shelf.start(me: #"{"mediaProgress": [{"libraryItemId": "i", "episodeId": "e", "currentTime": 30, "duration": 600, "progress": 0.05, "isFinished": false, "lastUpdate": \#(Int(onServer))}]}"#)
        defer { shelf.server.stop() }
        AppStorageKeys.set(["abspod:i:e": played], for: AppStorageKeys.absPendingPlayedWrites)
        ListeningStore.store("abspod:i:e", entry: after == .heardOnHere ? [120, marked + 60_000, 600] : [played ? 600 : 0, marked, 600], epoch: nil)
        await shelf.provider.refresh()
        #expect(shelf.writes.count == (after == .nothing ? 1 : 0), "the server's stand was overwritten")
        #expect(Self.queuedMarks.isEmpty, "a mark that is settled stays: \(Self.queuedMarks)")
    }

    /// A mark on the feed's copy, queued with its moment, and the app
    /// started again: nothing of the server is read yet.
    @MainActor
    private static func markOnTheFeedsCopy(at marked: Double) {
        AppStorageKeys.absPodcastsEnabledValue = true
        ListeningStore.store(Shelf.rssId, entry: [600, marked, 600], epoch: nil)
        AppStorageKeys.set([Shelf.episode: true], for: AppStorageKeys.absPendingPlayedWrites)
        AppStorageKeys.set([Shelf.episode: [marked, -1]], for: AppStorageKeys.absPendingPlayedMoments)
    }

    @Test("after a restart a mark waits until the shows are read, then goes out with the length of the episode", .timeLimit(.minutes(1)))
    @MainActor
    func aMarkWaitsForTheShows() async throws {
        let marked = 1_800_000_000_000.0
        let shelf = try await Shelf.start(me: Shelf.progress(at: 30, marked - 3_600_000))
        defer { shelf.server.stop() }
        Self.markOnTheFeedsCopy(at: marked)
        // Heard to the half through the server's copy, before the mark.
        ListeningStore.store(Shelf.episode, entry: [120, marked - 3_600_000, 600], epoch: nil)
        let provider = shelf.provider
        await provider.flushPendingPlayedWrites()
        #expect(shelf.writes.isEmpty && Self.queuedMarks == [Shelf.episode: true],
                "the mark was judged by the older stand of the other id: \(Self.queuedMarks)")
        await provider.refresh()
        let sent = try #require(shelf.writes.first, "the mark never went out")
        let body = try #require(try JSONSerialization.jsonObject(with: sent.body) as? [String: Any])
        #expect(body["currentTime"] as? Double == 600 && body["isFinished"] as? Bool == true, "\(body)")
        #expect(shelf.writes.count == 1 && Self.queuedMarks.isEmpty)
    }

    @Test("after a restart a mark without a stand under the server's id goes over no newer stand of the server", .timeLimit(.minutes(1)))
    @MainActor
    func aMarkWithoutAStandUnderTheServersId() async throws {
        let marked = 1_800_000_000_000.0
        let shelf = try await Shelf.start(me: Shelf.progress(at: 30, marked + 600_000))
        defer { shelf.server.stop() }
        Self.markOnTheFeedsCopy(at: marked)
        await shelf.provider.refresh()
        #expect(shelf.writes.isEmpty, "the mark went over what was heard elsewhere after it")
        #expect(Self.queuedMarks.isEmpty)
    }

    /// How the server came to the stand it holds when a mark set offline
    /// reaches it.
    nonisolated enum Held: CaseIterable, Sendable {
        /// The stand this device knew when the mark was set, its clock ahead.
        case known
        /// This device's own, sent just before the mark, the clock ahead.
        case sentBefore
        /// This device's own, out of the queue after the mark.
        case sentAfter
        /// Another device's, stamped seconds after the mark.
        case elsewhereSecondsLater
        /// Another device's, stamped minutes after the mark.
        case elsewhereLater
        /// Another device's at a position this one sent once, and finished.
        case finishedElsewhereLater

        var isNewer: Bool { self == .elsewhereLater || self == .finishedElsewhereLater }
    }

    @Test("a mark set offline goes over every stand from before it, whatever the server's clock says, and over none made elsewhere after it",
          .timeLimit(.minutes(1)), arguments: Held.allCases)
    @MainActor
    func aMarkAndTheStandOfTheServer(_ held: Held) async throws {
        AppStorageKeys.absPodcastsEnabledValue = true
        let now = Date().timeIntervalSince1970 * 1000
        let refused = LoopbackServer.Reply.answer(.status(403))
        let known = Shelf.progress(at: 30, held == .known ? now + 3_600_000 : now - 3_600_000)
        let shelf = try await Shelf.start(me: known)
        defer { shelf.server.stop() }
        let provider = shelf.provider
        await provider.refresh()
        let item = try #require(provider.libraryItem(forEpisodeId: Shelf.episode), "the precondition: the episode was read")
        if held == .sentBefore || held == .finishedElsewhereLater {
            try await provider.updateProgress(itemId: Shelf.episode, currentTime: 300, duration: 600, isFinished: false)
        }
        // Marked on the feed's copy while the server takes nothing.
        ListeningStore.store(Shelf.rssId, entry: [600, now, 600], epoch: nil)
        shelf.answer(me: known, write: refused)
        await provider.setPlayed(item, true)
        try #require(Self.queuedMarks == [Shelf.episode: true], "the precondition: the mark waits")

        let stand: String = switch held {
        case .known: known
        case .sentBefore, .sentAfter: Shelf.progress(at: 300, now + 3_600_000)
        case .elsewhereSecondsLater: Shelf.progress(at: 42, now + 10_000)
        case .elsewhereLater: Shelf.progress(at: 42, now + 600_000)
        case .finishedElsewhereLater: Shelf.progress(at: 300, now + 600_000, finished: true)
        }
        shelf.answer(me: stand)
        if held == .sentAfter {
            try await provider.updateProgress(itemId: Shelf.episode, currentTime: 300, duration: 600, isFinished: false)
        }
        let before = shelf.writes.count
        await provider.refresh()
        #expect(shelf.writes.count - before == (held.isNewer ? 0 : 1))
        #expect(Self.queuedMarks.isEmpty)
    }

    /// How a mark that was noted at a sign-in comes back into the queue.
    nonisolated enum Return: CaseIterable, Sendable { case samePerson, signInFailed }

    @Test("a mark that waited for the person comes back with its moment: it goes over the stand it knew, whatever the server's clock says, and over none heard elsewhere after it",
          .timeLimit(.minutes(1)), arguments: Return.allCases, [true, false])
    @MainActor
    func aNotedMarkKeepsItsMoment(_ way: Return, heardElsewhere: Bool) async throws {
        AppStorageKeys.absPodcastsEnabledValue = true
        let now = Date().timeIntervalSince1970 * 1000, server = "https://abs.example"
        AppStorageKeys.set(server, for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set("anna", for: AppStorageKeys.absSignedInUser)
        AppStorageKeys.set([Shelf.episode: true], for: AppStorageKeys.absPendingPlayedWrites)
        AppStorageKeys.set([Shelf.episode: [now, now + 3_600_000]], for: AppStorageKeys.absPendingPlayedMoments)
        // Without a stand of this device only the moment tells the order.
        if !heardElsewhere { ListeningStore.store(Shelf.episode, entry: [600, now, 600], epoch: nil) }
        let left = LeftAccounts(defaults: AppStorageKeys.store)
        left.note(.init(id: "anna"), server: server, change: nil, takesMarks: true)
        try #require(Self.queuedMarks.isEmpty && left.waitingMarks() == 1, "the precondition: the mark is noted")
        if way == .signInFailed { left.takeBack(server: server) }

        let shelf = try await Shelf.start(me: Shelf.progress(at: 30, now + (heardElsewhere ? 7_200_000 : 3_600_000)))
        defer { shelf.server.stop() }
        await shelf.provider.refresh()
        #expect(shelf.writes.count == (heardElsewhere ? 0 : 1))
        #expect(Self.queuedMarks.isEmpty && left.waitingMarks() == 0)
    }

    @Test("a mark set after the sign-in keeps its own moment when the noted ones come back")
    @MainActor
    func aNewerMarkKeepsItsOwnMoment() {
        let server = "https://abs.example"
        AppStorageKeys.set(server, for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set("anna", for: AppStorageKeys.absSignedInUser)
        AppStorageKeys.set(["a": true, "b": true, "c": true], for: AppStorageKeys.absPendingPlayedWrites)
        AppStorageKeys.set(["a": [1.0, -1], "b": [2.0, -1], "c": [3.0, -1]], for: AppStorageKeys.absPendingPlayedMoments)
        let left = LeftAccounts(defaults: AppStorageKeys.store)
        left.note(.init(id: "anna"), server: server, change: nil, takesMarks: true)
        AppStorageKeys.set(["a": false, "c": false], for: AppStorageKeys.absPendingPlayedWrites)
        AppStorageKeys.set(["a": [9.0, -1]], for: AppStorageKeys.absPendingPlayedMoments)
        left.settleMarks()
        #expect(Self.queuedMarks == ["a": false, "b": true, "c": false])
        let moments = AppStorageKeys.dictionary(AppStorageKeys.absPendingPlayedMoments) as? [String: [Double]]
        #expect(moments == ["a": [9, -1], "b": [2, -1]], "a mark carries the moment of another one")
    }

    @Test("the late end of an earlier mark, taken by the server or not, leaves the later one of a person who left, and that one goes back into the queue",
          arguments: [true, false])
    @MainActor
    func aLateEndLeavesTheLaterMarkNoted(landed: Bool) throws {
        let server = "https://abs.example", store = AppStorageKeys.store
        AppStorageKeys.set(server, for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set("anna", for: AppStorageKeys.absSignedInUser)
        let anna = try #require(AccountStamp.now(.audiobookshelf))
        AppStorageKeys.set([Shelf.episode: false], for: AppStorageKeys.absPendingPlayedWrites)
        AppStorageKeys.set([Shelf.episode: [2.0, -1]], for: AppStorageKeys.absPendingPlayedMoments)
        let left = LeftAccounts(defaults: store)
        left.note(.init(id: "anna"), server: server, change: nil, takesMarks: true)
        left.keep(landed ? nil : true, of: Shelf.episode, for: anna, moment: [1.0, -1])
        left.settleMarks()
        #expect(Self.queuedMarks == [Shelf.episode: false], "the last word is gone: \(Self.queuedMarks)")
    }

    @Test("a mark of a show the read missed waits for the read that names it, also when the list of the library names the show",
          .timeLimit(.minutes(1)), arguments: [false, true])
    @MainActor
    func aMarkWaitsForItsShow(listed: Bool) async throws {
        let server = try await PodcastServerStandIn.start(shows: ["one", "two"])
        defer { server.stop() }
        let provider = server.provider()
        let episode = PodcastServerStandIn.episode(1, of: "two")
        AppStorageKeys.set([episode: true], for: AppStorageKeys.absPendingPlayedWrites)
        func writes() -> Int { server.server.requests.filter { $0.method == "PATCH" }.count }
        server.change { $0.failingShows = ["two"]; $0.listNamesFeeds = listed }
        await provider.refresh()
        #expect(writes() == 0 && Self.queuedMarks == [episode: true], "the mark went out without the length of its episode")
        server.change { $0.failingShows = [] }
        await provider.refresh()
        #expect(writes() == 1 && Self.queuedMarks.isEmpty)
    }

    /// The marks the server was sent, in their order.
    private static func sentMarks(_ shelf: Shelf) throws -> [Bool] {
        try shelf.writes.map {
            try #require(try JSONSerialization.jsonObject(with: $0.body) as? [String: Any])["isFinished"] as? Bool ?? false
        }
    }

    @Test("the last wish goes out after a restart, though the mark before it reached the server long after it was made; a mark of another device two days later stays",
          .timeLimit(.minutes(1)), arguments: [60_000.0, 172_800_000])
    @MainActor
    func theLastWishOutlivesTheApp(landedAfter: Double) async throws {
        AppStorageKeys.absPodcastsEnabledValue = true
        let empty = #"{"mediaProgress": []}"#
        let shelf = try await Shelf.start(me: empty)
        defer { shelf.server.stop() }
        let provider = shelf.provider
        await provider.refresh()
        let item = try #require(provider.libraryItem(forEpisodeId: Shelf.episode))
        shelf.answer(me: empty, write: .silence)
        let first = Task { await provider.setPlayed(item, true) }
        try #require(await eventually("the first mark is on its way") { shelf.writes.count == 1 })
        shelf.answer(me: empty, write: .answer(.status(403)))
        await provider.setPlayed(item, false)
        try #require(Self.queuedMarks == [Shelf.episode: false], "the precondition: the second mark waits")
        // Positions the player sends meanwhile do not push the note out.
        shelf.answer(me: empty)
        for position in 1...10 {
            try await provider.updateProgress(itemId: Shelf.episode, currentTime: Double(position) * 30, duration: 600, isFinished: false)
        }
        let now = Date().timeIntervalSince1970 * 1000
        ListeningStore.store(Shelf.episode, entry: [0, now, 600], epoch: nil)
        // The app starts again.
        shelf.answer(me: Shelf.progress(at: 600, now + landedAfter, finished: true))
        let before = shelf.writes.count
        await shelf.provider.refresh()
        let sent = try Self.sentMarks(shelf).dropFirst(before)
        let isOwn = landedAfter < SyncRules.ownMarkMayLandMs
        #expect(sent == (isOwn ? [false] : []), "the wrong mark counts as the last word: \(sent)")
        shelf.server.dropConnections()
        await first.value
    }

    @Test("an own mark that was on its way explains the server's stand only while it can still arrive", arguments: [true, false])
    func anOwnMarkHasItsTime(earlier: Bool) {
        let wish = ABSPlayedWriteRetry.Moment(at: 1_000_000, sent: [ABSPlayedWriteRetry.ownMark(earlier)])
        func isMeant(_ finished: Bool, after wait: Double) -> Bool {
            ABSPlayedWriteRetry.stillMeant(!earlier, moment: wish, stand: nil, readsPlayed: !earlier,
                                           server: BookProgress(fraction: finished ? 1 : 0, isFinished: finished,
                                                                lastUpdate: 1_000_000 + wait, currentTime: finished ? 600 : 0))
        }
        #expect(isMeant(earlier, after: SyncRules.ownMarkMayLandMs))
        #expect(!isMeant(earlier, after: SyncRules.ownMarkMayLandMs + 1), "another device's later mark is undone")
        #expect(!isMeant(!earlier, after: 60_000), "a stand the earlier mark did not make counts as its own")
    }

    @Test("a flush takes only the wishes it read out of the queue, not a later one that says the same", .timeLimit(.minutes(1)))
    @MainActor
    func aLaterWishOfTheSameValueStays() async throws {
        let server = try await PodcastServerStandIn.start(shows: ["one"])
        defer { server.stop() }
        let provider = server.provider()
        await provider.refresh()
        let ids = [PodcastServerStandIn.episode(1, of: "one"), PodcastServerStandIn.episode(2, of: "one")]
        AppStorageKeys.set([ids[0]: true, ids[1]: true], for: AppStorageKeys.absPendingPlayedWrites)
        func sent() -> [String] { server.server.requests.filter { $0.method == "PATCH" }.map(\.path) }
        /// Answers a write; the progress stays empty.
        func answer(_ write: @escaping @Sendable (String) -> LoopbackServer.Reply) {
            server.server.reply { request in
                request.method == "PATCH" ? write(request.path) : .answer(.json(#"{"id": "u", "username": "u", "mediaProgress": []}"#))
            }
        }
        // The write of one episode lands, the one of the other hangs.
        let landed = OSAllocatedUnfairLock<String?>(initialState: nil)
        answer { path in
            let isFirst = landed.withLock { held in
                if held == nil { held = path }
                return held == path
            }
            return isFirst ? .answer(.json("{}")) : .silence
        }
        let flush = Task { await provider.flushPendingPlayedWrites() }
        await eventually("one mark landed, the other hangs") { sent().count == 2 }
        let path = try #require(landed.withLock { $0 })
        let id = try #require(ids.first { path.hasSuffix($0.split(separator: ":")[2]) })
        let item = try #require(provider.libraryItem(forEpisodeId: id))
        answer { _ in .answer(.json("{}")) }
        await provider.setPlayed(item, false)
        answer { _ in .answer(.status(403)) }
        await provider.setPlayed(item, true)
        try #require(Self.queuedMarks[id] == true, "the precondition: the last wish waits")
        server.server.dropConnections()
        await flush.value
        #expect(Self.queuedMarks[id] == true, "the flush took a wish it never sent: the server stays at unplayed")
    }

    @Test("the queued played marks leave with the server")
    @MainActor
    func theQueuedMarksLeaveWithTheServer() async throws {
        AppStorageKeys.set(["abspod:i:e": true], for: AppStorageKeys.absPendingPlayedWrites)
        AppStorageKeys.set(["abspod:i:e": [1.0, -1]], for: AppStorageKeys.absPendingPlayedMoments)
        let shelf = try await Shelf.start(me: nil)
        defer { shelf.server.stop() }
        shelf.provider.forgetServerSets()
        #expect(Self.queuedMarks.isEmpty, "the played marks of the server before go to the next one")
        #expect((AppStorageKeys.dictionary(AppStorageKeys.absPendingPlayedMoments) ?? [:]).isEmpty, "their moments stay")
    }

    @Test("the history push sends only over a progress read just before")
    func thePushNeedsAFreshRead() {
        #expect(ForeignServerProgress.mayPush(localTs: 2, serverTs: 1, fresh: true))
        #expect(!ForeignServerProgress.mayPush(localTs: 1, serverTs: 2, fresh: true))
        #expect(!ForeignServerProgress.mayPush(localTs: 2, serverTs: 1, fresh: false),
                "a push over a failed read writes over a newer server stand")
    }

    @Test("the history goes to the server only over a progress read just before, and only where it is newer")
    @MainActor
    func thePushReadsFirst() async throws {
        AppStorageKeys.absPodcastsEnabledValue = true
        func me(_ lastUpdate: Int) -> String {
            #"{"mediaProgress": [{"libraryItemId": "i", "episodeId": "e", "currentTime": 30, "duration": 600, "progress": 0.05, "isFinished": false, "lastUpdate": \#(lastUpdate)}]}"#
        }
        let shelf = try await Shelf.start(me: me(1_000))
        defer { shelf.server.stop() }
        let provider = shelf.provider
        await provider.refresh()
        #expect(provider.shows.map(\.id) == ["abspod:i"], "the precondition: the show was read")
        ListeningStore.store(Shelf.rssId, entry: [120, 2_000], epoch: nil)

        shelf.answer(me: nil)
        await provider.pushLocalHistoryToServer()
        #expect(shelf.writes.isEmpty, "a push over a progress that did not read")

        shelf.answer(me: me(3_000))
        await provider.pushLocalHistoryToServer()
        #expect(shelf.writes.isEmpty, "a push over a newer stand of the server, compared with the one held from before")

        shelf.answer(me: me(1_000))
        await provider.pushLocalHistoryToServer()
        #expect(shelf.writes.map(\.path) == ["/api/me/progress/i/e"])
    }

    @Test("the history of one account ends when another one signs in while it goes out, before the shows of the first are forgotten",
          .timeLimit(.minutes(1)))
    @MainActor
    func theRestOfTheHistoryStays() async throws {
        AbsSignIn.hold()
        let server = try await PodcastServerStandIn.start(shows: ["one"])
        defer { server.stop() }
        let provider = server.provider()
        await provider.refresh()
        for number in 1...2 { ListeningStore.store(PodcastServerStandIn.feedEpisode(number, of: "one"), entry: [120, 2_000], epoch: nil) }
        func written() -> Set<String> { Set(server.server.requests.filter { $0.method == "PATCH" }.map(\.path)) }
        server.change { $0.silent = [.write] }
        let running = Task { await provider.pushLocalHistoryToServer() }
        await eventually("the first stand is on its way") { written().count == 1 }
        AbsSignIn.replace()
        server.change { $0.silent = [] }
        server.server.dropConnections()
        await running.value
        #expect(written().count == 1, "what was heard under one account went to the next one: \(written())")
    }

    @Test("a queued stand holds while the server's stand is not known")
    func aQueuedStandHoldsOverAnUnknownServer() {
        #expect(SyncRules.queuedFate(queuedTime: 100, queuedIsFinished: false, duration: 600,
                                     server: nil, serverKnown: false) == .hold,
                "a stand is sent over a server nobody asked")
        let held = BookProgress(fraction: 0.5, isFinished: false, lastUpdate: 1)
        #expect(SyncRules.queuedFate(queuedTime: 100, queuedIsFinished: false, duration: 600,
                                     server: held, serverKnown: false) == .hold,
                "a stand held from an old listing counts as the server's")
        #expect(SyncRules.queuedFate(queuedTime: 100, queuedIsFinished: false, duration: 600, server: nil) == .send,
                "the precondition: a known server without an entry takes the stand")
    }

    @Test("a queued finish holds as well while the server's stand is not known")
    func aQueuedFinishHoldsOverAnUnknownServer() {
        let held = BookProgress(fraction: 0.5, isFinished: false, lastUpdate: 1)
        for server in [nil, held] {
            #expect(SyncRules.queuedFate(queuedTime: 600, queuedIsFinished: true, duration: 600,
                                         server: server, serverKnown: false) == .hold,
                    "a finish is sent over a server nobody asked")
        }
        #expect(SyncRules.queuedFate(queuedTime: 600, queuedIsFinished: true, duration: 600, server: nil) == .send,
                "the precondition: a known server without an entry takes the finish")
    }

    /// A server that answers without the entry and says so, or not.
    @MainActor
    private final class Source: ProgressSyncAPI {
        var known = false
        var written: [String] = []
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws { written.append(itemId) }
        func progressKnown(itemId: String) async -> Bool { known }
    }

    private final class Rows: SyncQueueStorage {
        var held: [String: SyncQueue.PendingUpdate] = [:]
        func load() -> [String: SyncQueue.PendingUpdate] { held }
        func save(_ pending: [String: SyncQueue.PendingUpdate]) { held = pending }
        func awaitPendingWrites() async {}
        let startReadFailed = false
    }

    @Test("the queue holds a stand while its server does not know the title's, and sends it once it does")
    @MainActor
    func theQueueSaysWhetherTheServerIsKnown() async {
        let rows = Rows(), source = Source()
        let queue = SyncQueue(storage: rows, defaults: AppStorageKeys.store)
        await queue.enqueue(itemId: "a", currentTime: 100, duration: 600, isFinished: false)
        await queue.flush { _ in ProgressTarget(key: "source", client: source) }
        #expect(source.written.isEmpty, "the queue sends over a server whose stands it did not read")
        #expect(rows.held["a"] != nil)
        source.known = true
        await queue.flush { _ in ProgressTarget(key: "source", client: source) }
        #expect(source.written == ["a"])
    }

    @Test("a catalog shorter than the server counts does not replace the held one")
    func aShortCatalogDoesNotReplace() {
        #expect(SongCatalogRule.replaces(fetched: 1000, serverCount: 1000))
        #expect(SongCatalogRule.replaces(fetched: 10, serverCount: nil))
        #expect(!SongCatalogRule.replaces(fetched: 400, serverCount: 1000), "a page that broke off short replaced the catalog")
    }

    /// Point 12, the decision on it: the hundredth stands, but not for ever.
    /// A server whose search always gives less than its count kept its old
    /// list for good; after three short whole lists in a row the new one is
    /// taken, and a full list counts again from nothing.
    @Test("three short whole lists in a row replace the held one, a full list counts from nothing")
    func threeShortListsInARowReplace() {
        let short = (fetched: 900, count: 1000)
        let first = SongCatalogRule.afterWhole(fetched: short.fetched, serverCount: short.count, shortBefore: 0)
        #expect(first.replaces == false && first.short == 1, "the first short list: \(first)")
        let second = SongCatalogRule.afterWhole(fetched: short.fetched, serverCount: short.count, shortBefore: 1)
        #expect(second.replaces == false && second.short == 2, "the second short list: \(second)")
        let third = SongCatalogRule.afterWhole(fetched: short.fetched, serverCount: short.count, shortBefore: 2)
        #expect(third.replaces && third.short == 0, "the third short list in a row is not taken: \(third)")
        let full = SongCatalogRule.afterWhole(fetched: 1000, serverCount: 1000, shortBefore: 2)
        #expect(full.replaces && full.short == 0, "a full list does not count from nothing: \(full)")
    }

    private static func songs(_ titles: [String]) -> String {
        #""searchResult3": {"song": ["# + titles.map { "{\"id\": \"\($0)\", \"title\": \"\($0)\"}" }.joined(separator: ", ") + "]}"
    }

    @MainActor
    private static func titles(_ provider: SubsonicProvider) async throws -> [String] {
        try await provider.songPage(offset: 0, size: 50, sort: .nameAZ).items.compactMap { $0.item.media?.metadata?.title }
    }

    @Test("a short song list keeps the held one and is counted across starts, the third in a row is taken")
    @MainActor
    func theCatalogCountsItsShortLists() async throws {
        let stand = try await SubsonicStand.start(["search3": Self.songs(["a", "b", "c", "d"]),
                                                  "getScanStatus": #""scanStatus": {"count": 4, "lastScan": "1"}"#])
        defer { stand.stop() }
        // Each open is the first one after a start: the list and its count
        // come from the device.
        func open() async throws -> [String] {
            let client = try #require(SubsonicClient(serverURL: stand.server.url().absoluteString, username: "hoerer", password: "geheim-42"))
            return try await Self.titles(SubsonicProvider(client: client))
        }
        #expect(try await open() == ["a", "b", "c", "d"])
        stand.answer("search3", Self.songs(["a"]))
        stand.answer("getScanStatus", #""scanStatus": {"count": 3, "lastScan": "2"}"#)
        #expect(try await open() == ["a", "b", "c", "d"], "a list that broke off took the place of the whole")
        #expect(try await open() == ["a", "b", "c", "d"])
        #expect(try await open() == ["a"], "a server that always answers less keeps its old list for good")
        await stand.provider.forgetSongCatalog(at: stand.server.url(), user: "hoerer")
    }

    @Test("a catalog lands only under the server it was fetched for")
    func aCatalogLandsUnderItsServer() {
        #expect(SongCatalogRule.lands(fetchedFor: "a", current: "a"))
        #expect(!SongCatalogRule.lands(fetchedFor: "a", current: "b"), "the old server's catalog landed under the new name")
    }

    @Test("two pages at once load the song list once")
    @MainActor
    func theCatalogAsksItsRules() async throws {
        let stand = try await SubsonicStand.start(["search3": Self.songs(["a"]), "getScanStatus": #""scanStatus": {"count": 1}"#])
        defer { stand.stop() }
        async let first = Self.titles(stand.provider)
        async let second = Self.titles(stand.provider)
        #expect(try await [first, second] == [["a"], ["a"]])
        #expect(stand.asked("search3").count == 1, "two calls fetch the catalog side by side")
        await stand.provider.forgetSongCatalog(at: stand.server.url(), user: "hoerer")
    }

    @Test("a song list that arrives after a change of server does not stand under the next one")
    @MainActor
    func aLateCatalogDoesNotLand() async throws {
        let former = try await SubsonicStand.start()
        let next = try await SubsonicStand.start(["search3": Self.songs(["next"]), "getScanStatus": #""scanStatus": {"count": 1}"#])
        defer { former.stop(); next.stop() }
        let late = Self.songs(["former"])
        former.server.reply { request in
            let inner = SubsonicStand.endpoint(request) == "search3" ? ", " + late : ""
            var answer = LoopbackServer.Answer.json(#"{"subsonic-response": {"status": "ok", "version": "1.16.1"\#(inner)}}"#)
            if !inner.isEmpty { answer.delay = .seconds(1) }
            return .answer(answer)
        }
        let provider = former.provider
        let underWay = Task { try await Self.titles(provider) }
        await eventually("the former server is asked for its songs") { !former.asked("search3").isEmpty }
        AppStorageKeys.subsonicServerURLValue = next.server.url().absoluteString
        AppStorageKeys.subsonicUsernameValue = "hoerer"
        AppStorageKeys.setSubsonicPassword("geheim-42")
        AppStorageKeys.subsonicEnabledValue = true
        provider.reloadConfig()
        #expect(try await Self.titles(provider) == ["next"], "the precondition: the next server answered first")
        #expect(try await underWay.value == ["former"])
        #expect(try await Self.titles(provider) == ["next"], "the former server's songs stand under the next one")
        await provider.forgetSongCatalog(at: former.server.url(), user: "hoerer")
        await provider.forgetSongCatalog(at: next.server.url(), user: "hoerer")
    }

    /// A read from the disk that waits until the case lets it go.
    @MainActor private final class HeldRead {
        var asked = false
        private var waiting: CheckedContinuation<Void, Never>?
        private var isOpen = false
        func pass() async {
            asked = true
            if !isOpen { await withCheckedContinuation { waiting = $0 } }
        }
        func open() {
            isOpen = true
            waiting?.resume()
            waiting = nil
        }
    }

    @Test("the kept song list of a former server that is read from the disk late does not stand under the next one, and its caller gets no songs of the next")
    @MainActor
    func aLateReadDoesNotLand() async throws {
        let former = try await SubsonicStand.start(["search3": Self.songs(["former"]), "getScanStatus": #""scanStatus": {"count": 1}"#])
        let next = try await SubsonicStand.start(["search3": Self.songs(["next"]), "getScanStatus": #""scanStatus": {"count": 1}"#])
        defer { former.stop(); next.stop() }
        #expect(try await Self.titles(former.provider) == ["former"], "the precondition: the former server's list is kept on the device")
        let name = SubsonicProvider.songCatalogName(forAddress: former.server.url(), user: "hoerer")
        let kept = try #require(await Ablage.documents.load(SongCatalog.self, name: name).value)
        let read = HeldRead()
        defer { read.open() }
        let client = try #require(SubsonicClient(serverURL: former.server.url().absoluteString, username: "hoerer", password: "geheim-42"))
        let provider = SubsonicProvider(client: client, songList: { asked in
            guard asked == name else { return nil }
            await read.pass()
            return kept
        })
        let late = Task { try await Self.titles(provider) }
        await eventually("the former server's list is read from the disk") { read.asked }
        AppStorageKeys.subsonicServerURLValue = next.server.url().absoluteString
        AppStorageKeys.subsonicUsernameValue = "hoerer"
        AppStorageKeys.setSubsonicPassword("geheim-42")
        AppStorageKeys.subsonicEnabledValue = true
        provider.reloadConfig()
        #expect(try await Self.titles(provider) == ["next"], "the precondition: the next server answered first")
        read.open()
        #expect(try await late.value == ["former"], "the caller of the former server gets songs of the next one")
        #expect(try await Self.titles(provider) == ["next"], "the former server's songs stand under the next one")
        await provider.forgetSongCatalog(at: former.server.url(), user: "hoerer")
        await provider.forgetSongCatalog(at: next.server.url(), user: "hoerer")
    }

    @Test("the books library is written only for the client that asked")
    @MainActor
    func theBooksLibraryIsTheClientsOwn() async throws {
        func views(_ id: String) -> String { #"{"Items": [{"Id": "\#(id)", "Name": "Books", "CollectionType": "books"}]}"# }
        let former = try await JellyfinStand.start()
        let next = try await JellyfinStand.start(["/Users/u/Views": views("books-next")])
        defer { former.stop(); next.stop() }
        let late = views("books-former")
        former.server.reply { _ in
            var answer = LoopbackServer.Answer.json(late)
            answer.delay = .seconds(1)
            return .answer(answer)
        }
        let provider = former.provider
        let underWay = Task { await provider.refreshKnownLibraries() }
        await eventually("the former server is asked for its libraries") { !former.server.requests.isEmpty }
        ProviderShowTests.signIn(to: next)
        provider.reloadConfig()
        await underWay.value
        #expect(AppStorageKeys.jellyfinBooksViewIdValue != "books-former", "the former client's answer is written for the next server")
        await eventually("the next server's books library") { AppStorageKeys.jellyfinBooksViewIdValue == "books-next" }
    }

    @Test("two free episodes with one enclosure match no premium episode")
    func aDoubleFreeEnclosureMatchesNothing() {
        func episode(_ guid: String, _ audio: String, _ title: String) -> PodcastEpisode {
            PodcastEpisode(guid: guid, title: title, audioURL: audio, pubDate: 1000, duration: 600)
        }
        let free = [episode("free-1", "https://media.example/same.mp3", "One"),
                    episode("free-2", "https://media.example/same.mp3", "Two")]
        let premium = [episode("premium-1", "https://media.example/same.mp3", "One")]
        let matches = PodcastPremiumMatch.episodeMatches(free: free, premium: premium)
        #expect(matches["free-1"] == nil && matches["free-2"] == nil,
                "two free episodes point to one premium episode: \(matches)")
    }

    @Test("the end of a cancelled import leaves the next one its handle: it can still be cancelled")
    @MainActor
    func anImportClearsOnlyItsOwnHandle() async throws {
        final class Library {
            var open: CheckedContinuation<Void, Never>?
            var secondAsked = false
            var secondCancelled = false
        }
        let library = Library()
        let importer = LibriVoxImporter(listing: { id in
            if id == "first" {
                await withCheckedContinuation { library.open = $0 }
            } else {
                library.secondAsked = true
                do { try await Task.sleep(for: .seconds(60)) } catch { library.secondCancelled = true }
            }
            return []
        })
        importer.start(book: Self.book(["https://archive.example/1.mp3"]), itemId: "lv:1", libraryId: "first", folderId: "f")
        await eventually("the first import asks its library") { library.open != nil }
        importer.cancel()
        importer.start(book: Self.book(["https://archive.example/1.mp3"]), itemId: "lv:2", libraryId: "second", folderId: "f")
        await eventually("the second import asks its library") { library.secondAsked }
        library.open?.resume()
        // The end of the first runs on this actor without a wait of its own.
        for _ in 0..<50 { await Task.yield() }
        importer.cancel()
        await eventually("the second import is cancelled", within: .seconds(5)) { library.secondCancelled }
        #expect(importer.phase == .idle)
    }

    enum LateEnd: CaseIterable { case libraryFailed, alreadyThere, noAudio }

    /// The page of a book shows the importer's phase, so what a cancelled
    /// import says late stands on the page of the next one.
    @Test("a cancelled import that ends late says nothing over the next one, which stays the running import", arguments: LateEnd.allCases)
    @MainActor
    func aCancelledImportIsSilent(end: LateEnd) async throws {
        final class Library {
            var first: CheckedContinuation<Void, Never>?
            var second: CheckedContinuation<Void, Never>?
        }
        let library = Library()
        let importer = LibriVoxImporter(listing: { id in
            guard id == "first" else {
                await withCheckedContinuation { library.second = $0 }
                return []
            }
            await withCheckedContinuation { library.first = $0 }
            if end == .libraryFailed { throw URLError(.cancelled) }
            return [LibraryItem(id: "held", media: LibraryItemMedia(
                metadata: LibraryItemMetadata(title: "Witness", authorName: nil, narratorName: nil, seriesName: nil, genres: nil,
                                              publishedYear: nil, description: nil),
                duration: nil, chapters: nil, tracks: nil), addedAt: nil)]
        })
        let sound = ["https://archive.example/1.mp3"]
        importer.start(book: Self.book(end == .noAudio ? [] : sound), itemId: "lv:1", libraryId: "first", folderId: "f")
        // Without audio the import ends in its first step: it is cancelled before that.
        if end != .noAudio { await eventually("the first import asks its library") { library.first != nil } }
        importer.cancel()
        importer.start(book: Self.book(sound), itemId: "lv:2", libraryId: "second", folderId: "f")
        await eventually("the second import asks its library") { library.second != nil }
        library.first?.resume()
        // The end of the first runs on this actor without a wait of its own.
        for _ in 0..<50 { await Task.yield() }
        #expect(importer.phase == .checking, "the page of the second book reads \(importer.phase)")
        importer.start(book: Self.book(sound), itemId: "lv:3", libraryId: "third", folderId: "f")
        #expect(importer.activeBookId == "lv:2", "a third import started beside the second")
        importer.cancel()
        library.second?.resume()
    }

    @Test("an import into a library whose folders cannot be looked up says what the server answered")
    @MainActor
    func theFailedFolderLookupSaysItsReason() async {
        let refusal = URLError(.timedOut)
        let importer = LibriVoxImporter(listing: { _ in [] }, folders: { _ in throw refusal })
        importer.start(book: Self.book(["https://archive.example/1.mp3"]), itemId: "lv:1", library: ABSLibrary(id: "l", name: "L"))
        await eventually("the lookup ended") { !importer.busy }
        #expect(importer.phase == .failed(ErrorSentence.of(refusal)))
    }

    private static func book(_ addresses: [String?], id: String = "witness-\(UUID().uuidString)") -> LibriVoxBook {
        LibriVoxBook(id: id, title: "Witness", language: nil, totaltimesecs: nil, url_iarchive: nil, url_librivox: nil,
                     url_rss: nil, authors: nil,
                     sections: addresses.map { LibriVoxBook.Section(title: nil, listen_url: $0, playtime: nil) }, genres: nil)
    }

    @Test("the import folder stays below its place, whatever the book's id")
    func theImportFolderStaysBelow() {
        let base = URL(fileURLWithPath: "/tmp/imports", isDirectory: true)
        for id in ["../../etc", "../../../etc", "a/b"] {
            let folder = LibriVoxImporter.importFolder(bookId: id, in: base)
            #expect(folder.standardized.deletingLastPathComponent().path == base.standardized.path,
                    "the folder of \(id.debugDescription) is not one name in its place: \(folder.standardized.path)")
        }
        #expect(LibriVoxImporter.importFolder(bookId: "12345", in: base).lastPathComponent == "librivox-import-12345")
    }

    /// The last component of an address decodes `%2F` into a separator, and
    /// the import removes a file of the name before it moves the download.
    @Test("a section's file name stays one name in the import folder, whatever its address")
    func theSectionFileStaysInTheFolder() throws {
        let hostile = try #require(URL(string: "https://archive.example/a%2F..%2F..%2Fevil.mp3"))
        let name = LibriVoxImporter.sectionFileName(index: 0, remote: hostile)
        #expect(!name.contains("/") && name != "." && name != ".." && !name.isEmpty,
                "a section's file name leaves the import folder: \(name)")
        let plain = try #require(URL(string: "https://archive.example/files/chapter_01.mp3"))
        #expect(LibriVoxImporter.sectionFileName(index: 0, remote: plain) == "001-chapter_01.mp3")
    }

    @Test("the one rule of a path component: one name, never a separator, a dot name, nothing or a control character")
    func aPathComponentIsOneName() {
        #expect(PathComponent.safe("chapter_01.mp3") == "chapter_01.mp3")
        #expect(PathComponent.safe("librivox-import-12345") == "librivox-import-12345")
        for bad in ["", ".", "..", "a/b", "../x", "a\u{0}b", "a\nb", "a\u{7F}b", "/"] {
            #expect(PathComponent.safe(bad) == nil, "\(bad.debugDescription) passes as one name")
        }
        let base = URL(fileURLWithPath: "/tmp/imports", isDirectory: true)
        #expect(PathComponent.isInside(base.appendingPathComponent("a", isDirectory: true), base))
        #expect(!PathComponent.isInside(base.appendingPathComponent("../b", isDirectory: true), base))
        #expect(!PathComponent.isInside(base, base), "the folder itself is not below itself")
    }

    /// The audio host breaks off, so nothing is uploaded; while it is asked,
    /// the import's folder stands.
    @Test("an import loads into the one folder of the rule, whatever the book's id, and loads nothing for a book with an address that does not read")
    @MainActor
    func theImportLoadsIntoTheOneFolder() async throws {
        let id = "../../witness-\(UUID().uuidString)"
        let folder = LibriVoxImporter.importFolder(bookId: id, in: FileManager.default.temporaryDirectory)
        let stood = OSAllocatedUnfairLock(initialState: false)
        let audio = try await LoopbackServer.start { _ in
            stood.withLock { $0 = FileManager.default.fileExists(atPath: folder.path) }
            return .hangUp
        }
        defer { audio.stop() }
        let importer = LibriVoxImporter(listing: { _ in [] })
        importer.start(book: Self.book([audio.url("/1.mp3").absoluteString, audio.url("/2.mp3").absoluteString], id: id), itemId: "lv:1", libraryId: "l", folderId: "f")
        await eventually("the import ends") { !importer.busy }
        #expect(importer.phase == .failed(String(localized: "Download failed. Check your connection and try again.")))
        #expect(audio.requests.first?.path == "/1.mp3", "the import does not ask for the first section")
        #expect(stood.withLock { $0 }, "the import builds its folder from the id as it is")
        #expect(!FileManager.default.fileExists(atPath: folder.path), "the folder stays behind")

        let asked = audio.requests.count
        let second = LibriVoxImporter(listing: { _ in [] })
        second.start(book: Self.book(["http://[", audio.url("/2.mp3").absoluteString], id: id), itemId: "lv:1", libraryId: "l", folderId: "f")
        await eventually("the import of a book with a hole ends") { !second.busy }
        #expect(second.phase == .failed(String(localized: "Not every chapter of this book could be downloaded. Nothing was imported.")))
        #expect(audio.requests.count == asked, "a section of a book with a hole was loaded")
        #expect(!FileManager.default.fileExists(atPath: folder.path), "the folder of a book with a hole stays behind")
    }

    @Test("a show is not created in the library of another account that signed in while its feed was read", .timeLimit(.minutes(1)))
    @MainActor
    func noShowForTheNextAccount() async throws {
        let server = try await LoopbackServer.start { request in
            switch request.path {
            case "/api/libraries":
                return .answer(.json(#"{"libraries": [{"id": "l", "name": "L", "mediaType": "podcast", "folders": [{"id": "f", "fullPath": "/podcasts"}]}]}"#))
            case "/api/podcasts/feed":
                var feed = LoopbackServer.Answer.json(#"{"podcast": {"metadata": {"title": "New Show"}, "episodes": []}}"#)
                feed.delay = .seconds(1)
                return .answer(feed)
            default: return .answer(.json("{}"))
            }
        }
        defer { server.stop() }
        AbsSignIn.hold()
        let provider = ABSPodcastProvider.witness(client: APIClient(baseURL: server.url(), token: "token-1"))
        let running = Task { await provider.subscribeOnServer(feedURL: "https://feeds.example/new.xml") }
        await eventually("the feed is asked") { server.requests.contains { $0.path == "/api/podcasts/feed" } }
        AbsSignIn.replace()
        #expect(await running.value != nil, "the person is told that the show was added")
        #expect(!server.requests.contains { $0.method == "POST" && $0.path == "/api/podcasts" }, "the show was created for the next account")
    }
}
#endif
