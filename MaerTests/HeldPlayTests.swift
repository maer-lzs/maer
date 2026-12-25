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

    /// Navidrome names the last play, a plain Subsonic server does not.
    @Test("a server that names no last play counts a doubtful play as arrived, one that names an older one gets it",
          arguments: [(nil, 0), ("2026-12-25T03:00:00Z", 1)] as [(String?, Int)])
    func aSilentServerHasIt(played: String?, sends: Int) async throws {
        let heard = try #require(ServerTimestamp.milliseconds("2026-12-25T04:00:00.000Z"))
        let plays = HeldPlays(database: nil)
        let sub = try await SubsonicStand.start(["getSong": Self.subsonicSong(played: played)], plays: plays)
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

    @Test("the pass of the queues sends the plays that wait, to every music server", .needsTheSources)
    func thePassSendsThem() throws {
        func code(_ path: String) throws -> String {
            SyncContractFenceTests.stripped(try String(contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8))
        }
        let pass = try code("Sources/ViewModels/AppHousekeeping.swift")
        #expect(pass.contains("Task { await session.musicProvider.sendHeldPlays() }"), "the plays keep the start or do not go")
        #expect(try code("Sources/Providers/MusicUnion.swift").contains("for source in sources { await source.sendHeldPlays() }"))
    }

    @Test("a song the server no longer has leaves the list, and the next one still goes")
    func aGoneSongLeaves() async throws {
        let plays = HeldPlays(database: nil)
        let jf = try await Self.jellyfin(plays)
        defer { jf.stop() }
        plays.hold(HeldPlay(song: "missing", account: Self.account(jf), heardMs: 1_000, isUnderway: false))
        plays.hold(HeldPlay(song: "s1", account: Self.account(jf), heardMs: 2_000, isUnderway: false))
        await jf.provider.sendHeldPlays()
        #expect(plays.waiting(for: Self.account(jf)).isEmpty)
        #expect(Self.moments(jf) == [2_000])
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
                                  Jellyfin.signInAgain, Jellyfin.accessUnknown]
        let underway: [any Error] = [Jellyfin.network, Subsonic.network, Jellyfin.http(500), Subsonic.http(504), Subsonic.decoding, CancellationError()]
        let gone: [any Error] = [Jellyfin.http(404), Jellyfin.http(400), Subsonic.http(410), Subsonic.api(code: 70, message: nil), Subsonic.api(code: 10, message: nil)]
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
        await #expect(throws: Jellyfin.network) { try await client.markPlayed(itemId: "s1", at: Date()) }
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
        let door = try ShutDoor()
        defer { door.stop() }
        let unreached = try await timesOut(at: door.url)
        #expect(unreached.code == .timedOut && RequestRetryPolicy.neverLeft(unreached), "\(unreached)")
        let silent = try await LoopbackServer.start { _ in .silence }
        defer { silent.stop() }
        let unanswered = try await timesOut(at: silent.url())
        #expect(silent.requests.count == 1, "the precondition: the request arrived")
        #expect(unanswered.code == .timedOut && !RequestRetryPolicy.neverLeft(unanswered), "\(unanswered)")
    }
}

/// A port of the loopback that neither takes a connection nor refuses it:
/// the queue of a listener nobody serves, filled.
private final class ShutDoor {
    private struct Failed: Error { let step: String }
    private var sockets: [Int32] = []
    let url: URL

    init() throws {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        func at<Answer>(_ body: (UnsafeMutablePointer<sockaddr>) -> Answer) -> Answer {
            withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1, body) }
        }
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        var opened = [listener]
        guard at({ bind(listener, $0, length) }) == 0, listen(listener, 1) == 0, at({ getsockname(listener, $0, &length) }) == 0 else {
            close(listener)
            throw Failed(step: "listen")
        }
        for _ in 0..<8 {
            let filler = socket(AF_INET, SOCK_STREAM, 0)
            _ = fcntl(filler, F_SETFL, O_NONBLOCK)
            _ = at { connect(filler, $0, length) }
            opened.append(filler)
        }
        sockets = opened
        url = try #require(URL(string: "http://127.0.0.1:\(UInt16(bigEndian: address.sin_port))/"))
    }

    func stop() { for socket in sockets { close(socket) } }
}
#endif
