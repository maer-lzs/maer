// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// What an account heard stays its own when another one signs in: a write
/// that fails after the switch does not wait in the queue under the next
/// account, and the player that ends with the switch writes nothing with
/// its access. Every other failure queues as before.
extension SignOutSuites {
@MainActor
@Suite(.serialized, .ownStores)
struct LeftAccountStandTests {
    typealias Door = SignOutSuites.TokenRenewalTests.MemoryDoor
    /// The one title the loopback server answers for.
    private static let id = "title"
    private static let path = "/api/me/progress/title"

    private func client(_ server: RenewalLoopback, token: Secret) throws -> APIClient {
        let client = APIClient(baseURL: try #require(URL(string: server.address)), token: token)
        client.renewalDoor = Door(renewal: "r1").door
        client.updateRenewal("r1")
        return client
    }

    /// The title at 20 s, playing, its writes going through `client`.
    private func playing(through write: @escaping (String, Double, Double, Bool) async throws -> Void,
                         file: String) async throws -> PlayerViewModel {
        await Self.clean()
        let source = HaltStandTests.Server(file: file, position: 5)
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await source.fetchItemDetail(itemId: Self.id))
        await model.reconcileWithServer()
        source.write = write
        model.player = nil
        model.isPlaying = true
        model.currentTime = 20
        ListeningStore.record(Self.id, position: 20, duration: 60, atMs: Date().timeIntervalSince1970 * 1000)
        return model
    }

    private static func clean() async {
        await SyncQueue.shared.remove(itemId: id, ifStill: SyncQueue.shared.pendingUpdate(itemId: id))
        ListeningStore.clearBackup(id)
        ListeningStore.forgetUserDeleted(id)
    }

    private func written(_ server: RenewalLoopback, with access: String) -> Int {
        server.requests.filter { $0.path == Self.path && $0.authorization == access }.count
    }

    /// The door asks a 401 a second time after half a second; the switch
    /// lands in that time.
    @Test("a stand refused after a switch waits in no queue, at the same server and at another, and stays on the device", .needsAudio,
          arguments: [true, false])
    func aRefusedStandIsNotQueued(sameServer: Bool) async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let first = try await RenewalLoopback.start(.rotate), second = try await RenewalLoopback.start(.rotate)
        defer { first.stop(); second.stop() }
        let client = try client(first, token: "old")
        let model = try await playing(through: client.updateProgress, file: file.path)
        let round = Task { await model.syncProgress(.seek) }
        try #require(await eventually("the write is on its way") { written(first, with: "Bearer old") == 1 })
        if !sameServer { client.updateBaseURL(try #require(URL(string: second.address))) }
        client.updateToken("new")
        client.updateRenewal("r9")
        await round.value
        #expect(SyncQueue.shared.pendingUpdate(itemId: Self.id) == nil, "the stand waits for the next account")
        #expect(written(first, with: "Bearer new") + written(second, with: "Bearer new") == 0, "it was sent with the next access")
        #expect(ListeningStore.backup(Self.id)?.first == 20, "the device lost the stand")
        await Self.clean()
    }

    @Test("a write that gets no answer after a switch waits in no queue either", .needsAudio)
    func anUnansweredStandIsNotQueued() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let first = try await RenewalLoopback.start(.rotate), second = try await RenewalLoopback.start(.rotate)
        defer { second.stop() }
        let client = try client(first, token: "old")
        let model = try await playing(through: client.updateProgress, file: file.path)
        let round = Task { await model.syncProgress(.seek) }
        try #require(await eventually("the write is on its way") { written(first, with: "Bearer old") == 1 })
        first.stop()
        client.updateBaseURL(try #require(URL(string: second.address)))
        client.updateToken("new")
        client.updateRenewal("r9")
        await round.value
        #expect(SyncQueue.shared.pendingUpdate(itemId: Self.id) == nil, "the stand waits for the next account")
        await Self.clean()
    }

    @Test("a title of the account before that ends with the switch writes nothing to the next one", .needsAudio)
    func theStopOfASwitchWritesNothing() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let server = try await RenewalLoopback.start(.rotate)
        defer { server.stop() }
        // The next account's access holds already when the player ends.
        let client = try client(server, token: "new")
        let model = try await playing(through: client.updateProgress, file: file.path)
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        coordinator._testAdopt(model)
        coordinator.endPlayback(ownedBy: { $0 == Self.id }, replaced: true)
        try await TaskWait.required(model.stopRound, "the stop's round")
        #expect(written(server, with: "Bearer new") == 0, "the stand went into the next account: \(server.requests)")
        #expect(SyncQueue.shared.pendingUpdate(itemId: Self.id) == nil)
        await Self.clean()
    }

    @Test("a write that lands after the account was replaced notes no sent place and leaves the kept one", .needsAudio, .timeLimit(.minutes(1)))
    func aLateWriteNotesNothing() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let hold = HaltStandTests.Server(file: file.path, position: 5)
        hold.holdsNextWrite = true
        let model = try await playing(through: hold.updateProgress, file: file.path)
        let round = Task { await model.syncProgress(.seek) }
        await hold.untilHolding()
        MusicAccountSwitch.noteAudiobookshelfSwitch()
        // The next account's own place.
        ListeningStore.clearBackup(Self.id)
        ListeningStore.record(Self.id, position: 3, duration: 60, atMs: RestoreAsksFirstTests.ago(5))
        hold.release()
        await round.value
        #expect(hold.position == 20, "the precondition: the write landed")
        #expect(ListeningStore.flushed(Self.id) == nil, "the sent place of the user before begins the next one's book")
        #expect(ListeningStore.backup(Self.id)?.first == 3, "the next user's place is gone")
        await Self.clean()
    }

    @Test("the place of a server's episode that lands after the account was replaced stays out of the next one's stock; without a change it is kept",
          .heldTrack, .timeLimit(.minutes(1)), arguments: [true, false])
    func aLateEpisodePlaceStaysOut(switches: Bool) async throws {
        let id = "abspod:late:\(UUID().uuidString)"
        let server = HaltStandTests.Server(file: try HeldTrack.address(), position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer {
            model.isPlaying = false
            model.stop()
        }
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        // The place without its engine: nothing here ever plays.
        model.player = nil
        await model.reconcileWithServer()
        model.isPlaying = true
        model.eventSinceLoad = true
        model.currentTime = 20
        server.holdsNextWrite = true
        let round = Task { await model.syncProgress(.seek) }
        await server.untilHolding()
        if switches { MusicAccountSwitch.noteAudiobookshelfSwitch() }
        // What the stock of the one signed in now holds of the episode.
        ListeningStore.store(id, entry: [3, RestoreAsksFirstTests.ago(5), 60], epoch: nil)
        server.release()
        await round.value
        #expect(server.position == 20, "the precondition: the write landed")
        #expect(ListeningStore.backup(id)?.first == (switches ? 3 : 20), "the stock holds \(ListeningStore.backup(id) ?? [])")
        ListeningStore.clearBackup(id)
        ListeningStore.forgetUserDeleted(id)
    }

    @Test("a title that plays while nobody knows who signed in reports nothing, and reports again once it is the same person", .needsAudio,
          arguments: [true, false])
    func thePlayerGoesOnForTheSamePerson(same: Bool) async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        var places: [Double] = []
        let model = try await playing(through: { _, place, _, _ in places.append(place) }, file: file.path)
        let before = MusicAccountSwitch.noteAudiobookshelfSwitch()
        await model.syncProgress(.seek)
        #expect(places.isEmpty, "the title reports with an access nobody knows")
        if same { MusicAccountSwitch.joinAudiobookshelfTurn(before) }
        model.currentTime = 40
        await model.syncProgress(.seek)
        #expect(places == (same ? [40] : []), "the title is cut off for the same person, or reports to another one")
        #expect(SyncQueue.shared.pendingUpdate(itemId: Self.id) == nil)
        await Self.clean()
    }

    enum MusicFamily: CaseIterable, Sendable { case subsonic, jellyfin }

    /// A title of a music server at 30 s, playing, its writes going to the
    /// server with the access that holds when the player ends, as the app's
    /// one provider has it: the next account's.
    private struct MusicTitle {
        let id: String
        let address: String
        let model: PlayerViewModel
        let server: LoopbackServer
        let writes: @MainActor () -> Int
        let stop: () -> Void
    }

    /// The server's stored account, as the form stores it.
    private func store(_ family: MusicFamily, address: String, user: String) {
        switch family {
        case .subsonic:
            AppStorageKeys.subsonicServerURLValue = address
            AppStorageKeys.subsonicUsernameValue = user
        case .jellyfin:
            AppStorageKeys.jellyfinServerURLValue = address
            AppStorageKeys.jellyfinUsernameValue = user
        }
    }

    /// The switch to another user at the server, up to where the form
    /// stores the new user.
    private func switchUser(_ family: MusicFamily, at address: String, to user: String, player: PlayerCoordinator) -> Bool {
        let switched = switch family {
        case .subsonic: SubsonicProvider.forgetAccessOnSwitch(to: address, user: user, player: player)
        case .jellyfin: JellyfinProvider.forgetAccessOnSwitch(to: address, user: user, player: player)
        }
        store(family, address: address, user: user)
        return switched
    }

    private func musicTitle(_ family: MusicFamily) async throws -> MusicTitle {
        func playing(_ id: String, _ provider: any AudioProvider) -> PlayerViewModel {
            let model = PlayerViewModel(provider: provider, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
            model.item = LibraryItemDetail(id: id, media: LibraryItemMedia(metadata: nil, duration: 400, chapters: nil, tracks: nil),
                                           userMediaProgress: nil)
            model.duration = 400
            model.startSourceResolved = true
            model.isPlaying = true
            model.currentTime = 30
            return model
        }
        switch family {
        case .subsonic:
            let id = "sub:album:left-\(UUID().uuidString)"
            let stand = try await SubsonicStand.start(["getAlbum": #""album": {"id": "left", "name": "Album", "song": [{"id": "s1", "title": "One", "duration": 400}]}"#])
            _ = try await stand.provider.fetchItemDetail(itemId: id)
            return MusicTitle(id: id, address: stand.server.url().absoluteString, model: playing(id, stand.provider), server: stand.server,
                              writes: { stand.asked("createBookmark").count + stand.asked("scrobble").count }, stop: { stand.stop() })
        case .jellyfin:
            let id = "jf:book:left-\(UUID().uuidString)"
            let stand = try await JellyfinStand.start()
            return MusicTitle(id: id, address: stand.server.url().absoluteString, model: playing(id, stand.provider), server: stand.server,
                              writes: { stand.written().count }, stop: { stand.stop() })
        }
    }

    @Test("another user or another music server: the title that ends with the switch is not written with the next access and waits in no queue",
          .ownWidgetFiles, arguments: MusicFamily.allCases, [true, false])
    func aMusicSwitchWritesNothing(_ family: MusicFamily, sameServer: Bool) async throws {
        let title = try await musicTitle(family)
        defer { title.stop() }
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        coordinator._testAdopt(title.model)
        let next = sameServer ? title.address : "https://other-\(UUID().uuidString.lowercased()).example"
        let user = sameServer ? "ben" : "anna"
        switch family {
        case .subsonic:
            AppStorageKeys.subsonicServerURLValue = title.address
            AppStorageKeys.subsonicUsernameValue = "anna"
            #expect(SubsonicProvider.forgetAccessOnSwitch(to: next, user: user, player: coordinator), "the precondition: a switch")
        case .jellyfin:
            AppStorageKeys.jellyfinServerURLValue = title.address
            AppStorageKeys.jellyfinUsernameValue = "anna"
            #expect(JellyfinProvider.forgetAccessOnSwitch(to: next, user: user, player: coordinator), "the precondition: a switch")
        }
        await eventually("the player ends with the switch") { coordinator.viewModel == nil }
        try await TaskWait.required(title.model.stopRound, "the stop's round")
        #expect(title.writes() == 0, "the stand of the account before went out with the next access")
        #expect(SyncQueue.shared.pendingUpdate(itemId: title.id) == nil, "it waits to go out with the next access")
    }

    @Test("a tick between the new sign-in and the rest of the switch writes nothing with it", .ownWidgetFiles, arguments: MusicFamily.allCases)
    func aTickDuringTheSwitchWritesNothing(_ family: MusicFamily) async throws {
        let title = try await musicTitle(family)
        defer { title.stop() }
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        coordinator._testAdopt(title.model)
        store(family, address: title.address, user: "hoerer")
        try #require(switchUser(family, at: title.address, to: "ben", player: coordinator), "the precondition: a switch")
        await title.model.syncProgress(.seek)
        #expect(title.writes() == 0, "the stand of the account before went out with the next access")
        await eventually("the switch is through") { SyncQueue.shared.heldServers.isEmpty }
        #expect(SyncQueue.shared.pendingUpdate(itemId: title.id) == nil)
    }

    /// The server has the write and gives no answer until the switch is
    /// through: the forget of the queue is over when the failure comes.
    @Test("a write under way at the switch that fails after it waits in no queue", .ownWidgetFiles, arguments: MusicFamily.allCases)
    func aLateFailureIsNotQueued(_ family: MusicFamily) async throws {
        let title = try await musicTitle(family)
        defer { title.stop() }
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        coordinator._testAdopt(title.model)
        store(family, address: title.address, user: "hoerer")
        let gate = DispatchSemaphore(value: 0)
        title.server.reply { _ in
            gate.wait()
            gate.signal()
            return .answer(.status(403))
        }
        let round = Task { await title.model.syncProgress(.seek) }
        await eventually("the write is on its way") { title.writes() > 0 }
        let switched = switchUser(family, at: title.address, to: "ben", player: coordinator)
        await eventually("the switch is through") { SyncQueue.shared.heldServers.isEmpty }
        gate.signal()
        await round.value
        #expect(switched, "the precondition: a switch")
        #expect(SyncQueue.shared.pendingUpdate(itemId: title.id) == nil, "the stand waits to go out with the next access")
    }

    /// The next user signed in at the server and the provider took the access.
    private func signIn(_ family: MusicFamily, at address: String, as user: String, _ provider: any AudioProvider) -> Bool {
        store(family, address: address, user: user)
        AppStorageKeys.musicTabEnabledValue = true
        switch family {
        case .subsonic:
            AppStorageKeys.subsonicEnabledValue = true
            guard AppStorageKeys.setSubsonicPassword("password-of-\(user)"), let provider = provider as? SubsonicProvider else { return false }
            provider.reloadConfig()
            return provider.isAvailable
        case .jellyfin:
            AppStorageKeys.jellyfinEnabledValue = true
            AppStorageKeys.jellyfinUserIdValue = "\(user)-id"
            guard AppStorageKeys.setJellyfinToken("token-of-\(user)"), let provider = provider as? JellyfinProvider else { return false }
            provider.reloadConfig()
            return provider.isAvailable
        }
    }

    /// The seconds of every write of a stand that reached the server, with
    /// the user whose access it carried.
    private func stands(_ family: MusicFamily, at server: LoopbackServer) -> [(user: String, seconds: Double)] {
        server.requests.compactMap { request in
            switch family {
            case .subsonic:
                guard SubsonicStand.endpoint(request) == "createBookmark", let user = request.query("u"),
                      let position = request.query("position").flatMap(Double.init) else { return nil }
                return (user, position / 1000)
            case .jellyfin:
                guard request.method == "POST", request.path.hasSuffix("/UserData"),
                      let ticks = ((try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any])?["PlaybackPositionTicks"] as? Double
                else { return nil }
                return (request.header("Authorization")?.contains("token-of-ben") == true ? "ben" : "hoerer", ticks / 10_000_000)
            }
        }
    }

    /// The title loaded under the user of its stand, at 30 s, and the write
    /// of that place on its way: the server answers when the gate opens. Its
    /// answer to a question knows the title for both servers, since the next
    /// client asks again.
    private func writingHeld(_ family: MusicFamily, _ title: MusicTitle) async throws -> (DispatchSemaphore, Task<Void, Never>) {
        store(family, address: title.address, user: "hoerer")
        let model = title.model
        // It has nothing to play; what the load leaves is set anew.
        await model.load(item: try #require(model.item))
        model.duration = 400
        model.startSourceResolved = true
        model.isPlaying = true
        model.currentTime = 30
        let gate = DispatchSemaphore(value: 0)
        title.server.reply { request in
            gate.wait()
            gate.signal()
            guard request.method == "GET" else { return .answer(.status(204)) }
            return .answer(.json(#"{"subsonic-response": {"status": "ok", "version": "1.16.1", "album": {"id": "left", "name": "Album", "song": [{"id": "s1", "title": "One", "duration": 400}]}}, "Id": "left", "Name": "Book", "Type": "AudioBook", "RunTimeTicks": 4000000000}"#))
        }
        let round = Task { await model.syncProgress(.seek) }
        await eventually("the write is on its way") { title.writes() > 0 }
        return (gate, round)
    }

    /// The person marks the title while a write of it is still under way.
    @Test("a finished mark that waits behind a write is not written once another user signed in, and the door says so",
          .ownWidgetFiles, arguments: MusicFamily.allCases, [true, false])
    func aMarkThatWaitsIsNotWritten(_ family: MusicFamily, byTheDoor: Bool) async throws {
        let title = try await musicTitle(family)
        defer { title.stop() }
        let model = title.model
        let (gate, round) = try await writingHeld(family, title)
        let player = CoordinatorRig.make(provider: MockProvider())
        let entry = LibraryItem(id: title.id, media: nil, addedAt: nil)
        let mark = Task { () -> String? in
            if byTheDoor { return await model.markWithTheBookDoor(entry, coordinator: player, libraryViewModel: nil) }
            await model.toggleFinished()
            return nil
        }
        let switched = switchUser(family, at: title.address, to: "ben", player: player)
        let signedIn = signIn(family, at: title.address, as: "ben", model.provider)
        await eventually("the switch is through") { SyncQueue.shared.heldServers.isEmpty }
        gate.signal()
        await round.value
        let refusal = await mark.value
        #expect(switched && signedIn, "the precondition: another user is signed in")
        let sent = stands(family, at: title.server)
        #expect(!sent.contains { $0.user == "ben" }, "the mark went into the next account: \(sent)")
        #expect(!model.isFinished, "the player shows a mark nobody wrote")
        #expect((refusal != nil) == byTheDoor, "the person hears nothing")
        #expect(SyncQueue.shared.pendingUpdate(itemId: title.id) == nil, "it waits to go out with the next access")
    }

    /// The door asks a 401 a second time after half a second: the stop and
    /// the sign-in land in that time, and the stop's round waits behind it.
    @Test("a book of Audiobookshelf closed before another user signs in sends nothing with the next access; a new sign-in of the same user sends it",
          .needsAudio, arguments: [true, false])
    func aStopThatWaitsAtAudiobookshelf(another: Bool) async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let server = try await RenewalLoopback.start(.rotate)
        defer { server.stop() }
        let client = try client(server, token: "old")
        let model = try await playing(through: client.updateProgress, file: file.path)
        let round = Task { await model.syncProgress(.seek) }
        try #require(await eventually("the write is on its way") { written(server, with: "Bearer old") == 1 })
        model.currentTime = 40
        model.stop(caller: "the title is closed")
        if another { MusicAccountSwitch.noteAudiobookshelfSwitch() }
        client.updateToken("new")
        client.updateRenewal("r9")
        await round.value
        #expect((written(server, with: "Bearer new") == 0) == another, "\(server.requests)")
        if another { #expect(SyncQueue.shared.pendingUpdate(itemId: Self.id) == nil, "the stand waits for the next account") }
        await Self.clean()
    }

    /// The coordinator holds the title no longer, so nobody tells its player
    /// of the switch, and the round of its stop waits behind a write that is
    /// still under way. A switch at the other music server is none of its.
    @Test("a title closed before the switch, whose last stand still waits behind a write, sends it only when its own account stayed",
          .ownWidgetFiles, arguments: MusicFamily.allCases, [true, false])
    func aStopThatWaitsIsNotWritten(_ family: MusicFamily, itsOwn: Bool) async throws {
        let title = try await musicTitle(family)
        defer { title.stop() }
        let other: MusicFamily = family == .subsonic ? .jellyfin : .subsonic
        store(other, address: "https://other.example", user: "hoerer")
        let model = title.model
        let (gate, round) = try await writingHeld(family, title)
        model.currentTime = 40
        model.stop(caller: "the title is closed")
        let player = CoordinatorRig.make(provider: MockProvider())
        let switched = switchUser(itsOwn ? family : other, at: itsOwn ? title.address : "https://other.example", to: "ben", player: player)
        let signedIn = !itsOwn || signIn(family, at: title.address, as: "ben", model.provider)
        await eventually("the switch is through") { SyncQueue.shared.heldServers.isEmpty }
        gate.signal()
        await round.value
        #expect(switched && signedIn, "the precondition: another user is signed in")
        let sent = stands(family, at: title.server)
        #expect(sent.contains { $0.user == "hoerer" && $0.seconds == 30 }, "the precondition: the first write went out: \(sent)")
        #expect(!sent.contains { $0.user == "ben" }, "the stand went into the next account: \(sent)")
        #expect(sent.contains { $0.seconds == 40 } == !itsOwn, "\(sent)")
        #expect(SyncQueue.shared.pendingUpdate(itemId: title.id) == nil, "it waits to go out with the next access")
    }

    /// The book of several files is looked up first. Meanwhile another user
    /// signs in at the server and the provider takes the new access.
    @Test("a write begun under one user ends with that user's access, also when another signs in while it waits")
    func aWriteKeepsItsAccess() async throws {
        let part = #"{"Id":"a","Name":"Part","Type":"AudioBook","ParentId":"folder","Album":"Book","IndexNumber":1,"RunTimeTicks":1000000000}"#
        let gate = DispatchSemaphore(value: 0)
        let stand = try await JellyfinStand.start()
        defer { stand.stop() }
        stand.server.reply { request in
            guard request.method == "GET" else { return .answer(.status(204)) }
            guard request.path.hasSuffix("/Items/folder") else { return .answer(.json(#"{"Items":[\#(part)],"TotalRecordCount":1}"#)) }
            gate.wait()
            gate.signal()
            return .answer(.json(#"{"Id":"folder","Name":"Book","Type":"Folder"}"#))
        }
        let itemId = "jf:book:" + JellyfinBookFold.foldedRawId(parentId: "folder", album: "Book")
        let write = Task { try await stand.provider.updateProgress(itemId: itemId, currentTime: 30, duration: 100, isFinished: false) }
        await eventually("the book is looked up") { !stand.server.requests.isEmpty }
        store(.jellyfin, address: stand.server.url().absoluteString, user: "ben")
        AppStorageKeys.jellyfinEnabledValue = true
        AppStorageKeys.musicTabEnabledValue = true
        AppStorageKeys.jellyfinUserIdValue = "ben-id"
        let kept = AppStorageKeys.setJellyfinToken("token-of-ben")
        stand.provider.reloadConfig()
        gate.signal()
        try await write.value
        #expect(kept && stand.provider.isAvailable, "the precondition: the provider holds the new access")
        let sent = stand.server.requests.filter { $0.method == "POST" }
        #expect(sent.map(\.path) == ["/UserItems/a/UserData"])
        #expect(sent.allSatisfy { $0.header("Authorization")?.contains("Token=\"token-1\"") == true && $0.query("userId") == "u" },
                "the stand of the user before went into the new account")
    }

    /// Another user signs in at the Subsonic server, and the provider takes
    /// the new access.
    private func signIn(_ user: String, at stand: SubsonicStand) throws {
        store(.subsonic, address: stand.server.url().absoluteString, user: user)
        AppStorageKeys.subsonicEnabledValue = true
        AppStorageKeys.musicTabEnabledValue = true
        try #require(AppStorageKeys.setSubsonicPassword("word-of-\(user)"))
        stand.provider.reloadConfig()
        try #require(stand.provider.isAvailable, "the precondition: the provider holds the new access")
    }

    private static let list = "sub:album:al-1"
    nonisolated private static let album = #""album": {"id": "al-1", "name": "Album", "song": [{"id": "s1", "title": "One", "duration": 100}, {"id": "s2", "title": "Two", "duration": 100}]}"#

    /// The bookmarks do not read for the user before, so nothing may be
    /// written for them. While the play count is on its way another user
    /// signs in, whose bookmarks do read.
    @Test("a write whose bookmarks never read is not let through by the bookmarks of the next user")
    func theNextUsersBookmarksAnswerForNobodyElse() async throws {
        let stand = try await SubsonicStand.start()
        defer { stand.stop() }
        let gate = DispatchSemaphore(value: 0)
        stand.server.reply { request in
            func ok(_ inner: String = "") -> LoopbackServer.Reply {
                .answer(.json(#"{"subsonic-response": {"status": "ok", "version": "1.16.1"\#(inner)}}"#))
            }
            switch SubsonicStand.endpoint(request) {
            case "getAlbum": return ok(", " + Self.album)
            case "getBookmarks": return request.query("u") == "hoerer" ? .answer(.status(403)) : ok()
            case "scrobble":
                gate.wait()
                gate.signal()
                return ok()
            default: return ok()
            }
        }
        _ = try await stand.provider.fetchItemDetail(itemId: Self.list)
        // What the write reports is not asked here, only what it sends.
        let write = Task { try? await stand.provider.updateProgress(itemId: Self.list, currentTime: 60, duration: 200, isFinished: false) }
        await eventually("the play count is on its way") { !stand.asked("scrobble").isEmpty }
        try signIn("ben", at: stand)
        gate.signal()
        await write.value
        #expect(stand.asked("createBookmark").isEmpty, "a stand this device never read was written over")
    }

    @Test("the first write of the next user removes no bookmark for a song of the one before")
    func theNextUserKeepsTheirBookmark() async throws {
        let stand = try await SubsonicStand.start(["getAlbum": Self.album])
        defer { stand.stop() }
        try await stand.provider.updateProgress(itemId: Self.list, currentTime: 60, duration: 200, isFinished: false)
        try signIn("ben", at: stand)
        try await stand.provider.updateProgress(itemId: Self.list, currentTime: 160, duration: 200, isFinished: false)
        #expect(stand.asked("createBookmark").map { $0.query("u") } == ["hoerer", "ben"], "the precondition: both wrote")
        #expect(stand.asked("deleteBookmark").isEmpty, "a bookmark of the next user went")
    }

    @Test("a music title that stops without a switch is written as before", .ownWidgetFiles, arguments: MusicFamily.allCases)
    func aMusicStopWrites(_ family: MusicFamily) async throws {
        let title = try await musicTitle(family)
        defer { title.stop() }
        title.model.stop(caller: "a stop without a switch")
        try await TaskWait.required(title.model.stopRound, "the stop's round")
        #expect(title.writes() > 0, "the stop wrote nothing")
        await SyncQueue.shared.remove(itemId: title.id, ifStill: SyncQueue.shared.pendingUpdate(itemId: title.id))
    }

    @Test("a sign-out alone keeps the stop's stand in the queue as before", .needsAudio)
    func theStopOfASignOutQueues() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let server = try await RenewalLoopback.start(.rotate)
        defer { server.stop() }
        let client = try client(server, token: "old")
        client.clearToken()
        let model = try await playing(through: client.updateProgress, file: file.path)
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        coordinator._testAdopt(model)
        coordinator.endPlayback(ownedBy: { $0 == Self.id })
        try await TaskWait.required(model.stopRound, "the stop's round")
        #expect(SyncQueue.shared.pendingUpdate(itemId: Self.id)?.currentTime == 20)
        await Self.clean()
    }

    nonisolated static let ordinary: [any Error & Sendable] = [CancellationError(), URLError(.notConnectedToInternet), URLError(.cancelled),
                                                               APIError.http(500, ""), APIError.accessNotRenewed]

    @Test("every failure of the sign-in that holds queues the stand as before, an ordinary cancellation too", .needsAudio, arguments: 0..<5)
    func anOrdinaryFailureQueues(_ index: Int) async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let failure = Self.ordinary[index]
        let model = try await playing(through: { _, _, _, _ in throw failure }, file: file.path)
        await model.syncProgress(.seek)
        #expect(SyncQueue.shared.pendingUpdate(itemId: Self.id)?.currentTime == 20, "\(failure)")
        await Self.clean()
    }

    @Test("a finished mark refused after a switch is said to the person and waits in no queue", .heldTrack, .needsAudio)
    func aMarkIsNotQueued() async throws {
        await Self.clean()
        let source = HaltStandTests.Server(file: try HeldTrack.address(), position: 5)
        source.write = { _, _, _, _ in throw SignInLeft() }
        let entry = LibraryEntry(item: LibraryItem(id: Self.id, media: nil, addedAt: nil), progress: nil)
        let outcome = await BookFinishMark.apply(entry, target: true, progress: nil, provider: source,
                                                 coordinator: CoordinatorRig.make(provider: source), libraryViewModel: nil)
        #expect(outcome.step == .refuse && outcome.reason?.isEmpty == false, "\(outcome)")
        #expect(SyncQueue.shared.pendingUpdate(itemId: Self.id) == nil)
        await Self.clean()
    }

    @Test("Fence: the sheet names a bookmark and a deletion for their account before the request goes out", .needsTheSources)
    func theSheetNamesBeforeTheRequest() throws {
        let sheet = try FetchAnswerTests.squeezedSource("Sources/Views/BookmarksSheet.swift")
        for (name, request, kept) in [("queue.named(.create(", ".createBookmark(", "queue.enqueue(made, after: error)"),
                                      ("queue.named(.delete(", ".deleteBookmark(", "queue.enqueue(gone, after: error)")] {
            let named = try #require(sheet.range(of: name), "\(name) is asked nowhere")
            let sent = try #require(sheet.range(of: request), "the precondition: the sheet sends it")
            #expect(named.lowerBound < sent.lowerBound && sheet[sent.upperBound...].contains(kept), "the account is read after the wait: \(name)")
        }
    }

    @Test("Fence: a row of deleted bookmarks ends when the account of its book is replaced", .needsTheSources)
    func theRowOfDeletesAsks() throws {
        let sheet = try FetchAnswerTests.squeezedSource("Sources/Views/BookmarksSheet.swift")
        #expect(sheet.contains("for bookmark in toDelete { guard !viewModel.isOfAnotherAccount else { break }"),
                "the rest of the row goes to the next account")
    }
}
}
#endif
