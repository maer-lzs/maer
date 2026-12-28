// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Two people use the device one after the other, each with an account of Mär
/// Sync. The title one of them held goes with them: their last word lies under
/// their account, the player ends, and nothing they heard begins the next
/// one's listening. The same person again, and the first account of a device,
/// are no change.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles, .timeLimit(.minutes(1)))
struct AccountChangeEndsThePlayerTests {
    /// What the app's own register does before the stock moves
    /// (`AccessFollowers`, held by the fence `OnePlaceFenceTests`: the
    /// register is one shared object no case may switch).
    private static func whatTheAppDoes(at coordinator: PlayerCoordinator) {
        coordinator.endForAnotherAccount()
    }

    /// What the app does at its start, before anything plays or syncs
    /// (`MaerApp`, held by the fence `OnePlaceFenceTests`).
    private static func whatTheStartDoes(at register: AccessRegister, known: Bool = true) {
        register.makesUpAtStart(known: known)
    }

    /// Whether that start may judge by what the session read.
    private static func knows(_ session: MaerSyncSession) -> Bool { session.knowsItsAccount }

    /// Hands its runner's stock over and leaves the carrier as it is.
    private final class HandOverOnly: AccessFollower {
        let followerName: String
        private let handOver: (String?) -> Void
        init(_ name: String, _ handOver: @escaping (String?) -> Void) { (followerName, self.handOver) = (name, handOver) }
        func followOwner(previous: String?) { handOver(previous) }
        func followAccess(signedIn: Bool, identityChanged: Bool, by caller: String) {}
    }

    private final class ChoicePots: ChoiceCarrier {
        var name: String { "accounts" }
        let scope: () -> String?
        private var pots: [String: [String: Any]] = [:]
        init(scope: @escaping () -> String?) { self.scope = scope }
        func loadBlob() -> [String: Any] { pots[scope() ?? "-"] ?? [:] }
        func storeBlob(_ blob: [String: Any]) { pots[scope() ?? "-"] = blob }
        func flush() {}
        func start(onChange: @escaping @MainActor () -> Void) {}
        func stop() {}
    }

    /// The account signed in, held by all who ask for it.
    private final class Account {
        var scope: String?
        init(_ scope: String?) { self.scope = scope }
    }

    /// A device: the player with its bar, the places and the choices, and the
    /// register that hands both to the account signed in.
    @MainActor
    private final class Rig {
        private let account: Account
        var scope: String? {
            get { account.scope }
            set { account.scope = newValue }
        }
        let id = "rss:held:\(UUID().uuidString)"
        let folder: OwnFolder
        let source: PlaybackEndsAndJumpsTests.PlainSource
        let coordinator: PlayerCoordinator
        lazy var pots = StandOwnerTests.AccountCarrier(scope: { [account] in account.scope })
        lazy var places = PodcastCloudSync(carrier: pots, defaults: AppStorageKeys.store, identity: { [account] in account.scope },
                                           shelf: RestingShelf(directory: folder.url), standsMarked: { _ in true })
        lazy var choices = UserChoiceCloudSync(defaults: AppStorageKeys.store, carrier: ChoicePots(scope: { [account] in account.scope }),
                                               syncEnabled: { true }, identity: { [account] in account.scope },
                                               shelf: RestingShelf(directory: folder.url), idFormSettled: { true })
        lazy var register = AccessRegister(identity: { [unowned self] in scope }, defaults: AppStorageKeys.store,
                                           onSwitch: { [unowned self] in AccountChangeEndsThePlayerTests.whatTheAppDoes(at: coordinator) })
        private var followers: [HandOverOnly] = []

        init(_ scope: String?) throws {
            AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)
            account = Account(scope)
            folder = try OwnFolder()
            let file = folder.url.appendingPathComponent("title.wav")
            try SilentAudio.wav(seconds: 60).write(to: file)
            source = PlaybackEndsAndJumpsTests.PlainSource(tracks: [(file.path, 60)])
            coordinator = CoordinatorRig.make(provider: source)
            follows(coordinator)
            choices.sourcesAdopted = {}
            followers = [HandOverOnly("choices") { [unowned self] in choices.followOwner(previous: $0) },
                         HandOverOnly("places") { [unowned self] in places.followOwner(previous: $0) }]
            for follower in followers { _ = register.enroll(follower) }
            if scope != nil { register.followAll(by: "start") }
        }

        /// The player asks this device's choices and this source. It holds
        /// them: a task of its own can outlive the rig. The bar's own refresh
        /// runs outside the case and reads the app's last title; to it the
        /// stamps are not read, so it touches nothing.
        func follows(_ player: PlayerCoordinator) {
            player.route = { [source] _ in source }
            player.choices = { [choices] in choices }
            player.choiceStamps = { [choices, own = AppStorageKeys.store] in
                AppStorageKeys.store === own ? choices.localStamps() ?? [:] : nil
            }
            player._testStandbyAnswer = { Self.title($0) }
        }

        static func title(_ id: String) -> LibraryItem {
            LibraryItem(id: id, media: LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: nil), addedAt: nil)
        }

        func signsIn(_ account: String?) {
            scope = account
            register.followAll(by: account == nil ? "sign-out" : "sign-in")
        }

        var place: Double? { ListeningStore.backup(id)?.first }

        /// The title in the bar plays on an engine without a clock, and it is
        /// heard to `place`.
        func hears(to place: Double) throws {
            let model = try #require(coordinator.viewModel, "the precondition: a title is open")
            model.takesTheSession = {}
            model.player = HeldJumpPlayer()
            model.play(caller: "witness")
            model.currentTime = place
        }

        func pauses() async throws {
            let model = try #require(coordinator.viewModel, "the precondition: a title is open")
            model.pause(caller: "witness")
            try await TaskWait.required(model.pauseRound, "the pause's round")
        }

        func end() {
            coordinator.viewModel?.stop()
            folder.remove()
        }
    }

    private static func with(_ account: String? = "account-a", _ body: (Rig) async throws -> Void) async throws {
        let rig = try Rig(account)
        defer { rig.end() }
        try await Reachability.$assumed.withValue(true) { try await body(rig) }
    }

    nonisolated enum Way: CaseIterable, Sendable { case directly, afterASignOut }

    @Test("another person signs in: the title of the one before leaves the bar, the next one's play begins nothing of it, and at the return it stands where it was left",
          arguments: Way.allCases, [true, false])
    func theTitleGoesWithItsPerson(way: Way, playing: Bool) async throws {
        try await Self.with { rig in
            await rig.coordinator.open(item: Rig.title(rig.id), autoplay: false)
            try rig.hears(to: 30)
            if !playing { try await rig.pauses() }
            if way == .afterASignOut { rig.signsIn(nil) }
            rig.signsIn("account-b")
            #expect(rig.coordinator.activeItem == nil && rig.coordinator.viewModel == nil, "the title of the person before stands in the bar")
            try #require(rig.place == nil, "the precondition: the places rest with their person")

            // What the next person's tap on play does to it.
            if rig.coordinator.viewModel != nil {
                try rig.hears(to: 35)
                try await rig.pauses()
            }
            rig.places.reconcile()
            #expect(rig.place == nil && rig.pots.pots["account-b"]?[rig.id] == nil,
                    "the place of one person begins the other's: \(String(describing: rig.place))")

            rig.signsIn("account-a")
            #expect(rig.place == 30, "at the return the place is \(String(describing: rig.place))")
            await rig.coordinator.refreshStandbyFromTruth()
            await eventually("the title of the person stands in the bar again") { rig.coordinator.viewModel?.item?.id == rig.id }
            #expect(rig.coordinator.viewModel?.currentTime == 30, "it stands at \(String(describing: rig.coordinator.viewModel?.currentTime))")
        }
    }

    @Test("a title that still loads when another person signs in opens for nobody")
    func aTitleOnItsWay() async throws {
        try await Self.with { rig in
            let slow = HeldDetailProvider(file: rig.folder.url.appendingPathComponent("title.wav"))
            rig.coordinator.route = { _ in slow }
            let opening = Task { await rig.coordinator.open(item: Rig.title(rig.id)) }
            try #require(try await slow.asked(), "the precondition: the open waits for its detail")
            rig.signsIn("account-b")
            slow.release()
            await opening.value
            #expect(rig.coordinator.activeItem == nil && rig.coordinator.viewModel == nil, "the title of the person before opened")
        }
    }

    @Test("over choices whose stamps are not read the title leaves all the same")
    func theStampsAreNotRead() async throws {
        try await Self.with { rig in
            await rig.coordinator.open(item: Rig.title(rig.id), autoplay: false)
            rig.coordinator.choiceStamps = { nil }
            rig.signsIn("account-b")
            await rig.coordinator.refreshStandbyFromTruth()
            #expect(rig.coordinator.activeItem == nil, "the title of the person before stands in the bar")
        }
    }

    /// Who asks for the last title while the choices could not be handed over.
    nonisolated enum Asks: CaseIterable, Sendable { case theBar, theStart, theDoorThatGoesOn }

    @Test("while the choices are still those of the person before, their last title comes back neither into the bar, nor at a start, nor by a tap that goes on",
          arguments: Asks.allCases)
    func theOldPointerOpensNothing(asks: Asks) async throws {
        try await Self.with { rig in
            await rig.coordinator.open(item: Rig.title(rig.id), autoplay: false)
            rig.choices.subscriptionsFollow = { _, _ in false }
            rig.signsIn("account-b")
            try #require(AppStorageKeys.lastPlayedItemIdValue == rig.id, "the precondition: the choices could not be handed over")
            // As after a start of the app: nothing is open.
            let later = CoordinatorRig.make(provider: rig.source)
            rig.follows(later)
            defer { later.viewModel?.stop() }
            switch asks {
            case .theBar: await later.refreshStandbyFromTruth()
            case .theStart: await later.restoreLastSession(from: [])
            case .theDoorThatGoesOn:
                _ = await later.resume(namedItemId: nil, by: .view, lastPlayedId: rig.id, resolve: { id, _, _ in Rig.title(id) })
            }
            #expect(later.activeItem == nil && later.viewModel == nil, "the last title of the person before opened")
        }
    }

    @Test("a last title that still resolves when another person signs in opens for nobody, neither at a start nor in the bar, also while the choices could not be handed over",
          arguments: [Asks.theBar, .theStart], [true, false])
    func aLastTitleStillResolving(asks: Asks, held: Bool) async throws {
        try await Self.with { rig in
            await rig.coordinator.open(item: Rig.title(rig.id), autoplay: false)
            // As after a start of the app: nothing is open.
            let later = CoordinatorRig.make(provider: rig.source)
            rig.follows(later)
            defer { later.viewModel?.stop() }
            let gate = BulkImportTests.Gate()
            var resolves = false
            later._testStandbyAnswer = { id in
                resolves = true
                await gate.pass()
                return Rig.title(id)
            }
            let asking = Task {
                if asks == .theBar { await later.refreshStandbyFromTruth() } else { await later.restoreLastSession(from: []) }
            }
            await eventually("the last title resolves") { resolves }
            if held { rig.choices.subscriptionsFollow = { _, _ in false } }
            rig.signsIn("account-b")
            Self.whatTheAppDoes(at: later)
            gate.open()
            await asking.value
            #expect(later.activeItem == nil && later.viewModel == nil, "the last title of the person before opened")
        }
    }

    @Test("the app ends between the stored sign-in and the hand-over: the next start makes up for it, with the sync on and off, and the return of the person before is a change",
          arguments: [true, false])
    func theAppEndedBeforeTheHandOver(syncOn: Bool) async throws {
        try await Self.with { rig in
            await rig.coordinator.open(item: Rig.title(rig.id), autoplay: false)
            try rig.hears(to: 30)
            try await rig.pauses()
            AppStorageKeys.set(syncOn, for: AppStorageKeys.podcastICloudSync)
            // The access of the next person is stored, and the app ends.
            rig.coordinator.endPlayback(ownedBy: { _ in true })
            rig.scope = "account-b"

            Self.whatTheStartDoes(at: rig.register)
            rig.places.reconcile()
            #expect(rig.place == nil, "the next person listens on the places of the one before: \(String(describing: rig.place))")
            await rig.coordinator.open(item: Rig.title(rig.id), autoplay: false)
            try rig.hears(to: 5)
            try await rig.pauses()

            // One more start of the same person changes nothing.
            Self.whatTheStartDoes(at: rig.register)
            #expect(rig.place == 5 && rig.coordinator.viewModel != nil, "a start of the same person is taken for a change")

            rig.signsIn("account-a")
            #expect(rig.coordinator.activeItem == nil && rig.coordinator.viewModel == nil, "the title of the person in between stands in the bar")
            #expect(rig.place == 30, "at the return the place is \(String(describing: rig.place))")
            rig.signsIn("account-b")
            #expect(rig.place == 5, "the place of the person in between is \(String(describing: rig.place))")
        }
    }

    /// Who is signed in at the first start after an update.
    nonisolated enum AtTheUpdate: CaseIterable, Sendable {
        /// One person with one account: the ordinary update.
        case theSamePerson
        /// Another account at the same service, under the same key.
        case anotherAccount
    }

    @Test("the first start after an update finds the stock under the address of the service and the account under its key: for the same person nothing moves, another account is a change",
          arguments: AtTheUpdate.allCases)
    func theStartAfterAnUpdate(_ who: AtTheUpdate) async throws {
        let (address, key) = ("address:https://sync.example.test", "AAAA-BBBB")
        let before = MaerSyncIdentity(service: address, owner: "anna").scope
        try await Self.with(before) { rig in
            let settings = AppStorageKeys.store, shelf = RestingShelf(directory: rig.folder.url)
            func owner() -> String? { StockOwner.owner(in: settings, shelf: .absent) }
            func holders() throws -> [String?] { try ["stands", "choices"].map { try shelf.holding(of: $0)?.owner } }
            func resting() throws -> [String] { try ["stands", "choices"].flatMap { try shelf.owners(of: $0) } }
            await rig.coordinator.open(item: Rig.title(rig.id), autoplay: false)
            try rig.hears(to: 30)
            try await rig.pauses()
            settings.set("title", forKey: "librarySortOption")
            rig.choices.noteScalar(key: "librarySortOption", value: "title")

            // The key was met before this start, and noted as
            // `ServiceKeyPin.hold` notes the first one.
            try #require(StockService.note(key, succeeds: address, onlyIfStanding: true, owner: "anna", in: settings, shelf: .absent,
                                           stands: { $0 == owner() }))
            let table = try JSONDecoder().decode([String: String].self, from: Data((settings.string(forKey: StockService.key) ?? "").utf8))
            let account = MaerSyncIdentity(service: key, owner: who == .theSamePerson ? "anna" : "bert")
            try #require(table == [key: address] && owner() == before && account.scope != before,
                         "the precondition: the owner goes by the address, the account by its key, the table names the first name")
            // The name the app's register is given (`AccessFollowers.identity`).
            let now = try #require(StockService.name(of: account, in: settings, shelf: .absent), "the precondition: the account has a name")
            rig.scope = now
            let model = try #require(rig.coordinator.viewModel, "the precondition: a title stands in the bar")
            #expect(try holders() == [before, before] && resting().isEmpty, "the precondition: the stock is the one of before")
            var handedOver = 0
            let ears = rig.register.enroll(HandOverOnly("ears") { _ in handedOver += 1 })
            defer { withExtendedLifetime(ears) {} }

            Self.whatTheStartDoes(at: rig.register)
            rig.places.reconcile()
            let sort = settings.string(forKey: "librarySortOption")
            switch who {
            case .theSamePerson:
                #expect(handedOver == 0, "the update is taken for a change")
                #expect(rig.coordinator.viewModel === model && rig.coordinator.activeItem?.id == rig.id && !model.isStopped, "the title left the bar")
                #expect(rig.place == 30, "the place is \(String(describing: rig.place))")
                #expect(sort == "title", "a choice is out of sight")
                #expect(try owner() == before && holders() == [before, before] && resting().isEmpty, "the stock changed hands")
            case .anotherAccount:
                #expect(handedOver == 1, "another account is no change")
                #expect(rig.coordinator.viewModel == nil && rig.coordinator.activeItem == nil, "the title of the person before stands in the bar")
                #expect(rig.place == nil && sort == nil, "the next person has the place or the choice of the one before")
                #expect(try owner() == now && holders() == [now, now] && resting() == [before, before], "the stock did not change hands")
            }
        }
    }

    /// What a start finds that says nothing of another person.
    nonisolated enum Unsure: CaseIterable, Sendable {
        /// The access or its account does not read yet.
        case notRead
        case signedOut
        /// The device never had an account: the next sign-in takes its stock.
        case noOwner
    }

    @Test("a start that does not know who is signed in moves nothing", arguments: Unsure.allCases)
    func anUnsureStartMovesNothing(_ what: Unsure) async throws {
        try await Self.with(what == .noOwner ? nil : "account-a") { rig in
            await rig.coordinator.open(item: Rig.title(rig.id), autoplay: false)
            try rig.hears(to: 30)
            try await rig.pauses()
            rig.scope = what == .signedOut ? nil : "account-b"
            Self.whatTheStartDoes(at: rig.register, known: what != .notRead)
            #expect(rig.place == 30 && rig.coordinator.viewModel != nil, "the stock moved")
        }
    }

    @Test("the start judges only an access that reads, with an account whose service is known by its key")
    func whenTheStartKnows() {
        let settings = OwnDefaults()
        defer { settings.remove() }
        func session(_ identity: MaerSyncIdentity?, access: MaerSyncAccess?, unknown: Bool = false) -> MaerSyncSession {
            MaerSyncSession(transport: MaerSyncCarrierTests.FakeTransport(), announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                            access: { access }, identity: { identity }, accessUnknown: { unknown }, deviceId: { "dev-a" }, defaults: settings.defaults)
        }
        let (account, access) = (MaerSyncIdentityTests.identityA, MaerSyncIdentityTests.accessA)
        #expect(Self.knows(session(account, access: access)))
        #expect(!Self.knows(session(account, access: nil, unknown: true)), "the keychain does not read")
        #expect(!Self.knows(session(nil, access: access, unknown: true)), "the key of the service does not read")
        #expect(!Self.knows(session(nil, access: nil)), "nobody is signed in")
        #expect(!Self.knows(session(.init(service: "address:https://sync.example.test", owner: account.owner), access: access)),
                "the service is known by its address alone")
    }

    nonisolated enum NoChange: CaseIterable, Sendable {
        /// Signed out or thrown out, then the same account again.
        case theSameAgain
        /// The device had no account yet: what lies on it becomes theirs.
        case theFirst
        /// Signed out, and nobody came: the stock is still theirs.
        case nobodyAfter
    }

    @Test("the same person again, the first account of the device and a sign-out alone are no change: the title stays and goes on under its place",
          arguments: NoChange.allCases)
    func theTitleStays(_ what: NoChange) async throws {
        try await Self.with(what == .theFirst ? nil : "account-a") { rig in
            await rig.coordinator.open(item: Rig.title(rig.id), autoplay: false)
            try rig.hears(to: 30)
            let model = try #require(rig.coordinator.viewModel)
            if what != .theFirst { rig.signsIn(nil) }
            if what != .nobodyAfter { rig.signsIn("account-a") }
            #expect(rig.coordinator.viewModel === model && rig.coordinator.activeItem?.id == rig.id, "the title left the bar")
            #expect(model.isPlaying && !model.isStopped, "it plays no longer")
            model.currentTime = 32
            try await rig.pauses()
            #expect(rig.place == 32, "its place is \(String(describing: rig.place))")
        }
    }

    @Test("a last word that does not get out waits under its person, and the player ends all the same")
    func theLastWordWaits() async throws {
        try await Self.with { rig in
            await rig.coordinator.open(item: Rig.title(rig.id), autoplay: false)
            try rig.hears(to: 30)
            rig.signsIn("account-b")
            #expect(rig.coordinator.viewModel == nil, "the player waits for the word")
            rig.places.reconcile()
            #expect(rig.pots.pots["account-a"]?[rig.id] == nil && rig.pots.pots["account-b"]?[rig.id] == nil,
                    "the precondition: the word reached no account: \(rig.pots.pots)")
            rig.signsIn("account-a")
            rig.places.reconcile()
            #expect(rig.pots.pots["account-a"]?[rig.id]?.first == 30, "the word is lost: \(rig.pots.pots)")
            #expect(rig.pots.pots["account-b"]?[rig.id] == nil, "the word went to the other person")
        }
    }

    /// A book of a server stays with the person signed in there; its last word
    /// goes to that server, or waits for it.
    @Test("a book of a server that does not answer ends too, and its last word waits for that server")
    func aServersBook() async throws {
        try await Self.with { rig in
            let id = "li_held-\(UUID().uuidString)"
            let server = RestoreAsksFirstTests.Server(file: rig.source.tracks[0].path, id: id, position: 5, minutesAgo: 60)
            rig.coordinator.route = { _ in server }
            await rig.coordinator.open(item: Rig.title(id), autoplay: false)
            let model = try #require(rig.coordinator.viewModel)
            let queue = SyncQueue(storage: SyncQueueRowStorage(database: OwnDatabase.make()))
            model.syncQueue = queue
            try rig.hears(to: 30)
            server.offline = true
            rig.signsIn("account-b")
            #expect(rig.coordinator.viewModel == nil && model.isStopped, "the player waits for the server")
            await eventually("the last word waits") { queue.pendingUpdate(itemId: id)?.currentTime == 30 }
        }
    }

    @Test("the widget shows no title of the person before")
    func theWidget() async throws {
        try await Self.with { rig in
            await rig.coordinator.open(item: Rig.title(rig.id), autoplay: false)
            try rig.hears(to: 30)
            try #require(WidgetSnapshot.load()?.itemId == rig.id, "the precondition: the widget shows the title")
            rig.signsIn("account-b")
            await eventually("the widget lets the title go") { WidgetSnapshot.load() == nil }
        }
    }
}
#endif
