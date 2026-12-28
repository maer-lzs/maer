// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Two people of one Audiobookshelf server share one Mär Sync account: the
/// claim of a device that plays an episode or a book names who listens, and it
/// moves, stops and shows nothing at the other person's device.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles)
struct ClaimPersonTests {
    private nonisolated static let anna = "8a1f4a0e-6f0c-4b7e-9a55-0c2d3e4f5a6b"
    private nonisolated static let annasNumber: Double = 3_450_974_208_381_798
    private nonisolated static let ben = "usr_abcdefgh1234567890"
    private nonisolated static let bensNumber: Double = 7_943_692_880_378_838
    private nonisolated static let now = 1_000_000_000.0

    private let id = "abspod:show:\(UUID().uuidString)"

    private func signIn(_ user: String?, at server: String? = "https://abs.example.test") {
        AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)
        AppStorageKeys.set(server, for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set(user, for: AppStorageKeys.absSignedInUser)
    }

    private func claim(_ device: String, _ item: String? = nil, person: Double?, ageMs: Double = 5_000,
                       released: Bool = false) -> PlaybackClaim {
        PlaybackClaim(deviceId: device, itemId: item ?? id, t: Self.now - ageMs, released: released,
                      position: 700, title: "An episode", deviceName: device, person: person)
    }

    /// A runner over a carrier that holds `claims`, and what it fires.
    private func runner(_ claims: [PlaybackClaim] = [])
        -> (sync: PlaybackClaimSync, carrier: ClaimCarrierTests.RecordingCarrier, fired: () -> [String]) {
        let carrier = ClaimCarrierTests.RecordingCarrier()
        carrier.held = claims
        let sync = PlaybackClaimSync(carrier: carrier, deviceId: { "own" }, deviceName: { "iPhone" }, now: { Self.now })
        var fired: [String] = []
        sync.onForeignClaim = { fired.append($0.deviceId) }
        return (sync, carrier, { fired })
    }

    // MARK: What travels

    @Test("a claim and its release name who listens, on both ways to the other device")
    func theClaimNamesThePerson() throws {
        signIn(Self.anna)
        let (sync, carrier, _) = runner()
        sync.claimIfDue(itemId: id, position: 12, person: Self.annasNumber, epoch: nil, forced: true)
        sync.release(itemId: id, position: 20, person: Self.annasNumber, epoch: nil)
        #expect(carrier.written.map(\.released) == [false, true])
        for written in carrier.written {
            #expect((written.plist["person"] as? NSNumber)?.doubleValue == Self.annasNumber)
            #expect(PlaybackClaim.from(plist: written.plist) == written)
            #expect(MaerSyncClaimWire.decode(try MaerSyncClaimWire.encode(written)) == written, "the number changed on the way")
        }
    }

    @Test("a claim that names nobody has no such field, and one of an older build reads as before")
    func nobodyIsNoField() {
        let (sync, carrier, _) = runner()
        signIn(Self.anna)
        sync.claimIfDue(itemId: "rss:show:ep", position: 12, person: nil, epoch: nil, forced: true)
        #expect(carrier.written.count == 1)
        #expect(carrier.written.first?.plist.keys.contains("person") == false)
        let old = PlaybackClaim.from(plist: ["device": "other", "item": id, "t": Self.now, "pos": 40.0])
        #expect(old?.person == nil && old?.position == 40)
    }

    // MARK: What another device's claim does here

    @Test("another person's claim stops, shows and hands over nothing, on the same episode and on another", arguments: [true, false])
    func theOthersClaimDoesNothing(sameEpisode: Bool) {
        signIn(Self.anna)
        let (sync, _, fired) = runner([claim("bens", sameEpisode ? nil : "abspod:show:another", person: Self.bensNumber)])
        sync.poll()
        #expect(fired().isEmpty, "the other person's play reached the player")
        #expect(sync.hint == nil, "the other person's title is shown")
        #expect(sync.current == nil, "the other person's place is held for a start")
    }

    @Test("another person's release is not taken either")
    func theOthersReleaseDoesNothing() {
        signIn(Self.anna)
        let (sync, _, fired) = runner([claim("bens", person: Self.bensNumber, released: true)])
        sync.poll()
        #expect(fired().isEmpty)
        #expect(sync.current == nil)
    }

    @Test("a newer claim of another person does not hide the person's own other device")
    func theOwnDeviceStillCounts() {
        signIn(Self.anna)
        let (sync, _, fired) = runner([claim("annas-ipad", person: Self.annasNumber, ageMs: 9_000),
                                       claim("bens", person: Self.bensNumber, ageMs: 1_000)])
        sync.poll()
        #expect(fired() == ["annas-ipad"])
        #expect(sync.hint?.deviceId == "annas-ipad")
    }

    @Test("signed in while the server has not said who: a claim with a number is another's, one without counts as before")
    func theOwnNumberIsNotKnownYet() {
        signIn(nil)
        let (named, _, firedByNamed) = runner([claim("other", person: Self.annasNumber)])
        named.poll()
        #expect(firedByNamed().isEmpty && named.hint == nil)
        let (unnamed, _, firedByUnnamed) = runner([claim("other", person: nil)])
        unnamed.poll()
        #expect(firedByUnnamed() == ["other"] && unnamed.hint != nil)
    }

    @Test("a claim held from before somebody else signed in falls at the next look")
    func theHeldClaimFallsWithTheSignIn() {
        signIn(Self.anna)
        let (sync, _, _) = runner([claim("annas-ipad", person: Self.annasNumber)])
        sync.poll()
        #expect(sync.hint != nil, "the precondition: the own other device is shown")
        signIn(Self.ben)
        sync.poll()
        #expect(sync.hint == nil && sync.current == nil)
    }

    // MARK: What stays for one person

    @Test("one person with two devices: the other device stops this one and is shown, with the number and without it",
          arguments: [annasNumber, nil])
    func onePersonGoesOnAsBefore(person: Double?) {
        signIn(Self.anna)
        let (sync, _, fired) = runner([claim("annas-ipad", person: person)])
        sync.poll()
        #expect(fired() == ["annas-ipad"])
        #expect(sync.hint?.deviceId == "annas-ipad" && sync.current?.position == 700)
    }

    @Test("a device without a sign-in at Audiobookshelf stands down for an episode as before")
    func noSignInStandsDown() {
        signIn(nil, at: nil)
        let (sync, _, fired) = runner([claim("other", person: Self.annasNumber)])
        sync.poll()
        #expect(fired() == ["other"])
        #expect(sync.hint?.deviceId == "other")
    }

    // MARK: Where a start begins

    @Test("a start takes the place of the own claim and of one that names nobody, never another person's",
          arguments: [(annasNumber, annasNumber, true), (nil, annasNumber, true), (nil, nil, true),
                      (bensNumber, annasNumber, false), (annasNumber, nil, false)] as [(Double?, Double?, Bool)])
    func whosePlaceAStartTakes(named: Double?, own: Double?, taken: Bool) {
        let place = PlaybackClaimRules.takeoverPosition(claim: claim("other", person: named), itemId: id,
                                                        ownDeviceId: "own", nowMs: Self.now, ownPerson: own)
        #expect(place == (taken ? 700 : nil))
    }

    @Test("play goes on at the own place while another person hears the same episode elsewhere", .needsAudio,
          arguments: [(bensNumber, false), (annasNumber, true)])
    func thePlayerStartsAtItsPlace(person: Double, moves: Bool) async throws {
        signIn(Self.anna)
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let source = FailedLoadTests.MovingSource()
        source.second = file
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        await model.load(item: LibraryItemDetail(
            id: id,
            media: LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: [
                ABSAudioTrack(index: 0, startOffset: 0, duration: 60, contentUrl: "second", metadata: nil),
            ]),
            userMediaProgress: nil), restart: true)
        #expect(model.listenerNumber == Self.annasNumber, "the precondition: the episode is Anna's")
        let nowMs = Date().timeIntervalSince1970 * 1000
        let other = PlaybackClaim(deviceId: "other", itemId: id, t: nowMs + 1_000, position: 45, person: person)
        model.foreignClaim = { (other, nowMs) }
        await model.playWithServerCheck(caller: "witness")
        #expect((model.currentTime >= 44) == moves, "it plays at \(model.currentTime)")
    }

    // MARK: A book

    /// A library id names no source: it is a book of Audiobookshelf.
    private let book = "li_\(UUID().uuidString)"

    @Test("another person's book pauses nothing, is not shown and hands over nothing; the own other device does all three",
          arguments: [(bensNumber, false), (annasNumber, true)])
    func whoseBookCounts(person: Double, counts: Bool) {
        signIn(Self.anna)
        let (sync, _, fired) = runner([claim("other", book, person: person)])
        sync.poll()
        #expect(fired() == (counts ? ["other"] : []))
        #expect((sync.hint != nil) == counts && (sync.current != nil) == counts)
    }

    /// What a claim that names nobody gives hangs on the server of the title
    /// (`theBookStaysAtItsPlace`, `ClaimAndServerPlaceTests`).
    @Test("a book begins at the place of the claim that names its person, never at one that names another",
          arguments: [(annasNumber, annasNumber, true), (bensNumber, annasNumber, false), (annasNumber, nil, false)] as [(Double, Double?, Bool)])
    func whoseBookPlaceAStartTakes(named: Double, own: Double?, taken: Bool) {
        let place = PlaybackClaimRules.takeoverPosition(claim: claim("other", book, person: named), itemId: book,
                                                        ownDeviceId: "own", nowMs: Self.now, ownPerson: own)
        #expect(place == (taken ? 700 : nil))
    }

    /// Plays the book on Anna's device, which stands at 10 as her server
    /// does, while another device says it plays it at 45.
    private func playsTheBook(claimed person: Double?, at address: String = "https://abs.example.test",
                              before: (RestoreAsksFirstTests.Server) -> Void = { _ in },
                              _ body: (RestoreAsksFirstTests.Server, PlayerViewModel) async throws -> Void) async throws {
        signIn(Self.anna, at: address)
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let server = RestoreAsksFirstTests.Server(file: file.path, id: book, position: 10, minutesAgo: 30)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: book))
        try #require(model.currentTime == 10, "the precondition: the book stands at Anna's place")
        before(server)
        let nowMs = Date().timeIntervalSince1970 * 1000
        let other = PlaybackClaim(deviceId: "other", itemId: book, t: nowMs + 1_000, position: 45, person: person)
        model.foreignClaim = { (other, nowMs) }
        await model.playWithServerCheck(caller: "witness")
        #expect(model.isPlaying)
        try await body(server, model)
        model.stop()
        await model.stopRound?.value // may be nil: a stop of a silent player keeps its round, nothing is asked of it here
        await SyncQueue.shared.remove(itemId: book, ifStill: SyncQueue.shared.pendingUpdate(itemId: book))
        ListeningStore.clearBackup(book)
    }

    @Test("a book another person hears stays at the own place, and the server gets the own one", .needsAudio, arguments: [bensNumber, nil])
    func theBookStaysAtItsPlace(person: Double?) async throws {
        try await playsTheBook(claimed: person) { server, model in
            #expect(model.currentTime < 44, "it plays at \(model.currentTime)")
            model.pause()
            await model.pauseRound?.value // may be nil: with nothing to send the pause has no round
            #expect(server.position < 44 && server.writes.allSatisfy { $0 < 44 }, "the server got the other person's place: \(server.writes)")
            #expect(ListeningStore.storedEntry(book).flatMap(StandPerson.number(in:)) == nil, "the entry of a book names somebody")
        }
    }

    @Test("a book goes on where the own other device stands, also where this one knows the server under another address", .needsAudio,
          arguments: ["https://abs.example.test", "http://home.example.test:13378"])
    func theBookFollowsTheOwnDevice(address: String) async throws {
        try await playsTheBook(claimed: Self.annasNumber, at: address) { _, model in
            #expect(model.currentTime >= 44, "it plays at \(model.currentTime)")
        }
    }

    @Test("a book follows the own other device while the server cannot be reached", .needsAudio)
    func theBookFollowsWithoutTheServer() async throws {
        try await playsTheBook(claimed: Self.annasNumber, before: { $0.offline = true }) { _, model in
            #expect(model.currentTime >= 44, "it plays at \(model.currentTime)")
        }
    }

    // MARK: One person, an old device and a new one

    @Test("an old device plays a book and names nobody: it still stops the new one and is shown there")
    func theOldDeviceStillStopsTheNewOne() {
        signIn(Self.anna)
        let (sync, _, fired) = runner([claim("old", book, person: nil)])
        sync.poll()
        #expect(fired() == ["old"] && sync.hint?.deviceId == "old")
    }

    @Test("from an old device to a new one the book goes on at the newest place the server holds", .needsAudio)
    func theBookGoesOnFromAnOldDevice() async throws {
        try await playsTheBook(claimed: nil, before: { server in
            server.position = 40
            server.lastUpdate = RestoreAsksFirstTests.ago(0)
        }) { _, model in
            await eventually("the book goes to the newest place of the server") { model.currentTime >= 39 }
            #expect(model.currentTime >= 39, "it plays at \(model.currentTime)")
        }
    }

    @Test("from an old device to a new one without the server the book plays from the place kept here", .needsAudio)
    func theBookPlaysWithoutTheServer() async throws {
        try await playsTheBook(claimed: nil, before: { $0.offline = true }) { server, model in
            #expect(model.currentTime >= 9 && model.currentTime < 44, "it plays at \(model.currentTime)")
            #expect(server.writes.isEmpty)
        }
    }
}

extension SignOutSuites {
    /// The claims and the moment Audiobookshelf names the person signed in.
    @MainActor
    @Suite(.serialized, .ownStores, .ownWidgetFiles)
    struct ClaimBeforeTheNameTests {
        @Test("signed out, the device still knows whose the episodes here are: their claim hands its place over, another person's never does")
        func aSignedOutDeviceKnowsItsPerson() async throws {
            let stand = ABSSignInSwitchTests.Stand()
            defer { stand.restore() }
            let server = try await LoopbackServer.start(SyncQueueSignInTests.answers(SyncQueueSignInTests.anna))
            defer { server.stop() }
            let device = SyncQueueSignInTests.Device(at: server, user: SyncQueueSignInTests.anna)
            device.auth.logout()
            try #require(!device.auth.isLoggedIn, "the precondition: signed out")
            let id = "abspod:show:downloaded", nowMs = Date().timeIntervalSince1970 * 1000
            for (user, isOwn) in [(SyncQueueSignInTests.anna, true), (SyncQueueSignInTests.ben, false)] {
                let claim = PlaybackClaim(deviceId: "other", itemId: id, t: nowMs, position: 45, person: StandPerson.number(ofUser: user))
                #expect(StandPerson.isAnothers(claim.person) == !isOwn)
                let place = PlaybackClaimRules.takeoverPosition(claim: claim, itemId: id, ownDeviceId: "own", nowMs: nowMs,
                                                                ownPerson: StandPerson.now(for: id))
                #expect(place == (isOwn ? 45 : nil))
            }
        }

        @Test("the server names the person after the claim came: the claims are asked again at once",
              arguments: [(SyncQueueSignInTests.anna, true), (SyncQueueSignInTests.ben, false)])
        func theClaimsAreAskedAgain(named: String, isTheirs: Bool) async throws {
            let stand = ABSSignInSwitchTests.Stand()
            defer { stand.restore() }
            let server = try await LoopbackServer.start(SyncQueueSignInTests.answers(SyncQueueSignInTests.anna))
            defer { server.stop() }
            let device = SyncQueueSignInTests.Device(at: server, user: nil)
            AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)
            let carrier = ClaimCarrierTests.RecordingCarrier()
            let nowMs = Date().timeIntervalSince1970 * 1000
            carrier.held = [PlaybackClaim(deviceId: "other", itemId: "abspod:show:named-later", t: nowMs,
                                          person: StandPerson.number(ofUser: named))]
            let sync = PlaybackClaimSync(carrier: carrier, deviceId: { "own" }, deviceName: { "iPhone" }, now: { nowMs })
            var fired: [String] = []
            sync.onForeignClaim = { fired.append($0.deviceId) }
            sync.start()
            #expect(fired.isEmpty, "the precondition: nobody knows yet whose claim it is")
            await device.auth.learnUser()
            try #require(AppStorageKeys.string(AppStorageKeys.absSignedInUser) == SyncQueueSignInTests.anna, "the precondition: the server named the person")
            #expect(fired == (isTheirs ? ["other"] : []))
            #expect((sync.hint != nil) == isTheirs)
        }
    }
}
#endif
