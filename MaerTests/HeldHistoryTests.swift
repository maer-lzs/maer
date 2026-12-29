// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
import Testing
@testable import Maer

/// Two people of one Audiobookshelf on one device, with one account of the
/// sync: what the one heard there is on no page of the other, and is back
/// with its own moment once the one who heard it signs in again. Whatever
/// comes from elsewhere is the device's and stays.
extension SignOutSuites {
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles)
struct HeldHistoryTests {
    private typealias SignIn = SyncQueueSignInTests

    /// The history, the log and what is held beside them, on files of their own.
    @MainActor
    private final class Stock {
        let folder: OwnFolder
        let history: ListenHistory
        let log: PodcastListenLog
        let held: HeldHistory

        /// `after`: the same files, as after a restart.
        init(after former: Stock? = nil, account: String? = nil) throws {
            folder = try former?.folder ?? OwnFolder()
            let database = folder.database()
            let history = ListenHistory(database: database, identity: { account })
            let log = PodcastListenLog(database: database, identity: { account })
            (self.history, self.log) = (history, log)
            held = HeldHistory(history: history, log: log, ablage: Ablage(directory: folder.url))
        }

        func hears(_ id: String, _ family: ListenHistory.Family = .book, at ms: Double) {
            history.noteHeard(id: id, family: family, title: "Title \(id)", subtitle: "Name", at: ms)
        }
        func hearsEpisode(_ guid: String, at ms: Double) {
            log.noteIfPlayed(guid: guid, duration: 600, episodeTitle: "Episode \(guid)", showTitle: "Show", feedURL: "",
                             written: [600, ms, 600])
        }

        /// What the pages of the listening history name, with the moments.
        var shown: [String: Double] {
            let rows = (history.history(.book) + history.history(.music)).map { ($0.id, $0.heardAt) }
                + log.history(resolve: { _ in nil }).map { ($0.guid, $0.playedAt) }
            return Dictionary(uniqueKeysWithValues: rows)
        }
        func landed() async {
            await history.awaitPendingWrites()
            await log.awaitPendingWrites()
        }
        /// Every file of the folder, the held document among them.
        var document: URL { folder.file(HeldHistory.documentName) }
    }

    private static let start = 1_700_000_000_000.0
    private static let book = "li_book", episode = "abspod:show:one"
    /// Heard at a source of the device: no person of Audiobookshelf's.
    private static let elsewhere: [(id: String, family: ListenHistory.Family?)] = [
        ("sub:song:1", .music), ("sub:book:1", .book), ("jf:book:1", .book), (FreeCatalog.librivoxPrefix + "7", .book),
        ("local:file", .book), ("rss:feed:episode", nil), ("https://feeds.example/a-guid-without-a-name", nil),
    ]

    /// A device where Anna is signed in and heard something of everything.
    private func annasDevice(_ stock: Stock) async throws -> (server: LoopbackServer, device: SignIn.Device) {
        let server = try await LoopbackServer.start(SignIn.answers(SignIn.anna))
        let device = SignIn.Device(at: server, user: SignIn.anna, heldHistory: stock.held)
        stock.hears(Self.book, at: Self.start)
        stock.hearsEpisode(Self.episode, at: Self.start + 1)
        for (offset, title) in Self.elsewhere.enumerated() {
            let at = Self.start + 10 + Double(offset)
            if let family = title.family { stock.hears(title.id, family, at: at) } else { stock.hearsEpisode(title.id, at: at) }
        }
        await stock.landed()
        try #require(stock.shown.count == Self.elsewhere.count + 2, "the precondition: \(stock.shown)")
        return (server, device)
    }

    private func signsIn(_ user: String?, _ server: LoopbackServer, _ device: SignIn.Device) async throws {
        server.reply(SignIn.answers(user))
        try await device.signIn(at: server)
    }

    @Test("the next person sees nothing the one before heard at Audiobookshelf and everything from elsewhere; the one before finds it again with its moments")
    func whatOnePersonHeardIsTheirs() async throws {
        let search = ABSSignInSwitchTests.Stand(), stock = try Stock()
        defer { search.restore(); stock.folder.remove() }
        let (server, device) = try await annasDevice(stock)
        defer { server.stop() }
        let all = stock.shown

        try await signsIn(SignIn.ben, server, device)
        #expect(Set(stock.shown.keys) == Set(Self.elsewhere.map(\.id)), "Ben sees \(stock.shown.keys.sorted())")
        // Ben hears the same book, and one of his own.
        stock.hears(Self.book, at: Self.start + 5_000)
        stock.hears("li_ben", at: Self.start + 6_000)

        try await signsIn(SignIn.anna, server, device)
        #expect(stock.shown == all, "Anna's own history is not back as it was")
        try await signsIn(SignIn.ben, server, device)
        #expect(stock.shown[Self.book] == Self.start + 5_000 && stock.shown["li_ben"] != nil && stock.shown[Self.episode] == nil,
                "Ben's own history is not back as it was: \(stock.shown)")

        // And from the disk, as after a restart.
        await stock.landed()
        #expect(try Stock(after: stock).shown == stock.shown, "the rows on the disk are of somebody else")
    }

    @Test("a mark taken back stays taken back over a change of the person")
    func aTombstoneComesBackAsOne() async throws {
        let search = ABSSignInSwitchTests.Stand(), stock = try Stock()
        defer { search.restore(); stock.folder.remove() }
        let (server, device) = try await annasDevice(stock)
        defer { server.stop() }
        stock.history.markUnheard(id: Self.book, at: Self.start + 100)
        stock.log.markUnplayed(guid: Self.episode, at: Self.start + 100)
        try await signsIn(SignIn.ben, server, device)
        #expect(stock.history.entries[Self.book] == nil && stock.log.entries[Self.episode] == nil, "rows of the one before stay in the stock")
        try await signsIn(SignIn.anna, server, device)
        #expect(stock.history.entries[Self.book]?.isHeard == false)
        #expect(stock.log.entries[Self.episode]?.isPlayed == false)
    }

    @Test("a sign-in of the same person whose server does not say who they are opens no question, so a later one does not begin at its moment")
    func aKnownPersonOpensNothing() async throws {
        let search = ABSSignInSwitchTests.Stand(), stock = try Stock()
        defer { search.restore(); stock.folder.remove() }
        let (server, device) = try await annasDevice(stock)
        defer { server.stop() }
        try await signsIn(SignIn.anna, server, device)
        // The same access again, and the question who it is fails.
        try await signsIn("", server, device)
        #expect(!AppStorageKeys.bool(AppStorageKeys.absUserUnanswered), "the question is open for somebody who is known")
        #expect(AppStorageKeys.store.object(forKey: AppStorageKeys.absPersonOpenSince) == nil, "a moment is noted, and a later question takes it over")
    }

    /// Two people of the server can share one account of the sync: a place
    /// that names nobody is taken by the other one's device.
    @Test("a sign-in whose server does not say who it is and where nobody was known: the place heard then waits, and gets the name with the answer",
          arguments: [true, false])
    func nobodyKnownKeepsThePlaceHere(first: Bool) async throws {
        let search = ABSSignInSwitchTests.Stand(), stock = try Stock()
        defer { search.restore(); stock.folder.remove() }
        let server = try await LoopbackServer.start(SignIn.answers(""))
        defer { server.stop() }
        let auth: AuthViewModel
        if first {
            // The first sign-in of this device.
            auth = AuthViewModel(saveAddress: { KeychainStore.save($0, forKey: KeychainKey.serverURL) },
                                 syncQueue: SyncQueue(storage: SyncQueueSwitchTests.Storage(), defaults: AppStorageKeys.store),
                                 heldHistory: stock.held)
            auth.serverURLString = server.url().absoluteString
            auth.loginMode = .token
            auth.apiToken = "token-new"
            await auth.connect()
        } else {
            // The access of a build that noted nobody, entered once more.
            let device = SignIn.Device(at: server, user: nil, access: "token-new", heldHistory: stock.held)
            try await device.signIn(at: server)
            auth = device.auth
        }
        try #require(auth.apiClient.token == "token-new", "the precondition: \(auth.errorMessage ?? "-")")
        try #require(AppStorageKeys.string(AppStorageKeys.absSignedInUser) == nil, "the precondition: nobody is known")

        ListeningStore.store(Self.episode, entry: [100, Date().timeIntervalSince1970 * 1000 + 1, 600], epoch: nil)
        let heard = try #require(ListeningStore.backup(Self.episode))
        #expect(StandPerson.waits(heard, of: Self.episode), "a place that names nobody goes out")

        server.reply(SignIn.answers(SignIn.anna))
        await auth.learnUser()
        try #require(AppStorageKeys.string(AppStorageKeys.absSignedInUser) == SignIn.anna, "the precondition: the server answered")
        #expect(ListeningStore.backup(Self.episode).flatMap(StandPerson.number(in:)) == StandPerson.number(ofUser: SignIn.anna),
                "the place never gets the name: \(String(describing: ListeningStore.backup(Self.episode)))")
        #expect(!StandPerson.isOpen(for: Self.episode))
    }

    @Test("one person: the start after the update, with and without the server's answer, and a sign-in again leave every row",
          arguments: [true, false], [SignIn.anna, nil])
    func onePersonLosesNothing(serverAnswers: Bool, noted: String?) async throws {
        let search = ABSSignInSwitchTests.Stand(), stock = try Stock()
        defer { search.restore(); stock.folder.remove() }
        let server = try await LoopbackServer.start(SignIn.answers(serverAnswers ? SignIn.anna : ""))
        defer { server.stop() }
        stock.hears(Self.book, at: Self.start)
        stock.hearsEpisode(Self.episode, at: Self.start + 1)
        await stock.landed()
        let all = stock.shown
        // The build before noted the user, or never asked for them.
        let later = try Stock(after: stock)
        let device = SignIn.Device(at: server, user: noted, heldHistory: later.held)
        later.held.settle()
        #expect(later.shown == all, "the start took rows away")
        await device.auth.learnUser()
        later.held.settle()
        #expect(later.shown == all, "the answer of the server took rows away")
        if serverAnswers { try await signsIn(SignIn.anna, server, device) }
        #expect(later.shown == all, "signing in again took rows away")
    }

    @Test("while nobody knows who signed in the rows are on no page; the answer brings them back to the one who heard them alone",
          arguments: [(SignIn.anna, true), (SignIn.ben, false)])
    func anOpenQuestionHoldsTheHistory(answered: String, isTheirs: Bool) async throws {
        let search = ABSSignInSwitchTests.Stand(), stock = try Stock()
        defer { search.restore(); stock.folder.remove() }
        let (server, device) = try await annasDevice(stock)
        defer { server.stop() }
        let all = stock.shown
        try await signsIn("", server, device)
        #expect(stock.shown[Self.book] == nil && stock.shown[Self.episode] == nil, "a person nobody knows sees Anna's history")
        server.reply(SignIn.answers(answered))
        await device.auth.learnUser()
        try #require(AppStorageKeys.string(AppStorageKeys.absSignedInUser) == answered, "the precondition: the server named the person")
        #expect((stock.shown == all) == isTheirs, "\(stock.shown)")
    }

    @Test("a title that plays on through a sign-in nobody can name yet, and is heard to its end after it, is of the one who started it",
          arguments: [(SignIn.anna, true), (SignIn.ben, false)])
    func aTitleThatPlaysOnIsOfWhoStartedIt(answered: String, isTheirs: Bool) async throws {
        let search = ABSSignInSwitchTests.Stand(), stock = try Stock()
        defer { search.restore(); stock.folder.remove() }
        let (server, device) = try await annasDevice(stock)
        defer { server.stop() }
        stock.held.layDown(for: try #require(AccountStamp.now(.audiobookshelf)), playing: "li_plays")
        try await signsIn("", server, device)
        stock.hears("li_plays", at: Self.start + 9_000)
        stock.hears("li_other", at: Self.start + 9_001)
        server.reply(SignIn.answers(answered))
        await device.auth.learnUser()
        #expect((stock.shown["li_plays"] != nil) == isTheirs, "\(stock.shown.keys.sorted())")
        #expect(stock.shown["li_other"] != nil, "what the one signed in now started is gone")
        try await signsIn(SignIn.anna, server, device)
        #expect(stock.shown["li_plays"] == Self.start + 9_000, "Anna's title is lost")
    }

    @Test("the same user at another address of theirs finds their history there")
    func theHistoryFollowsToANewAddress() async throws {
        let search = ABSSignInSwitchTests.Stand(), stock = try Stock()
        defer { search.restore(); stock.folder.remove() }
        let (server, device) = try await annasDevice(stock)
        let other = try await LoopbackServer.start(SignIn.answers(SignIn.ben))
        defer { server.stop(); other.stop() }
        let all = stock.shown
        // Named by the server itself, as every sign-in since the note is.
        try await signsIn(SignIn.anna, server, device)
        try await device.signIn(at: other)
        #expect(stock.shown[Self.book] == nil, "Ben sees Anna's book at the other server")
        try await signsIn(SignIn.anna, other, device)
        #expect(stock.shown == all, "the history stayed behind at the address before: \(stock.shown)")
    }

    @Test("under another account of the sync it stays away, and comes back with the account it was heard under")
    func theHistoryStaysWithItsSyncAccount() async throws {
        let search = ABSSignInSwitchTests.Stand(), stock = try Stock(account: "account-a")
        defer { search.restore(); stock.folder.remove() }
        func follow(_ owner: String, from previous: String?) {
            #expect(stock.history.follow(owner: owner, previous: previous) && stock.log.follow(owner: owner, previous: previous))
        }
        follow("account-a", from: nil)
        let (server, device) = try await annasDevice(stock)
        defer { server.stop() }
        let all = stock.shown
        try await signsIn(SignIn.ben, server, device)
        await stock.landed()
        follow("account-b", from: "account-a")
        await stock.landed()
        try await signsIn(SignIn.anna, server, device)
        #expect(stock.shown.isEmpty, "the history of one account of the sync lies in the stock of another: \(stock.shown)")
        follow("account-a", from: "account-b")
        #expect(stock.shown == all, "the history did not come back with its account: \(stock.shown)")
    }

    @Test("the account of the sync changes first and Audiobookshelf after it: each person finds theirs, and nobody the other's")
    func theSyncChangesFirst() async throws {
        let search = ABSSignInSwitchTests.Stand(), stock = try Stock(account: "account-a")
        defer { search.restore(); stock.folder.remove() }
        func follow(_ owner: String, from previous: String?) {
            #expect(stock.history.follow(owner: owner, previous: previous) && stock.log.follow(owner: owner, previous: previous))
        }
        follow("account-a", from: nil)
        let (server, device) = try await annasDevice(stock)
        defer { server.stop() }
        // The start of the app.
        stock.held.settle()
        let all = stock.shown
        follow("account-b", from: "account-a")
        await stock.landed()
        try await signsIn(SignIn.ben, server, device)
        stock.hears("li_ben", at: Self.start + 6_000)
        await stock.landed()

        follow("account-a", from: "account-b")
        #expect(Set(stock.shown.keys) == Set(Self.elsewhere.map(\.id)), "Ben sees what Anna heard: \(stock.shown.keys.sorted())")
        await stock.landed()
        try await signsIn(SignIn.anna, server, device)
        #expect(stock.shown == all, "Anna's history is Ben's now: \(stock.shown.keys.sorted())")
        try await signsIn(SignIn.ben, server, device)
        #expect(Set(stock.shown.keys) == Set(Self.elsewhere.map(\.id)), "Ben sees what Anna heard: \(stock.shown.keys.sorted())")
        await stock.landed()
        follow("account-b", from: "account-a")
        #expect(stock.shown == ["li_ben": Self.start + 6_000], "Ben's own is not there: \(stock.shown)")
    }

    @Test("the places in episodes of the server: the account of the sync changes first and Audiobookshelf after it, each person finds theirs")
    func thePlacesWhenTheSyncChangesFirst() async throws {
        let search = ABSSignInSwitchTests.Stand(), folder = try OwnFolder()
        defer { search.restore(); folder.remove() }
        let server = try await LoopbackServer.start(SignIn.answers(SignIn.anna))
        defer { server.stop() }
        let device = SignIn.Device(at: server, user: SignIn.anna), defaults = AppStorageKeys.store
        AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)
        var scope = "account-a"
        let carrier = StandOwnerTests.AccountCarrier(scope: { scope })
        let runner = PodcastCloudSync(carrier: carrier, defaults: defaults, identity: { scope },
                                      shelf: RestingShelf(directory: folder.url), standsMarked: { _ in true })
        func change(to next: String) {
            scope = next
            runner.reconcile()
        }
        func place(_ id: String) -> Double? { ListeningStore.backup(id, in: defaults)?.first }
        func hears(_ id: String, _ position: Double, _ atMs: Double) {
            ListeningStore.record(id, position: position, duration: 3_600, atMs: atMs, in: defaults)
        }
        runner.reconcile()
        hears(Self.episode, 600, Self.start)
        hears("rss:feed:one", 70, Self.start)
        change(to: "account-b")
        try #require(place(Self.episode) == nil, "the precondition: Anna's places rest with the account")
        try await signsIn(SignIn.ben, server, device)
        change(to: "account-a")
        #expect(place(Self.episode) == nil, "Ben goes on at Anna's place")
        #expect(place("rss:feed:one") == 70, "a feed is of the account of the sync")
        hears(Self.episode, 100, Self.start + 9_000)
        try await signsIn(SignIn.anna, server, device)
        #expect(place(Self.episode) == 600, "Anna's place is \(String(describing: place(Self.episode)))")
        try await signsIn(SignIn.ben, server, device)
        #expect(place(Self.episode) == 100, "Ben's place is \(String(describing: place(Self.episode)))")
    }

    /// The places of a device with an account of the sync, on a shelf of their own.
    @MainActor
    private final class Places {
        var scope = "account-a"
        let shelf: RestingShelf
        lazy var carrier = StandOwnerTests.AccountCarrier(scope: { [unowned self] in scope })
        lazy var runner = start()
        init(_ folder: OwnFolder) {
            shelf = RestingShelf(directory: folder.url)
            AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)
        }
        /// The runner of a start of the app.
        func start() -> PodcastCloudSync {
            PodcastCloudSync(carrier: carrier, defaults: AppStorageKeys.store, identity: { [unowned self] in scope }, shelf: shelf,
                             standsMarked: { _ in true })
        }
        func change(to next: String) {
            scope = next
            runner.reconcile()
        }
        static func of(_ id: String) -> Double? { ListeningStore.backup(id, in: AppStorageKeys.store)?.first }
    }

    @Test("the places came back while Ben is signed in: a start of the title sends Anna's place to nobody, also when the app ended before they were told apart",
          .heldTrack, arguments: [false, true])
    func nothingGoesOutForTheWrongPerson(endedBefore: Bool) async throws {
        let search = ABSSignInSwitchTests.Stand(), folder = try OwnFolder()
        defer { search.restore(); folder.remove() }
        let server = try await LoopbackServer.start(SignIn.answers(SignIn.anna))
        defer { server.stop() }
        let device = SignIn.Device(at: server, user: SignIn.anna), places = Places(folder)
        let bens = RestoreAsksFirstTests.Server(file: try HeldTrack.address(), id: "abspod:show:\(UUID().uuidString)", position: 20, minutesAgo: 600)
        places.runner.reconcile()
        ListeningStore.record(bens.id, position: 40, duration: 60, atMs: RestoreAsksFirstTests.ago(5), in: AppStorageKeys.store)
        let annas = try #require(ListeningStore.backup(bens.id, in: AppStorageKeys.store)), stamp = try #require(AccountStamp.now(.audiobookshelf))
        places.change(to: "account-b")
        try await signsIn(SignIn.ben, server, device)
        places.change(to: "account-a")
        if endedBefore {
            // The stock landed, the note still stands, and nothing was laid down.
            _ = HeldStands(defaults: AppStorageKeys.store).save([])
            ListeningStore.store(bens.id, entry: annas, epoch: nil, in: AppStorageKeys.store)
            try places.shelf.lay(stamp, of: PodcastCloudSync.shelfFamily + "-listener", owner: "account-a")
            places.runner = places.start()
            places.runner.start()
        }
        let model = PlayerViewModel(provider: bens, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await bens.fetchItemDetail(itemId: bens.id))
        #expect(abs(model.currentTime - 20) < 5, "Ben begins at \(model.currentTime)")
        model.play(caller: "held places")
        await model.reconcileWithServer()
        model.stop()
        await model.stopRound?.value // may be nil: nothing is asked of the round here
        #expect(!bens.writes.contains { $0 > 35 }, "Anna's place went into Ben's account: \(bens.writes)")
        try await signsIn(SignIn.anna, server, device)
        #expect(Places.of(bens.id) == 40, "Anna's place is lost")
    }

    nonisolated enum Answer: CaseIterable, Sendable {
        case ben, nobody, none
        /// What the server says to the question who is signed in.
        var says: String? {
            switch self {
            case .ben: SyncQueueSignInTests.ben
            case .nobody: nil
            case .none: ""
            }
        }
    }

    @Test("while the server has not said who is signed in, a place in its episode stays on the device, across a restart too; it goes out with its moment once that is answered",
          arguments: Answer.allCases, [SignIn.anna, nil])
    func aPlaceWaitsForItsPerson(answer: Answer, before: String?) async throws {
        let search = ABSSignInSwitchTests.Stand(), folder = try OwnFolder()
        defer { search.restore(); folder.remove() }
        let server = try await LoopbackServer.start(SignIn.answers(""))
        defer { server.stop() }
        let device = SignIn.Device(at: server, user: before), places = Places(folder)
        if before == nil { AppStorageKeys.set(nil, for: AppStorageKeys.absSignedInServer) }
        places.runner.start()
        try await signsIn("", server, device)
        let heardAt = Date().timeIntervalSince1970 * 1000 + 1_000
        ListeningStore.record(Self.episode, position: 600, duration: 3_600, atMs: heardAt, in: AppStorageKeys.store)
        ListeningStore.record("rss:feed:one", position: 70, duration: 3_600, atMs: heardAt, in: AppStorageKeys.store)
        func sent(_ id: String) -> [Double]? { places.carrier.pots["account-a"]?[id] }
        places.runner.reconcile()
        places.runner.reconcile(changedId: Self.episode)
        #expect(sent(Self.episode) == nil, "a place went out that nobody can tell whose it is: \(sent(Self.episode) ?? [])")
        #expect(sent("rss:feed:one")?.first == 70, "a feed is of the account of the sync")
        places.runner = places.start()
        places.runner.start()
        #expect(sent(Self.episode) == nil, "after a restart it went out")
        #expect(Places.of(Self.episode) == 600, "the person hears on from there on this device")

        server.reply(SignIn.answers(answer.says))
        await device.auth.learnUser()
        if answer == .none {
            places.runner.reconcile()
            #expect(sent(Self.episode) == nil, "no answer is no answer")
        } else {
            await eventually("the place goes out by itself") { sent(Self.episode) != nil }
            let out = try #require(sent(Self.episode))
            #expect(out[0] == 600 && out[1] == heardAt, "it goes with its own moment: \(out)")
            #expect(StandPerson.number(in: out) == StandPerson.number(ofUser: answer.says))
        }
        #expect(Places.of(Self.episode) == 600)
    }

    @Test("what somebody heard whom the server never named gets no number of the person who signs in after them")
    func aPlaceOfNobodyKnownGetsNoName() async throws {
        let search = ABSSignInSwitchTests.Stand(), folder = try OwnFolder()
        defer { search.restore(); folder.remove() }
        let server = try await LoopbackServer.start(SignIn.answers(""))
        defer { server.stop() }
        let device = SignIn.Device(at: server, user: nil), places = Places(folder)
        AppStorageKeys.set(nil, for: AppStorageKeys.absSignedInServer)
        places.runner.start()
        try await signsIn("", server, device)
        ListeningStore.record(Self.episode, position: 600, duration: 3_600, atMs: Date().timeIntervalSince1970 * 1000 + 1_000,
                              in: AppStorageKeys.store)
        // Another access, which has ended: it says no more to whom it was given.
        KeychainStore.save("token-of-before", forKey: KeychainKey.apiToken)
        device.auth.apiClient.updateToken("token-of-before")
        server.reply(SignIn.answersTheNewAccess(SignIn.ben))
        try await device.signIn(at: server)
        try #require(HeldStands(defaults: AppStorageKeys.store).isUnnamed(Self.episode), "the precondition: the place is of nobody known")
        let kept = try #require(ListeningStore.backup(Self.episode, in: AppStorageKeys.store))
        #expect(kept.first == 600 && StandPerson.number(in: kept) == nil, "Ben's name on a place Ben did not hear: \(kept)")
        let sent = places.carrier.pots["account-a"]?[Self.episode]
        #expect(sent.flatMap(StandPerson.number(in:)) == nil, "it went out under Ben's name")
    }

    @Test("signed out again while the server has not said who was signed in, the place still waits, also after a restart")
    func aPlaceWaitsAfterTheSignOut() async throws {
        let search = ABSSignInSwitchTests.Stand(), folder = try OwnFolder()
        defer { search.restore(); folder.remove() }
        let server = try await LoopbackServer.start(SignIn.answers(""))
        defer { server.stop() }
        let device = SignIn.Device(at: server, user: SignIn.anna), places = Places(folder)
        places.runner.start()
        try await signsIn("", server, device)
        ListeningStore.record(Self.episode, position: 600, duration: 3_600, atMs: Date().timeIntervalSince1970 * 1000 + 1_000,
                              in: AppStorageKeys.store)
        device.auth.logout()
        try #require(!device.auth.isLoggedIn, "the precondition: signed out")
        places.runner.reconcile()
        places.runner.reconcile(changedId: Self.episode)
        places.runner = places.start()
        places.runner.start()
        let sent = places.carrier.pots["account-a"]?[Self.episode]
        #expect(sent == nil, "a place went out that nobody can tell whose it is: \(sent ?? [])")
        #expect(Places.of(Self.episode) == 600, "the person hears on from there on this device")
    }

    /// Both ask who was signed in before: the sign-in of the next person,
    /// whose question fails, and the one of the start, answered meanwhile.
    @Test("the server names who was signed in while the next person signs in: their places wait for them, and the next person begins at none of them")
    func namedDuringTheNextSignIn() async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(SignIn.answers(nil))
        defer { server.stop() }
        let device = SignIn.Device(at: server, user: nil)
        ListeningStore.record(Self.episode, position: 600, duration: 3_600, atMs: Self.start, in: AppStorageKeys.store)
        let asked = Mutex(0), bens = SignIn.answers(SignIn.ben), annas = SignIn.answers(SignIn.anna)
        server.reply { request in
            guard request.path == "/api/me", request.header("Authorization") == "Bearer token-of-before" else { return bens(request) }
            let isFirst = asked.withLock { count in
                count += 1
                return count == 1
            }
            guard isFirst else { return annas(request) }
            var late = LoopbackServer.Answer.status(404)
            late.delay = .seconds(1.5)
            return .answer(late)
        }
        let signIn = Task { try await device.signIn(at: server) }
        await eventually("the sign-in asks who was here before") { asked.withLock { $0 } == 1 }
        await device.auth.learnUser()
        try #require(AppStorageKeys.string(AppStorageKeys.absSignedInUser) == SignIn.anna, "the precondition: the start learned who was here")
        try await signIn.value
        try #require(AppStorageKeys.string(AppStorageKeys.absSignedInUser) == SignIn.ben, "the precondition: the next person is signed in")
        #expect(Places.of(Self.episode) == nil, "Ben begins at Anna's place")

        server.reply(SignIn.answers(SignIn.anna))
        try await device.signIn(at: server)
        #expect(Places.of(Self.episode) == 600, "Anna's place is \(String(describing: Places.of(Self.episode)))")
    }

    @Test("what this device says it plays goes out without its place while the server has not said who is signed in, and with it from the answer on", arguments: ["abspod:show:one", "li_book"])
    func aClaimWaitsForItsPerson(title: String) async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(SignIn.answers(""))
        defer { server.stop() }
        let device = SignIn.Device(at: server, user: SignIn.anna)
        AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)
        try await signsIn("", server, device)
        let carrier = StandOwnerTests.RecordingClaims(), claims = PlaybackClaimSync(carrier: carrier, deviceId: { "this-device" })
        claims.claim(itemId: title, position: 600)
        claims.release(itemId: title, position: 610, person: nil, epoch: nil)
        #expect(carrier.written.map(\.itemId) == [title, title], "the person's other device no longer learns what plays here")
        #expect(carrier.written.map(\.position) == [nil, nil], "the place of nobody known goes to the other person")
        server.reply(SignIn.answers(nil))
        await device.auth.learnUser()
        claims.claim(itemId: title, position: 620)
        #expect(carrier.written.last?.position == 620, "a server that names nobody has answered")
    }

    @Test("one person with one account of the sync, and with two: no place, no row and no line moves, also where the rest names nobody",
          arguments: [true, false])
    func onePersonMovesNothing(restNamesThem: Bool) async throws {
        let search = ABSSignInSwitchTests.Stand(), stock = try Stock(account: "account-a"), folder = try OwnFolder()
        defer { search.restore(); stock.folder.remove(); folder.remove() }
        let (server, _) = try await annasDevice(stock)
        defer { server.stop() }
        let places = Places(folder)
        ListeningStore.record(Self.episode, position: 600, duration: 3_600, atMs: Self.start, in: AppStorageKeys.store)
        let all = stock.shown
        func follow(_ owner: String, from previous: String?) {
            #expect(stock.history.follow(owner: owner, previous: previous) && stock.log.follow(owner: owner, previous: previous))
            stock.held.settle()
            places.change(to: owner)
        }
        // The first start with the stock as it lay.
        follow("account-a", from: nil)
        #expect(stock.shown == all && Places.of(Self.episode) == 600, "the start moved something")
        follow("account-b", from: "account-a")
        await stock.landed()
        if !restNamesThem {
            // A rest of an earlier build.
            for shelf in [places.shelf, stock.folder.database().restingShelf].compactMap({ $0 }) {
                for family in try FileManager.default.contentsOfDirectory(atPath: shelf.directory.path) where family.hasSuffix("-listener") {
                    try shelf.forget(family, owner: "account-a")
                }
            }
        }
        follow("account-a", from: "account-b")
        #expect(stock.shown == all && Places.of(Self.episode) == 600, "the way back moved something: \(stock.shown)")
        #expect(HeldStands(defaults: AppStorageKeys.store).entries.allSatisfy { $0.stands.isEmpty }, "places wait for somebody")
    }

    @Test("nobody is signed in at Audiobookshelf when the stock comes back: it waits, and is there once its person is")
    func nobodyIsSignedIn() async throws {
        let search = ABSSignInSwitchTests.Stand(), stock = try Stock(account: "account-a"), folder = try OwnFolder()
        defer { search.restore(); stock.folder.remove(); folder.remove() }
        let (server, device) = try await annasDevice(stock)
        defer { server.stop() }
        let places = Places(folder), all = stock.shown
        func follow(_ owner: String, from previous: String?) {
            #expect(stock.history.follow(owner: owner, previous: previous) && stock.log.follow(owner: owner, previous: previous))
            stock.held.settle()
            places.change(to: owner)
        }
        follow("account-a", from: nil)
        ListeningStore.record(Self.episode, position: 600, duration: 3_600, atMs: Self.start, in: AppStorageKeys.store)
        follow("account-b", from: "account-a")
        await stock.landed()
        let signedIn = AppStorageKeys.string(AppStorageKeys.absSignedInServer)
        AppStorageKeys.set(nil, for: AppStorageKeys.absSignedInServer)
        follow("account-a", from: "account-b")
        #expect(Set(stock.shown.keys) == Set(Self.elsewhere.map(\.id)) && Places.of(Self.episode) == nil, "it shows to nobody known")
        AppStorageKeys.set(signedIn, for: AppStorageKeys.absSignedInServer)
        try await signsIn(SignIn.anna, server, device)
        #expect(stock.shown == all && Places.of(Self.episode) == 600, "Anna does not find hers: \(stock.shown)")
    }

    @Test("the app ends after the history was laid down and before it left the pages: the next start takes it off them")
    func anEndBetweenTheTwoWrites() async throws {
        let search = ABSSignInSwitchTests.Stand(), stock = try Stock()
        defer { search.restore(); stock.folder.remove() }
        let (server, device) = try await annasDevice(stock)
        defer { server.stop() }
        let all = stock.shown
        try await signsIn(SignIn.ben, server, device)
        await stock.landed()
        // The rows as they were, beside the document that holds them.
        stock.hears(Self.book, at: Self.start)
        stock.hearsEpisode(Self.episode, at: Self.start + 1)
        await stock.landed()
        try #require(stock.shown == all, "the precondition: the rows are there as before the change")

        let later = try Stock(after: stock)
        later.held.settle()
        #expect(Set(later.shown.keys) == Set(Self.elsewhere.map(\.id)), "Ben sees \(later.shown.keys.sorted())")
        let next = SignIn.Device(at: server, user: SignIn.ben, heldHistory: later.held)
        try await signsIn(SignIn.anna, server, next)
        #expect(later.shown == all, "Anna's history is lost: \(later.shown)")
    }

    @Test("rows that do not read at the change leave once they do, and those of the next person stay")
    func unreadRowsAreTakenLater() async throws {
        let search = ABSSignInSwitchTests.Stand(), stock = try Stock()
        defer { search.restore(); stock.folder.remove() }
        let (server, _) = try await annasDevice(stock)
        defer { server.stop() }
        let all = stock.shown, file = stock.folder.file("maer.sqlite").path
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file)
        let later = try Stock(after: stock)
        let device = SignIn.Device(at: server, user: SignIn.anna, heldHistory: later.held)
        _ = later.shown
        let unread = later.history.rowsUnread
        try await signsIn(SignIn.ben, server, device)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file)
        try #require(unread, "the precondition: the rows did not read")
        // Ben hears on; the write reads the rows first.
        let now = Date().timeIntervalSince1970 * 1000 + 1_000
        later.hears("li_ben", at: now)
        later.hearsEpisode("abspod:show:ben", at: now)
        await later.landed()
        later.held.settle()
        #expect(Set(later.shown.keys) == Set(Self.elsewhere.map(\.id) + ["li_ben", "abspod:show:ben"]), "Ben sees \(later.shown.keys.sorted())")
        try await signsIn(SignIn.anna, server, device)
        #expect(later.shown == all, "Anna's history is lost, or Ben's is with it: \(later.shown)")
    }

    @Test("a document that does not read is kept beside, and the next change is laid down all the same")
    func anUnreadableDocumentIsKept() async throws {
        let search = ABSSignInSwitchTests.Stand(), stock = try Stock()
        defer { search.restore(); stock.folder.remove() }
        let broken = Data("not a list".utf8)
        try stock.folder.write(broken, to: HeldHistory.documentName)
        let (server, device) = try await annasDevice(stock)
        defer { server.stop() }
        let all = stock.shown
        try await signsIn(SignIn.ben, server, device)
        #expect(stock.shown[Self.book] == nil)
        let files = try FileManager.default.contentsOfDirectory(at: stock.folder.url, includingPropertiesForKeys: nil)
        #expect(files.contains { $0 != stock.document && (try? Data(contentsOf: $0)) == broken }, "the unreadable document is gone")
        try await signsIn(SignIn.anna, server, device)
        #expect(stock.shown == all)
    }

    @Test("a document that stands and cannot be read now is not written over: the rows stay where they are until it reads")
    func aLockedDocumentIsNotReplaced() async throws {
        let search = ABSSignInSwitchTests.Stand(), stock = try Stock()
        defer { search.restore(); stock.folder.remove() }
        let (server, device) = try await annasDevice(stock)
        defer { server.stop() }
        let all = stock.shown
        try await signsIn(SignIn.ben, server, device)
        stock.hears("li_ben", at: Self.start + 6_000)
        try #require(FileManager.default.fileExists(atPath: stock.document.path), "the precondition: Anna's history is laid down")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: stock.document.path)
        try await signsIn("33333333-3333-4333-8333-333333333333", server, device)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: stock.document.path)
        stock.held.settle()
        #expect(stock.shown["li_ben"] == nil, "Ben's book stays with the third person")
        try await signsIn(SignIn.anna, server, device)
        #expect(stock.shown == all, "Anna's history was written over: \(stock.shown)")
        try await signsIn(SignIn.ben, server, device)
        #expect(stock.shown["li_ben"] != nil, "Ben's history is lost")
    }
}
}
#endif
