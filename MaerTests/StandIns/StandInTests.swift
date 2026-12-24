// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
import Foundation
import Security
import Testing
@testable import Maer

/// The shared stand-ins behave as what they stand for.
@Suite nonisolated struct StandInTests {
    /// One request in a session of its own, without a cache or cookies.
    private func ask(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        return (data, try #require(response as? HTTPURLResponse))
    }

    @Test("the server reads a request whole and answers what the test said")
    func theServerAnswers() async throws {
        let server = try await LoopbackServer.start { request in
            request.path == "/login" ? .answer(.json(#"{"ok": true}"#, status: 201)) : .answer(.status(404))
        }
        defer { server.stop() }
        var request = URLRequest(url: server.url("/login?user=a%20b"))
        request.httpMethod = "POST"
        request.httpBody = Data(repeating: 0x61, count: 200_000)
        request.setValue("Bearer t", forHTTPHeaderField: "Authorization")
        let (data, response) = try await ask(request)
        #expect(response.statusCode == 201 && String(decoding: data, as: UTF8.self) == #"{"ok": true}"#)
        #expect(try await ask(URLRequest(url: server.url("/other"))).1.statusCode == 404)
        let seen = try #require(server.requests.first)
        #expect(server.requests.count == 2 && seen.method == "POST" && seen.query("user") == "a b")
        #expect(seen.body.count == 200_000 && seen.values("authorization") == ["Bearer t"])
    }

    @Test("a file answers a range with that part, one behind its end with 416, and a paced one arrives whole")
    func theServerSendsFiles() async throws {
        let file = Data((0..<1_000).map { UInt8($0 % 251) })
        let server = try await LoopbackServer.start { request in
            var answer = LoopbackServer.Answer.file(file, type: "audio/wav")
            if request.path == "/paced" { answer.pace = (bytes: 300, every: .milliseconds(1)) }
            return .answer(answer)
        }
        defer { server.stop() }
        for (range, status, expected) in [("bytes=10-19", 206, file[10..<20]), ("bytes=990-", 206, file[990...]),
                                          ("bytes=-5", 206, file[995...]), ("bytes=2000-", 416, Data())] {
            var request = URLRequest(url: server.url("/file"))
            request.setValue(range, forHTTPHeaderField: "Range")
            let (data, response) = try await ask(request)
            #expect(response.statusCode == status && data == Data(expected), "\(range)")
        }
        #expect(try await ask(URLRequest(url: server.url("/paced"))).0 == file)
    }

    @Test("a server that breaks off, hangs up or stays silent gives the client no answer")
    func theServerFails() async throws {
        let server = try await LoopbackServer.start { request in
            switch request.path {
            case "/breaks":
                var answer = LoopbackServer.Answer(body: Data(repeating: 1, count: 1_000))
                answer.breaksAfter = 100
                return .answer(answer)
            case "/hangs-up": return .hangUp
            default: return .silence
            }
        }
        defer { server.stop() }
        await #expect(throws: URLError.self) { try await ask(URLRequest(url: server.url("/breaks"))) }
        await #expect(throws: URLError.self) { try await ask(URLRequest(url: server.url("/hangs-up"))) }
        let silent = Task { try await ask(URLRequest(url: server.url("/silent"))) }
        await eventually("the silent request arrived") { server.requests.contains { $0.path == "/silent" } }
        // A client may ask again by itself after a lost connection.
        server.reply { _ in .hangUp }
        server.dropConnections()
        await #expect(throws: (any Error).self) { try await silent.value }
    }

    /// The failure of the dead track is the clock: once it is told, the held
    /// one had its time to fail as well.
    @Test("the held track says nothing, paused or playing, while the dead one has said its failure", .heldTrack, .ownStores)
    @MainActor
    func theHeldTrackIsSilent() async throws {
        var models: [PlayerViewModel] = []
        defer { for model in models { model.stop() } }
        func player(_ address: String) async throws -> PlayerViewModel {
            let server = CutOffServer(file: address, position: 5)
            let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
            models.append(model)
            await model.load(item: try await server.fetchItemDetail(itemId: "held-\(UUID().uuidString)"))
            return model
        }
        let paused = try await player(HeldTrack.address()), playing = try await player(HeldTrack.address())
        let dead = try await player(DeadTrack.file)
        playing.play()
        dead.sourceHint = nil
        dead.play()
        await eventually("the dead track says its failure") { dead.sourceHint?.kind == .loadFailed }
        for model in [paused, playing] {
            #expect(model.player?.currentItem?.status == .unknown, "the held track answered")
            #expect(model.failedBeforeProgressId == nil && model.currentTime == 5)
        }
        #expect(playing.isPlaying && !paused.isPlaying)
    }

    /// The process loads only so many addresses at a time. Were the requests
    /// to outlive their cases, one of the next tracks would not be asked any
    /// more, or the missing file at the end would say nothing.
    @Test("thirty held tracks, each gone with its case, say nothing until then and leave the next load free", .ownStores)
    @MainActor
    func theHeldTrackEndsWithItsCase() async throws {
        func player(_ address: String) -> (PlayerViewModel, CutOffServer) {
            let server = CutOffServer(file: address, position: 5)
            return (PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make()), server)
        }
        for round in 1...30 {
            try await HeldTrack.withOwnHost {
                let host = try #require(HeldTrack.host)
                let (model, server) = player(try HeldTrack.address())
                defer { model.stop() }
                await model.load(item: try await server.fetchItemDetail(itemId: "held-\(UUID().uuidString)"))
                try #require(await eventually("track \(round) is asked at its host") { !host.requests.isEmpty })
                #expect(model.player?.currentItem?.status == .unknown && model.sourceHint?.kind != .loadFailed,
                        "track \(round) said a failure before its case ended")
            }
        }
        let (dead, server) = player(DeadTrack.file)
        defer { dead.stop() }
        await dead.load(item: try await server.fetchItemDetail(itemId: "dead-\(UUID().uuidString)"))
        // The file may have failed in the load already; the hint has to
        // come from this start.
        dead.sourceHint = nil
        dead.play()
        await eventually("the next load says its failure") { dead.sourceHint?.kind == .loadFailed }
    }

    /// The player asks its host a moment after the load. A case that is over
    /// before that leaves an opening behind which no one ends, and past some
    /// thirty of them the process loads nothing for minutes, no local file either.
    @Test("forty held tracks whose cases end before the player has asked leave the next load free", .ownStores)
    @MainActor
    func theHeldTrackEndsUnasked() async throws {
        func player(_ address: String) -> (PlayerViewModel, CutOffServer) {
            let server = CutOffServer(file: address, position: 5)
            return (PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make()), server)
        }
        for _ in 1...40 {
            try await HeldTrack.withOwnHost {
                let (model, server) = player(try HeldTrack.address())
                defer { model.stop() }
                await model.load(item: try await server.fetchItemDetail(itemId: "held-\(UUID().uuidString)"))
            }
        }
        let (dead, server) = player(DeadTrack.file)
        defer { dead.stop() }
        await dead.load(item: try await server.fetchItemDetail(itemId: "dead-\(UUID().uuidString)"))
        dead.sourceHint = nil
        dead.play()
        await eventually("the next load says its failure") { dead.sourceHint?.kind == .loadFailed }
    }

    @Test("a held track outside a case with its host is an error that names the trait")
    func theHeldTrackNeedsItsHost() {
        #expect(throws: HeldTrack.NoHost.self) { try HeldTrack.address() }
        #expect("\(HeldTrack.NoHost())".contains(".heldTrack"))
    }

    @Test("a request taken in silence counts as unanswered until its client gives up")
    func aClientThatGivesUp() async throws {
        let server = try await LoopbackServer.start { _ in .silence }
        defer { server.stop() }
        let silent = Task { try await ask(URLRequest(url: server.url("/silent"))) }
        await eventually("the request is held") { server.unanswered.map(\.path) == ["/silent"] }
        silent.cancel()
        await eventually("the client that gave up is let go") { server.unanswered.isEmpty }
        await #expect(throws: (any Error).self) { try await silent.value }
    }

    @Test("the clock stands until the test moves it, and its three forms agree")
    func theClock() {
        let clock = HandClock(Date(timeIntervalSince1970: 1_000))
        let (date, seconds, milliseconds) = (clock.date, clock.seconds, clock.milliseconds)
        #expect(date() == clock.now && seconds() == 1_000)
        clock.advance(2.5)
        #expect(date() == Date(timeIntervalSince1970: 1_002.5) && seconds() == 1_002.5 && milliseconds() == 1_002_500)
    }

    @Test("own settings start empty, outlive their object and are gone after remove")
    func theSettings() {
        let own = OwnDefaults(["a": 1])
        let other = OwnDefaults()
        defer { other.remove() }
        #expect(own.reopened.integer(forKey: "a") == 1)
        #expect(other.defaults.object(forKey: "a") == nil && UserDefaults.standard.object(forKey: "a") == nil)
        own.remove()
        #expect(own.reopened.object(forKey: "a") == nil)
    }

    @Test("a folder of its own holds files and is gone after remove")
    func theFolder() throws {
        let own = try OwnFolder()
        let file = try own.write(Data("x".utf8), to: "inner/a.txt")
        #expect(try Data(contentsOf: file) == Data("x".utf8))
        own.remove()
        #expect(!FileManager.default.fileExists(atPath: own.url.path))
    }

    @Test("the keychain says missing, unreadable and undecodable apart, and a refused write changes nothing")
    func theKeychain() {
        let keychain = MemoryKeychain(["a": "1"])
        #expect(keychain.read("a") == .value(Secret("1")) && keychain.read("b") == .missing)
        keychain.lock()
        #expect(keychain.read("a") == .unreadable && keychain.read("b") == .unreadable && keychain.list() == nil)
        #expect(!keychain.save("2", "a"))
        keychain.lock(false)
        keychain.refuseWrites()
        #expect(!keychain.save("2", "a") && keychain.items == ["a": "1"])
        keychain.refuseWrites(false)
        keychain.spoil("a")
        #expect(keychain.read("a") == .undecodable)
        #expect(keychain.save("3", "a") && keychain.read("a") == .value(Secret("3")))
        keychain.delete("a")
        #expect(keychain.read("a") == .missing)
    }

    @Test("a wait ends when its condition holds, and past its limit it is an issue")
    func theWait() async {
        let clock = HandClock()
        let held = await eventually("the clock moved") {
            clock.advance(1)
            return clock.now.timeIntervalSince1970 > 1_800_000_003
        }
        #expect(held)
        await withKnownIssue { _ = await eventually("never", within: .milliseconds(20)) { false } }
    }

    // MARK: The stores of one test

    @Test("the keychain and the settings of a case are its own: what it writes the app's do not hold", .ownStores)
    func theStoresAreTheCasesOwn() throws {
        let key = "own-stores-\(UUID().uuidString)"
        let own = try #require(OwnStores.current)
        #expect(KeychainStore.save("t", forKey: key) && KeychainStore.load(forKey: key) == "t")
        #expect(own.keychain.accounts == [key], "the write did not reach the case's keychain: \(own.keychain.accounts)")
        AppStorageKeys.set("v", for: key)
        KnownServers.remember("https://own.example", service: .audiobookshelf, now: 1)
        #expect(own.reopened.string(forKey: key) == "v" && KnownServers.all(defaults: own.defaults).count == 1)
        // The app's own: asked past the case's stores.
        OwnSettings.$store.withValue(nil) {
            #expect(AppStorageKeys.string(key) == nil, "the case wrote into the app's settings")
        }
        KeychainCalls.$own.withValue(nil) {
            #expect(KeychainStore.read(forKey: key) != .value("t"), "the case wrote into the app's keychain")
        }
    }

    @Test("each case and each argument begins with empty stores", .ownStores, arguments: 1...3)
    func everyArgumentBeginsEmpty(_ round: Int) throws {
        #expect(AppStorageKeys.string("own-stores-round") == nil && KeychainStore.load(forKey: "own-stores-round") == nil,
                "round \(round) found what another left")
        AppStorageKeys.set("\(round)", for: "own-stores-round")
        #expect(KeychainStore.save("\(round)", forKey: "own-stores-round"))
    }

    @Test("two devices are two stores, and a task a case starts keeps the case's")
    func twoDevicesTwoStores() async {
        let phone = OwnStores(), tablet = OwnStores()
        defer { phone.remove(); tablet.remove() }
        await phone.run {
            KeychainStore.save("phone", forKey: "device")
            await Task { AppStorageKeys.set("phone", for: "device") }.value
        }
        await tablet.run { #expect(KeychainStore.load(forKey: "device") == nil && AppStorageKeys.string("device") == nil) }
        await phone.run { #expect(KeychainStore.load(forKey: "device") == "phone" && AppStorageKeys.string("device") == "phone") }
    }

    @Test("the keychain of a case answers as the system's: two worlds, the twin, the lock, a refused write, bytes that are no text", .ownStores)
    func theKeychainAnswersAsTheSystem() throws {
        let keychain = try #require(OwnStores.current).keychain
        #expect(KeychainStore.read(forKey: "a") == .missing && KeychainStore.values(withPrefix: "") == [:])
        KeychainStore.save("first", forKey: "a", synchronizable: true)
        #expect(keychain.worlds(of: "a") == [true] && KeychainStore.made(withPrefix: "a")?["a"]?.map(\.synchronizable) == [true])
        KeychainStore.save("second", forKey: "a")
        #expect(keychain.worlds(of: "a") == [false] && KeychainStore.load(forKey: "a") == "second", "the twin of the other world stands")
        KeychainStore.save("third", forKey: "a")
        #expect(KeychainStore.values(withPrefix: "a") == ["a": "third"], "a second write of the same place was not an update")

        keychain.refuseWrites(errSecNotAvailable)
        #expect(!KeychainStore.save("fourth", forKey: "a") && KeychainStore.failedStatus(forKey: "a") == errSecNotAvailable)
        keychain.refuseWrites(errSecSuccess)
        #expect(KeychainStore.load(forKey: "a") == "third")

        keychain.lock()
        #expect(KeychainStore.read(forKey: "a") == .unreadable && KeychainStore.values(withPrefix: "") == nil && !KeychainStore.save("x", forKey: "a"))
        keychain.lock(false)
        keychain.spoil("b")
        #expect(KeychainStore.read(forKey: "b") == .undecodable && KeychainStore.values(withPrefix: "") == nil)

        keychain.keepDespiteDelete("a")
        KeychainStore.delete(forKey: "a")
        #expect(KeychainStore.load(forKey: "a") == "third")
        KeychainStore.delete(forKey: "b")
        #expect(keychain.accounts == ["a"])
    }

    // MARK: The server in memory and the key-value store

    private static func book(_ id: String) -> LibraryItem { LibraryItem(id: id, media: nil, addedAt: nil) }

    @Test("the server hands its list out in pages, keeps a stand it is sent and refuses what it is told to")
    @MainActor
    func theServerInMemory() async throws {
        let server = MockProvider()
        server.items = (0..<120).map { Self.book("b\($0)") }
        let pages = try await [server.fetchLibraryItemsPage(libraryId: "any", limit: 50, page: 0),
                               server.fetchLibraryItemsPage(libraryId: "any", limit: 50, page: 2),
                               server.fetchLibraryItemsPage(libraryId: "any", limit: 50, page: 3)]
        #expect(pages.map(\.items.count) == [50, 20, 0] && pages.map(\.total) == [120, 120, 120])
        #expect(pages[1].items.first?.id == "b100")

        server.now = { 7000 }
        try await server.updateProgress(itemId: "b1", currentTime: 30, duration: 120, isFinished: false)
        #expect(try await server.fetchAllProgress()["b1"] == BookProgress(fraction: 0.25, isFinished: false, lastUpdate: 7000, currentTime: 30))
        server.failWrites = true
        await #expect(throws: APIError.self) { try await server.updateProgress(itemId: "b1", currentTime: 60, duration: 120, isFinished: false) }
        #expect(server.progress["b1"]?.currentTime == 30 && server.writes.map(\.currentTime) == [30, 60], "a refused stand was kept")

        await #expect(throws: (any Error).self) { try await server.fetchItemDetail(itemId: "b1") }
        server.details["b1"] = LibraryItemDetail(id: "b1", media: LibraryItemMedia(metadata: nil, duration: 120, chapters: nil, tracks: nil),
                                                 userMediaProgress: nil)
        #expect(try await server.fetchItemDetail(itemId: "b1").userMediaProgress?.currentTime == 30)

        server.itemsByLibrary = ["one": [Self.book("x")]]
        #expect(try await server.fetchLibraryItems(libraryId: "one").map(\.id) == ["x"])
        await #expect(throws: APIError.self) { try await server.fetchLibraryItems(libraryId: "any") }
        server.unknownAccess = true
        #expect(try await server.fetchLibraries().map(\.id) == ["one"], "it still answers, so a question is seen")
        server.refusesWithoutAccess = true
        await #expect(throws: APIError.self) { try await server.fetchLibraries() }
        #expect(server.asked.suffix(2) == ["libraries", "libraries"], "a refused question is not in the list")
    }

    @Test("the key-value store: one store is one device, a second one sees a write only when it is delivered, and the last whole write stands")
    @MainActor
    func theKeyValueStoreOfAnAccount() {
        let phone = UserChoiceFakeCloud()
        phone.set(["a": 1.5, "b": true], forKey: "k")
        #expect(phone.dictionary(forKey: "k")?["b"] as? Bool == true && phone.storage["k"] != nil)
        let tablet = phone.anotherDevice()
        #expect(tablet.dictionary(forKey: "k")?["a"] as? Double == 1.5, "a new device does not hold the account's state")
        phone.set(["from": "phone"], forKey: "k")
        #expect(tablet.dictionary(forKey: "k")?["from"] == nil, "the write was there before it was delivered")
        tablet.set(["from": "tablet"], forKey: "k")
        #expect(phone.deliver() == ["k"] && tablet.deliver() == [])
        #expect(phone.dictionary(forKey: "k")?["from"] as? String == "tablet")

        tablet.isOnline = false
        tablet.set(["from": "late"], forKey: "k")
        #expect(phone.deliver() == [])
        tablet.isOnline = true
        tablet.deliver()
        #expect(phone.deliver() == ["k"] && phone.dictionary(forKey: "k")?["from"] as? String == "late")
        phone.removeObject(forKey: "k")
        #expect(tablet.deliver() == ["k"] && tablet.dictionary(forKey: "k") == nil)
    }

    @Test("the key-value store takes no value that is no property list, none past its room and no key past its number")
    @MainActor
    func theKeyValueStoreRefuses() {
        struct NoPropertyList {}
        let cloud = UserChoiceFakeCloud()
        cloud.set(NoPropertyList(), forKey: "a")
        cloud.roomBytes = 1000
        cloud.set(Data(count: 2000), forKey: "b")
        cloud.set(1, forKey: "c")
        cloud.mostKeys = 1
        cloud.set(2, forKey: "d")
        #expect(cloud.refused == ["a", "b", "d"] && cloud.storage.keys.sorted() == ["c"])
    }
}
#endif
