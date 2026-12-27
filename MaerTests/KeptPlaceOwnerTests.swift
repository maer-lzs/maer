// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The place kept while the durations of a Gutenberg work are estimated is
/// its person's, like every stand: another account of Mär Sync begins at
/// none of them and takes none away, and at the return they are there.
@MainActor
@Suite(.serialized, .ownStores, .timeLimit(.minutes(1)))
struct KeptPlaceOwnerTests {
    /// The places over a file, for whoever `identity` says is signed in.
    private static func made(_ database: MaerDatabase, _ identity: @escaping () -> String?) -> EstimatedPlace {
        EstimatedPlace(database: database, identity: identity)
    }

    /// They hear a change of account at its moment, as the app's do.
    private static func follows(_ places: EstimatedPlace, at register: AccessRegister) { _ = register.enroll(places) }

    /// A device whose places follow the account signed in.
    @MainActor
    private final class Rig {
        var scope: String?
        let folder: OwnFolder
        private(set) var places: EstimatedPlace
        lazy var register = AccessRegister(identity: { [unowned self] in scope }, defaults: AppStorageKeys.store)

        init(_ scope: String?) throws {
            self.scope = scope
            folder = try OwnFolder()
            places = EstimatedPlace(database: nil)
            restarts()
        }

        /// The store of the places as the app builds it at a start.
        func restarts() {
            places = KeptPlaceOwnerTests.made(folder.database()) { [unowned self] in scope }
            KeptPlaceOwnerTests.follows(places, at: register)
            if scope != nil { register.followAll(by: "start") }
        }

        func signsIn(_ account: String?) {
            scope = account
            register.followAll(by: account == nil ? "sign-out" : "sign-in")
        }

        /// Everything written so far has landed, as before the app ends.
        func lands() async { _ = await RowKeepers.awaitAll() }

        func keeps(_ id: String, track: Int) { places.note(id, track: track, offset: 30, atMs: 1) }
        func track(_ id: String) -> Int? { places.place(id)?.track }
    }

    private static func with(_ account: String?, _ body: (Rig) async throws -> Void) async throws {
        let rig = try Rig(account)
        defer { rig.folder.remove() }
        try await body(rig)
        await rig.lands()
    }

    @Test("another person begins the same book at its start, a place of their own takes none away, and at the return the book goes on where it was left", .heldTrack)
    func theBookGoesOnForItsPersonAlone() async throws {
        try await Self.with("account-a") { rig in
            let work = try await GutenbergPlaceTests.playing(holdBehind: true, places: rig.places)
            defer { work.end() }
            await work.player.seek(to: 2_090.44)
            work.player.recordHaltStand()
            try #require(rig.track(work.id) == 5, "the precondition: the place is kept")
            work.player.stop()

            rig.signsIn("account-b")
            let theirs = try await work.again()
            #expect(theirs.currentTime < 1, "the next person begins at \(theirs.currentTime)")
            theirs.stop()
            // A stand of their own goes before every kept place. It comes
            // once the title is read, while its durations are estimated.
            let read = try await work.provider.fetchItemDetail(itemId: work.id)
            ListeningStore.record(work.id, position: 100, duration: 5_560, atMs: Date().timeIntervalSince1970 * 1000)
            let goesOn = try await work.again(over: read)
            #expect(abs(goesOn.currentTime - 100) < 1, "the precondition: their own stand counts")
            goesOn.stop()
            ListeningStore.clearBackup(work.id, epoch: nil)

            rig.signsIn("account-a")
            let back = try await work.again()
            defer { back.stop() }
            #expect(abs(back.currentTime - 2_090.44) < 1, "at the return the book begins at \(back.currentTime)")
        }
    }

    @Test("both keep a place in the same book, across a sign-out and a restart: each finds their own")
    func eachFindsTheirOwn() async throws {
        try await Self.with("account-a") { rig in
            rig.keeps("gut:1", track: 5)
            rig.keeps("gut:2", track: 7)
            rig.signsIn(nil)
            #expect(rig.track("gut:1") == 5, "a sign-out alone took the place")
            rig.signsIn("account-b")
            #expect(rig.track("gut:1") == nil && rig.track("gut:2") == nil, "the places of the person before are told")
            rig.keeps("gut:1", track: 2)
            rig.places.drop("gut:2")
            await rig.lands()
            rig.restarts()
            #expect(rig.track("gut:1") == 2 && rig.track("gut:2") == nil, "a restart mixes the places")
            rig.signsIn("account-a")
            await rig.lands()
            rig.restarts()
            #expect(rig.track("gut:1") == 5 && rig.track("gut:2") == 7, "the places of the person who is back are gone")
            rig.signsIn("account-b")
            #expect(rig.track("gut:1") == 2 && rig.track("gut:2") == nil)
        }
    }

    @Test("the same person again and the first account of the device keep the places")
    func noChangeKeepsThem() async throws {
        try await Self.with(nil) { rig in
            rig.keeps("gut:1", track: 5)
            rig.signsIn("account-a")
            #expect(rig.track("gut:1") == 5, "the first account does not take the place kept before it")
            rig.signsIn("account-a")
            rig.signsIn(nil)
            rig.signsIn("account-a")
            #expect(rig.track("gut:1") == 5, "the same person lost it")
        }
    }

    /// The rows do not read at a start (no rights on the file), and another
    /// person signs in: nothing is told and nothing goes until they read.
    @Test("places that do not read at the start are told to nobody else, what the next person keeps meanwhile is theirs, and none is lost")
    func unreadPlacesWait() async throws {
        try await Self.with("account-a") { rig in
            rig.keeps("gut:1", track: 5)
            rig.keeps("gut:2", track: 7)
            await rig.lands()
            let file = rig.folder.file("maer.sqlite").path
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file)
            rig.restarts()
            rig.signsIn("account-b")
            rig.keeps("gut:1", track: 2)
            let told = rig.track("gut:1")
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file)
            #expect(told == nil, "a place is told while nobody knows whose the places are")

            #expect(rig.track("gut:1") == 2, "the place kept meanwhile is \(String(describing: rig.track("gut:1")))")
            #expect(rig.track("gut:2") == nil, "a place of the person before is told")
            await rig.lands()
            rig.signsIn("account-a")
            #expect(rig.track("gut:1") == 5 && rig.track("gut:2") == 7, "places are lost over rows that did not read")
        }
    }

    @Test("a place kept while the rows did not read takes no other away once they do")
    func aPlaceKeptMeanwhileTakesNoneAway() async throws {
        try await Self.with(nil) { rig in
            rig.keeps("gut:1", track: 5)
            await rig.lands()
            let file = rig.folder.file("maer.sqlite").path
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file)
            rig.restarts()
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file)
            rig.keeps("gut:2", track: 7)
            await rig.lands()
            #expect(rig.track("gut:1") == 5 && rig.track("gut:2") == 7, "a place kept meanwhile took the others away")
            rig.restarts()
            #expect(rig.track("gut:1") == 5 && rig.track("gut:2") == 7, "the rows lost a place")
        }
    }

    @Test("the app's one store of kept places hears every change of account")
    func theAppsStoreFollows() {
        _ = EstimatedPlace.shared
        #expect(AccessFollowers.names.contains("estimated-place"), "the kept places hear no change of account")
    }
}
#endif
