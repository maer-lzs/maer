// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Music heard while the server did not take its plays: each goes out later,
/// once, with the moment it was heard, and only to the account it was heard
/// under.
@MainActor
@Suite(.ownStores)
struct HeldPlayTests {
    private typealias Jellyfin = JellyfinClient.JellyfinError
    private typealias Subsonic = SubsonicClient.SubsonicError

    private static let subsonicAlbum = ##""album": {"id": "a", "name": "A", "song": [{"id": "s1", "title": "One", "duration": 200}, {"id": "s2", "title": "Two", "duration": 200}]}"##
    private static let jellyfinAlbum = ##"{"Items": [{"Id": "s1", "Name": "One", "RunTimeTicks": 2000000000}, {"Id": "s2", "Name": "Two", "RunTimeTicks": 2000000000}]}"##
    private static let s1 = "/Users/u/Items/s1"
    private static let played = "/Users/u/PlayedItems/s1"

    private static func jellyfin(_ plays: HeldPlays, lastPlayed: String? = nil) async throws -> JellyfinStand {
        try await JellyfinStand.start(["/Users/u/Items?ParentId=a": jellyfinAlbum, s1: song(lastPlayed: lastPlayed),
                                       "/Users/u/Items/s2": ##"{"Id": "s2", "UserData": {"PlayCount": 0}}"##], plays: plays)
    }

    private static func song(lastPlayed: String?) -> String {
        let date = lastPlayed.map { ##", "LastPlayedDate": "\##($0)""## } ?? ""
        return ##"{"Id": "s1", "UserData": {"PlayCount": \##(lastPlayed == nil ? 0 : 3)\##(date)}}"##
    }

    private static func subsonicSong(played: String?) -> String {
        ##""song": {"id": "s1", "title": "One"\##(played.map { ##", "playCount": 3, "played": "\##($0)""## } ?? "")}"##
    }

    /// The moments a server was told `s1` was played, in milliseconds.
    private static func moments(_ stand: JellyfinStand) -> [Double] {
        stand.server.requests.filter { $0.method == "POST" && $0.path == played }
            .map { ServerTimestamp.milliseconds($0.query("datePlayed") ?? "") ?? -1 }
    }

    private static func account(_ stand: JellyfinStand) -> String {
        HeldPlayRule.account(service: "jf", server: stand.client.serverURL, user: stand.client.username)
    }

    private static func account(_ stand: SubsonicStand) -> String {
        HeldPlayRule.account(service: "sub", server: stand.client.baseURL.absoluteString, user: stand.client.username)
    }

    private static func hear(_ provider: any AudioProvider, _ itemId: String, at seconds: Double = 10) async {
        try? await provider.updateProgress(itemId: itemId, currentTime: seconds, duration: 400, isFinished: false)
    }

    private static func withDatabase(_ body: (MaerDatabase) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("held-plays-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await body(MaerDatabase(path: folder.appendingPathComponent("maer.sqlite").path))
    }

    @Test("a play the server does not take now goes out later, once, with its own moment, also after a restart of the app")
    func aHeldPlayGoesOutOnce() async throws {
        try await Self.withDatabase { database in
            let plays = HeldPlays(database: database)
            let sub = try await SubsonicStand.start(["getAlbum": Self.subsonicAlbum], plays: plays)
            let jf = try await Self.jellyfin(plays)
            defer { sub.stop(); jf.stop() }
            _ = try await sub.provider.fetchItemDetail(itemId: "sub:album:a")
            _ = try await jf.provider.fetchItemDetail(itemId: "jf:album:a")
            sub.block("scrobble")
            jf.block(Self.played)
            let before = Date().timeIntervalSince1970 * 1000
            await Self.hear(sub.provider, "sub:album:a")
            await Self.hear(jf.provider, "jf:album:a")
            await Self.hear(sub.provider, "sub:album:a", at: 40)
            await Self.hear(jf.provider, "jf:album:a", at: 40)
            let after = Date().timeIntervalSince1970 * 1000
            #expect(sub.asked("scrobble").count == 1 && Self.moments(jf).count == 1, "a held play is sent again at every write")
            await plays.awaitPendingWrites()

            sub.block("scrobble", false)
            jf.block(Self.played, false)
            let read = HeldPlays(database: database)
            let laterSub = SubsonicProvider(client: sub.client, plays: read)
            let laterJf = JellyfinProvider(client: jf.client, plays: read)
            for _ in 1...2 {
                await laterSub.sendHeldPlays()
                await laterJf.sendHeldPlays()
            }
            let sent = sub.asked("scrobble").dropFirst().map { Double($0.query("time") ?? "") ?? -1 }
            #expect(sent.count == 1 && sent.allSatisfy { $0 >= before - 1 && $0 <= after + 1 }, "\(sent)")
            let marked = Array(Self.moments(jf).dropFirst())
            #expect(marked.count == 1 && marked.allSatisfy { $0 >= before - 1 && $0 <= after + 1 }, "\(marked)")
            await read.awaitPendingWrites()
            let again = HeldPlays(database: database)
            #expect(again.waiting(for: Self.account(sub)).isEmpty && again.waiting(for: Self.account(jf)).isEmpty)
        }
    }

    @Test("a play that may have arrived asks the server first: sent only when the song was last played before it",
          arguments: [("2026-12-25T04:00:00.000Z", 0), ("2026-12-25T05:00:00Z", 0), ("2026-12-25T03:00:00.000Z", 1), (nil, 1)] as [(String?, Int)])
    func aDoubtfulPlayAsks(last: String?, sends: Int) async throws {
        let heard = try #require(ServerTimestamp.milliseconds("2026-12-25T04:00:00.000Z"))
        let plays = HeldPlays(database: nil)
        let jf = try await Self.jellyfin(plays, lastPlayed: last)
        defer { jf.stop() }
        plays.hold(HeldPlay(song: "s1", account: Self.account(jf), heardMs: heard, isUnderway: true))
        await jf.provider.sendHeldPlays()
        #expect(jf.server.requests.contains { $0.path == Self.s1 }, "the server was not asked")
        #expect(Self.moments(jf).count == sends)
        #expect(plays.waiting(for: Self.account(jf)).isEmpty)
    }

    /// Navidrome leaves both fields out for a song nobody heard (measured at
    /// 0.64.2 to 0.66.0); OpenSubsonic lets a server leave them out always.
    @Test("a server that names no last play counts a doubtful play as arrived; one that names an older one gets it, and Navidrome, where none means never",
          arguments: [(nil, nil, 0), (nil, "gonic", 0), (nil, "navidrome", 1), ("2026-12-25T03:00:00Z", "navidrome", 1),
                      ("2026-12-25T04:00:00.123456789Z", "navidrome", 0)] as [(String?, String?, Int)])
    func aSilentServerHasIt(played: String?, server: String?, sends: Int) async throws {
        let heard = try #require(ServerTimestamp.milliseconds("2026-12-25T04:00:00.000Z"))
        let plays = HeldPlays(database: nil)
        let type = server.map { ##", "openSubsonic": true, "type": "\##($0)""## } ?? ""
        let sub = try await SubsonicStand.start(["getSong": Self.subsonicSong(played: played) + type], plays: plays)
        defer { sub.stop() }
        plays.hold(HeldPlay(song: "s1", account: Self.account(sub), heardMs: heard, isUnderway: true))
        await sub.provider.sendHeldPlays()
        #expect(sub.asked("getSong").count == 1, "the server was not asked")
        #expect(sub.asked("scrobble").count == sends)
        #expect(plays.waiting(for: Self.account(sub)).isEmpty)
    }

    @Test("a late play never sets the last play at Jellyfin back: the newer date of the server goes with it")
    func theDateStays() async throws {
        let plays = HeldPlays(database: nil)
        let jf = try await Self.jellyfin(plays, lastPlayed: "2026-12-25T05:00:00.000Z")
        defer { jf.stop() }
        let heard = try #require(ServerTimestamp.milliseconds("2026-12-25T04:00:00.000Z"))
        plays.hold(HeldPlay(song: "s1", account: Self.account(jf), heardMs: heard, isUnderway: false))
        await jf.provider.sendHeldPlays()
        #expect(Self.moments(jf) == [heard + 3_600_000])
    }

    @Test("another account gets nothing, and a deleted sign-in takes the plays of its service with it")
    func everyPlayStaysWithItsAccount() async throws {
        let plays = HeldPlays(database: nil)
        let jf = try await Self.jellyfin(plays)
        defer { jf.stop() }
        let own = Self.account(jf)
        let foreign = HeldPlayRule.account(service: "jf", server: jf.client.serverURL, user: "somebody")
        let music = HeldPlayRule.account(service: "sub", server: jf.client.serverURL, user: jf.client.username)
        for account in [own, foreign, music] {
            plays.hold(HeldPlay(song: "s1", account: account, heardMs: 1_000, isUnderway: false))
        }
        await jf.provider.sendHeldPlays()
        #expect(Self.moments(jf).count == 1)
        #expect(plays.waiting(for: foreign).count == 1 && plays.waiting(for: music).count == 1)
        plays.forget(service: "jf")
        #expect(plays.waiting(for: foreign).isEmpty)
        #expect(plays.waiting(for: music).count == 1, "the plays of the other service went too")
    }

    @Test("a switch of the sign-in drops what waits for the account before, at both services")
    func aSwitchDropsThePlays() {
        AppStorageKeys.jellyfinServerURLValue = "https://one.example"
        AppStorageKeys.jellyfinUsernameValue = "anna"
        AppStorageKeys.subsonicServerURLValue = "https://one.example"
        AppStorageKeys.subsonicUsernameValue = "anna"
        let (jf, sub) = ("jf|held-play-test", "sub|held-play-test")
        for account in [jf, sub] { HeldPlays.app.hold(HeldPlay(song: "s1", account: account, heardMs: 1, isUnderway: false)) }
        #expect(!JellyfinProvider.forgetAccessOnSwitch(to: "https://one.example", user: "anna"))
        #expect(HeldPlays.app.waiting(for: jf).count == 1, "the same account lost its plays")
        #expect(JellyfinProvider.forgetAccessOnSwitch(to: "https://two.example", user: "anna"))
        #expect(HeldPlays.app.waiting(for: jf).isEmpty && HeldPlays.app.waiting(for: sub).count == 1)
        #expect(SubsonicProvider.forgetAccessOnSwitch(to: "https://two.example", user: "anna"))
        #expect(HeldPlays.app.waiting(for: sub).isEmpty)
    }

    @Test("the pass of the queues sends the plays that wait, to every music server")
    func thePassSendsThem() async throws {
        let plays = HeldPlays(database: nil)
        let sub = try await SubsonicStand.start(plays: plays)
        let jf = try await Self.jellyfin(plays)
        defer { sub.stop(); jf.stop() }
        plays.hold(HeldPlay(song: "s1", account: Self.account(sub), heardMs: 1_000, isUnderway: false))
        plays.hold(HeldPlay(song: "s1", account: Self.account(jf), heardMs: 2_000, isUnderway: false))
        await AppHousekeeping.sendHeldPlays(to: [sub.provider, jf.provider])
        #expect(sub.asked("scrobble").count == 1 && Self.moments(jf) == [2_000])
        #expect(plays.waiting(for: Self.account(sub)).isEmpty && plays.waiting(for: Self.account(jf)).isEmpty)
    }

    @Test("a server that serves no music now is asked too: audiobooks from Subsonic, music from Jellyfin")
    func everyServiceIsAsked() {
        AppStorageKeys.subsonicServerURLValue = "https://books.example.test"
        AppStorageKeys.jellyfinServerURLValue = "https://music.example.test"
        #expect(Set(AppSession.shared.playCountingServers.map(\.providerId)) == ["sub", "jf"])
    }

    @Test("a song the server no longer has leaves the list, and the next one still goes")
    func aGoneSongLeaves() async throws {
        let plays = HeldPlays(database: nil)
        let jf = try await Self.jellyfin(plays)
        defer { jf.stop() }
        jf.answer("/Users/Me", ##"{"Id": "u", "Name": "hoerer"}"##)
        plays.hold(HeldPlay(song: "missing", account: Self.account(jf), heardMs: 1_000, isUnderway: false))
        plays.hold(HeldPlay(song: "s1", account: Self.account(jf), heardMs: 2_000, isUnderway: false))
        await jf.provider.sendHeldPlays()
        #expect(plays.waiting(for: Self.account(jf)).isEmpty)
        #expect(Self.moments(jf) == [2_000])
    }

    /// A proxy whose container stopped answers 404 for every address.
    @Test("a 404 that is not the server's own word leaves the whole list, and the pass ends after three", arguments: [false, true])
    func aProxyEmptiesNothing(isUnderway: Bool) async throws {
        let plays = HeldPlays(database: nil)
        let gone = try await LoopbackServer.start { _ in .answer(.status(404)) }
        defer { gone.stop() }
        let address = gone.url().absoluteString
        let jf = JellyfinClient(serverURL: address, username: "u", password: nil, deviceId: "d", accessToken: "t", userId: "u")
        let sub = try #require(SubsonicClient(serverURL: address, username: "u", password: "p"))
        let accounts = ["jf", "sub"].map { HeldPlayRule.account(service: $0, server: address, user: "u") }
        for account in accounts {
            for ms in 1...5 { plays.hold(HeldPlay(song: "s\(ms)", account: account, heardMs: Double(ms), isUnderway: isUnderway)) }
        }
        await JellyfinProvider(client: jf, plays: plays).sendHeldPlays()
        await SubsonicProvider(client: sub, plays: plays).sendHeldPlays()
        for account in accounts { #expect(plays.waiting(for: account).count == 5, "\(account)") }
        for song in ["s4", "s5"] {
            #expect(!gone.requests.contains { $0.path.contains(song) || $0.query("id") == song }, "the pass goes on: \(gone.requests.map(\.path))")
        }
    }

    /// The songs a pass asked for, where the server answers as `answer` says.
    private static func pass(_ songs: Int, _ answer: @escaping (Int) -> (any Error)?) async -> (asked: [Int], kept: Int) {
        let plays = HeldPlays(database: nil)
        for at in 1...songs { plays.hold(HeldPlay(song: "\(at)", account: "sub|a", heardMs: Double(at), isUnderway: false)) }
        var asked: [Int] = []
        await plays.send(for: "sub|a", slackMs: 0, asksAlways: false, last: { _ in .never }) { song, _ in
            let at = Int(song) ?? 0
            asked.append(at)
            if let failure = answer(at) { throw failure }
        }
        return (asked, plays.waiting(for: "sub|a").count)
    }

    @Test("a song its server refuses does not hold the plays behind it, and stays; after three equal answers in a row the pass ends")
    func oneRefusedSongHoldsNoOther() async {
        let one = await Self.pass(4) { $0 == 1 ? Subsonic.http(400) : nil }
        #expect(one.asked == [1, 2, 3, 4] && one.kept == 1, "asked \(one.asked), kept \(one.kept)")
        let all = await Self.pass(6) { _ in Subsonic.http(400) }
        #expect(all.asked == [1, 2, 3] && all.kept == 6, "asked \(all.asked), kept \(all.kept)")
        let apart = await Self.pass(6) { $0 == 3 ? nil : Jellyfin.http(422) }
        #expect(apart.asked == [1, 2, 3, 4, 5, 6] && apart.kept == 5, "a play that went through does not start the count again: \(apart.asked)")
        let mixed = await Self.pass(4) { $0.isMultiple(of: 2) ? Subsonic.http(400) : Subsonic.http(404) }
        #expect(mixed.asked == [1, 2, 3, 4], "different answers count as one: \(mixed.asked)")
    }

    @Test("a failure of the way, the sign-in or a resting server ends the pass at its first")
    func theWayEndsThePass() async {
        let failures: [any Error] = [Subsonic.network, Jellyfin.auth, Subsonic.http(401), Subsonic.http(403), Jellyfin.http(429),
                                     Subsonic.api(code: 40, message: nil), Subsonic.api(code: 50, message: nil), Jellyfin.http(503), Subsonic.neverSent]
        for failure in failures {
            let run = await Self.pass(3) { _ in failure }
            #expect(run.asked == [1] && run.kept == 3, "\(failure): asked \(run.asked)")
        }
    }

    @Test("a song Subsonic says it does not have leaves the list")
    func subsonicSaysItIsGone() async throws {
        let plays = HeldPlays(database: nil)
        let server = try await LoopbackServer.start { request in
            .answer(.json(request.query("id") == "missing"
                ? ##"{"subsonic-response": {"status": "failed", "version": "1.16.1", "error": {"code": 70, "message": "not found"}}}"##
                : ##"{"subsonic-response": {"status": "ok", "version": "1.16.1"}}"##))
        }
        defer { server.stop() }
        let account = HeldPlayRule.account(service: "sub", server: server.url().absoluteString, user: "u")
        for (song, ms) in [("missing", 1.0), ("s1", 2.0)] { plays.hold(HeldPlay(song: song, account: account, heardMs: ms, isUnderway: false)) }
        let client = try #require(SubsonicClient(serverURL: server.url().absoluteString, username: "u", password: "p"))
        await SubsonicProvider(client: client, plays: plays).sendHeldPlays()
        #expect(plays.waiting(for: account).isEmpty && server.requests.count == 2)
    }

    /// The host asked for an hour's rest, so the courtesy gate sends nothing.
    @Test("a play to a server that rests was never sent, by neither client")
    func aRestingServerWasNotAsked() async throws {
        let url = try #require(URL(string: "https://resting-\(UUID().uuidString.lowercased()).example.test"))
        await HostCourtesy.shared.leave(try await HostCourtesy.shared.enter(url), status: 429, retryAfter: "3600")
        let jf = JellyfinClient(serverURL: url.absoluteString, username: "u", password: nil, deviceId: "d", accessToken: "t", userId: "u")
        await #expect(throws: Jellyfin.neverSent) { try await jf.markPlayed(itemId: "s1", at: Date()) }
        let sub = try #require(SubsonicClient(serverURL: url.absoluteString, username: "u", password: "p"))
        await #expect(throws: Subsonic.neverSent) { try await sub.scrobble(id: "s1", heardMs: 1_000) }
    }

    @Test("a play is kept as underway before it leaves, so an end of the app in between sends nothing twice")
    func underwayBeforeItLeaves() async throws {
        try await Self.withDatabase { database in
            let plays = HeldPlays(database: database)
            plays.hold(HeldPlay(song: "s1", account: "jf|a", heardMs: 1_000, isUnderway: false))
            var kept: [HeldPlay] = []
            await plays.send(for: "jf|a", slackMs: 0, last: { _ in .never }) { _, _ in
                kept = HeldPlays(database: database).waiting(for: "jf|a")
            }
            #expect(kept.map(\.isUnderway) == [true])
        }
    }

    @Test("an account holds a thousand plays, and the oldest goes for a new one")
    func theOldestGoes() {
        let plays = HeldPlays(database: nil)
        plays.hold(HeldPlay(song: "other", account: "sub|b", heardMs: 0, isUnderway: false))
        for ms in 1...1_001 { plays.hold(HeldPlay(song: "s", account: "jf|a", heardMs: Double(ms), isUnderway: false)) }
        let kept = plays.waiting(for: "jf|a")
        #expect(kept.count == 1_000)
        #expect(kept.first?.heardMs == 2 && kept.last?.heardMs == 1_001)
        #expect(plays.waiting(for: "sub|b").count == 1)
    }

    @Test("a failure says whether the play waits, may have counted or is gone")
    func everyFailureHasItsFate() {
        let waits: [any Error] = [Jellyfin.neverSent, Subsonic.neverSent, Jellyfin.auth, Jellyfin.blockedHere, Subsonic.blockedHere,
                                  Jellyfin.http(429), Subsonic.http(401), Subsonic.api(code: 40, message: nil), CleartextRefusal(host: "h"),
                                  Jellyfin.signInAgain, Jellyfin.accessUnknown,
                                  Jellyfin.http(404), Jellyfin.http(400), Subsonic.http(404), Subsonic.http(410)]
        let underway: [any Error] = [Jellyfin.network, Jellyfin.unreached(-1005), Subsonic.network, Jellyfin.http(500), Subsonic.http(504), Subsonic.decoding, CancellationError()]
        let gone: [any Error] = [Subsonic.api(code: 70, message: nil), Subsonic.api(code: 10, message: nil)]
        for failure in waits { #expect(HeldPlayRule.fate(of: failure) == .waits, "\(failure)") }
        for failure in underway { #expect(HeldPlayRule.fate(of: failure) == .underway, "\(failure)") }
        for failure in gone { #expect(HeldPlayRule.fate(of: failure) == .gone, "\(failure)") }
    }

    /// Nothing listens at the port: the connection is refused, so no request left.
    @Test("a play to a server that is not there never left the device, one whose answer broke off may have counted")
    func onlyARefusedConnectionNeverLeft() async throws {
        let stopped = try await JellyfinStand.start()
        stopped.stop()
        await #expect(throws: Jellyfin.neverSent) { try await stopped.client.markPlayed(itemId: "s1", at: Date()) }
        let broken = try await LoopbackServer.start { _ in .hangUp }
        defer { broken.stop() }
        let client = JellyfinClient(serverURL: broken.url().absoluteString, username: "u", password: nil, deviceId: "d", accessToken: "t", userId: "u")
        await #expect(throws: Jellyfin.unreached(URLError.Code.networkConnectionLost.rawValue)) { try await client.markPlayed(itemId: "s1", at: Date()) }
    }

    /// A server at home, asked from elsewhere, does not refuse: nothing
    /// comes back at all. Both ways end in the same timeout.
    @Test("a timeout before a connection stood never left the device, one that waited for its answer may have counted")
    func onlyATimeoutWithoutAConnectionNeverLeft() async throws {
        func timesOut(at url: URL) async throws -> URLError {
            var request = URLRequest(url: url, timeoutInterval: 1)
            request.httpMethod = "POST"
            return try #require(await #expect(throws: URLError.self) { _ = try await RequestRetryPolicy.fetch(request, repeatable: false) })
        }
        // No interface has this address of the loopback: nothing answers, nothing refuses.
        let unreached = try await timesOut(at: try #require(URL(string: "http://127.0.0.2:4533/")))
        #expect(unreached.code == .timedOut, "the precondition: \(unreached)")
        #expect(RequestRetryPolicy.neverLeft(unreached))
        let silent = try await LoopbackServer.start { _ in .silence }
        defer { silent.stop() }
        let unanswered = try await timesOut(at: silent.url())
        #expect(silent.requests.count == 1, "the precondition: the request arrived")
        #expect(unanswered.code == .timedOut, "the precondition: \(unanswered)")
        #expect(!RequestRetryPolicy.neverLeft(unanswered))
    }
}
#endif
