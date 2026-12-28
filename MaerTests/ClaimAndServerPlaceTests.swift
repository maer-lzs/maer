// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Two people with users of their own at one Jellyfin or one server of the
/// Subsonic kind share one Mär Sync account. Where that server keeps a place
/// of the title for each of them, a start asks the server and not the claim
/// of the other device, which names nobody; every other title follows the
/// claim. And the device that gives way writes its place at once, so that one
/// person with two devices finds it there.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles)
struct ClaimAndServerPlaceTests {
    nonisolated enum Service: CaseIterable, Sendable { case subsonic, jellyfin }
    /// The ways a device that plays gives its place away.
    nonisolated enum Way: CaseIterable, Sendable { case takeover, pause, stop, background }

    private final class Rows: SyncQueueStorage {
        var held: [String: SyncQueue.PendingUpdate] = [:]
        func load() -> [String: SyncQueue.PendingUpdate] { held }
        func save(_ pending: [String: SyncQueue.PendingUpdate]) { held = pending }
        func awaitPendingWrites() async {}
        let startReadFailed = false
    }

    // MARK: What a source says of its places

    private static func claim(_ id: String, at place: Double) -> (claim: PlaybackClaim?, receivedMs: Double?) {
        let nowMs = Date().timeIntervalSince1970 * 1000
        return (PlaybackClaim(deviceId: "other", itemId: id, t: nowMs + 1_000, position: place), nowMs)
    }

    /// Plays a title at 10 while another device says it plays it at 45, and
    /// answers where it goes on.
    private func plays(_ kind: String, _ place: ServerPlace, offline: Bool = false) async throws -> (place: Double, written: [Double]) {
        let file = try TickWorkTests().tone(seconds: 60), id = "\(kind):\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(at: file) }
        let server = RestoreAsksFirstTests.Server(file: file.path, id: id, position: 10, minutesAgo: 30)
        server.isMusic(place)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        model.syncQueue = SyncQueue(storage: Rows(), defaults: AppStorageKeys.store)
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        #expect(model.currentTime <= 10, "the precondition: it stands at \(model.currentTime)")
        server.offline = offline
        let other = Self.claim(id, at: 45)
        model.foreignClaim = { other }
        await model.playWithServerCheck(caller: "witness")
        #expect(model.isPlaying)
        let began = model.currentTime
        model.pause()
        await model.pauseRound?.value // may be nil: the case asks what went out, and nothing may have
        model.stop()
        await model.stopRound?.value // may be nil: a stop of a silent player keeps its round, nothing is asked of it here
        ListeningStore.clearBackup(id)
        return (began, server.writes)
    }

    @Test("where the server keeps a place of the title, or nobody knows yet, a start stays at the own one, and the server gets the own one", .needsAudio,
          arguments: ["jf:book", "sub:album", "sub:playlist"], [ServerPlace.kept, .unknown])
    func theOwnPlaceStays(kind: String, place: ServerPlace) async throws {
        let (began, written) = try await plays(kind, place)
        #expect(began < 44, "it plays at \(began)")
        #expect(written.allSatisfy { $0 < 44 }, "the server got the other device's place: \(written)")
    }

    @Test("without the server the title plays from the place kept here, and nothing goes out", .needsAudio, arguments: ["jf:book", "sub:album"])
    func theOwnPlaceStaysWithoutTheServer(kind: String) async throws {
        let (began, written) = try await plays(kind, .kept, offline: true)
        #expect(began >= 9 && began < 44, "it plays at \(began)")
        #expect(written.isEmpty)
    }

    @Test("a title whose server keeps no place follows the claim as before", .needsAudio, arguments: ["jf:album", "jf:playlist", "jf:song", "sub:song", "gut", "rss:feed"])
    func withoutAPlaceTheClaimCounts(kind: String) async throws {
        let (began, _) = try await plays(kind, .notKept)
        #expect(began >= 44, "it plays at \(began)")
    }

    @Test("an episode of Audiobookshelf follows a claim that names nobody, though its server keeps a place", .needsAudio)
    func anEpisodeFollowsAnOlderBuild() async throws {
        let (began, _) = try await plays("abspod:show", .kept)
        #expect(began >= 44, "it plays at \(began)")
    }

    // MARK: The sources themselves

    /// A device with a title of a hundred seconds at a server on the
    /// loopback, which names a place of the person.
    @MainActor
    private final class Rig {
        let service: Service
        let sub: SubsonicStand, jf: JellyfinStand
        let file: URL
        let model: PlayerViewModel
        var id: String { service == .subsonic ? "sub:album:a" : "jf:book:b1" }
        var provider: any AudioProvider { service == .subsonic ? sub.provider : jf.provider }
        /// The places the server was handed, in seconds.
        var written: [Double] {
            service == .subsonic ? sub.asked("createBookmark").compactMap { $0.query("position").flatMap(Double.init).map { $0 / 1_000 } }
                : jf.written().map(\.seconds)
        }

        init(_ service: Service) async throws {
            self.service = service
            let sub = try await SubsonicStand.start([
                "getAlbum": #""album": {"id": "a", "name": "Book", "song": [{"id": "s1", "title": "One", "duration": 100}]}"#,
                "getPlaylists": #""playlists": {}"#])
            let jf = try await JellyfinStand.start(), file = try TickWorkTests().tone(seconds: 100)
            model = PlayerViewModel(provider: service == .subsonic ? sub.provider : jf.provider,
                                    localTracks: { _ in [0: file] }, isOnline: { true }, stats: OwnStats.make())
            (self.sub, self.jf, self.file) = (sub, jf, file)
            model.syncQueue = SyncQueue(storage: Rows(), defaults: AppStorageKeys.store)
            holds(20, secondsAgo: 600)
        }

        func holds(_ seconds: Int, secondsAgo: Double) {
            let moment = Date().addingTimeInterval(-secondsAgo).ISO8601Format(.init(includingFractionalSeconds: true))
            sub.answer("getBookmarks", ##""bookmarks": {"bookmark": [{"position": \##(seconds * 1_000), "comment": "sub:album:a", "changed": "\##(moment)", "entry": {"id": "s1", "title": "One"}}]}"##)
            jf.answer("/Users/u/Items/b1", ##"{"Id": "b1", "Name": "Book", "Type": "AudioBook", "RunTimeTicks": 1000000000, "UserData": {"PlaybackPositionTicks": \##(seconds * 10_000_000), "Played": false, "LastPlayedDate": "\##(moment)"}}"##)
        }

        func load() async throws { await model.load(item: try await provider.fetchItemDetail(itemId: id)) }

        /// Another device says it plays the title at `place`; then play.
        func plays(besideAClaimAt place: Double) async {
            let other = ClaimAndServerPlaceTests.claim(id, at: place)
            model.foreignClaim = { other }
            await model.playWithServerCheck(caller: "witness")
        }

        func end() {
            model.stop()
            sub.stop()
            jf.stop()
            try? FileManager.default.removeItem(at: file)
        }
    }

    @Test("a title another person hears at the same server begins at the own place, and the server gets the own one", .needsAudio, arguments: Service.allCases)
    func anotherPersonsPlaceIsNotTaken(service: Service) async throws {
        let rig = try await Rig(service)
        defer { rig.end() }
        try await rig.load()
        await rig.plays(besideAClaimAt: 80)
        #expect(rig.model.isPlaying && rig.model.currentTime >= 19 && rig.model.currentTime < 60, "it plays at \(rig.model.currentTime)")
        rig.model.pause()
        try await TaskWait.required(rig.model.pauseRound, "the round of the pause")
        #expect(!rig.written.isEmpty && rig.written.allSatisfy { $0 < 60 }, "the server got \(rig.written)")
    }

    @Test("one person, from one device to the other: the title goes on at the place the other one wrote", .needsAudio, arguments: Service.allCases)
    func oneGoesOnFromDeviceToDevice(service: Service) async throws {
        let rig = try await Rig(service)
        defer { rig.end() }
        try await rig.load()
        #expect(rig.model.currentTime == 20, "the precondition: it stands at \(rig.model.currentTime)")
        rig.holds(60, secondsAgo: 1)
        await rig.plays(besideAClaimAt: 62)
        await eventually("the title goes to the place of the server") { rig.model.currentTime >= 59 }
        #expect(rig.model.isPlaying && rig.model.currentTime >= 59, "it plays at \(rig.model.currentTime)")
    }

    @Test("the device that gives way writes its place at once", .needsAudio, arguments: Service.allCases, Way.allCases)
    func theOtherDeviceWritesAtOnce(service: Service, way: Way) async throws {
        let rig = try await Rig(service)
        defer { rig.end() }
        let model = rig.model
        try await rig.load()
        model.foreignClaim = { (nil, nil) }
        await model.playWithServerCheck(caller: "witness")
        await model.seek(to: 50, userInitiated: false)
        await eventually("no write is on its way") { !model.syncInFlight }
        let before = rig.written.count
        switch way {
        case .takeover:
            model.pause(caller: "takeover", byThePerson: false)
            try await TaskWait.required(model.pauseRound, "the round of the pause")
        case .pause:
            model.pause()
            try await TaskWait.required(model.pauseRound, "the round of the pause")
        case .stop:
            model.stop()
            try await TaskWait.required(model.stopRound, "the round of the stop")
        case .background:
            await model.syncProgress(.background)
        }
        #expect(rig.written.count > before, "nothing went out")
        #expect(abs((rig.written.last ?? 0) - 50) < 10, "it wrote \(rig.written)")
    }

    // MARK: A server without bookmarks

    @Test("an album at a server that refuses bookmarks follows the claim, also where it says so only at the play", .needsAudio, arguments: [true, false])
    func aServerWithoutBookmarks(atTheOpen: Bool) async throws {
        let rig = try await Rig(.subsonic)
        defer { rig.end() }
        if atTheOpen { rig.sub.refuse("getBookmarks") } else { rig.sub.block("getBookmarks") }
        try await rig.load()
        rig.sub.block("getBookmarks", false)
        rig.sub.refuse("getBookmarks")
        await rig.plays(besideAClaimAt: 80)
        #expect(rig.model.isPlaying && rig.model.currentTime >= 79, "it plays at \(rig.model.currentTime)")
    }

    @Test("a skip after a long pause counts from the claim, also where the server refuses bookmarks only now", .needsAudio)
    func aSkipWithoutBookmarks() async throws {
        let rig = try await Rig(.subsonic)
        defer { rig.end() }
        rig.sub.block("getBookmarks")
        try await rig.load()
        rig.sub.block("getBookmarks", false)
        rig.sub.refuse("getBookmarks")
        let other = Self.claim(rig.id, at: 60)
        rig.model.foreignClaim = { other }
        rig.model._testPaused(minutesAgo: 90)
        rig.model.skip(by: 15)
        await eventually("the skip lands behind the other device's place") { rig.model.currentTime >= 74 }
        #expect(rig.model.currentTime >= 74, "it counted from the place left here, the title stands at \(rig.model.currentTime)")
        #expect(!rig.model.isPlaying, "a skip starts the title")
    }
}
#endif
