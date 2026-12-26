// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing) && DEBUG
import Testing
import Combine
import Foundation
@testable import Maer

/// The standby follows the fresh truth WITHOUT an app restart. The
/// transitions, not the end states (the start path was already proven).
@MainActor
@Suite(.ownStores)
struct StandbyLiveRefreshTests {

    private func item(_ id: String) -> LibraryItem {
        LibraryItem(id: id, media: media(id), addedAt: nil)
    }
    private func detail(_ id: String) -> LibraryItemDetail {
        LibraryItemDetail(id: id, media: media(id), userMediaProgress: nil)
    }
    private func media(_ title: String) -> LibraryItemMedia {
        LibraryItemMedia(
            metadata: LibraryItemMetadata(title: title, authorName: nil, narratorName: nil,
                                          seriesName: nil, genres: nil, publishedYear: nil, description: nil),
            duration: 100, chapters: nil, tracks: nil)
    }

    @Test("The end of the ladder: the fetched episode is the episode; the neighbour is taken only by the restore at the start, never by the mirror or the play on the foreign claim")
    func ladderTailNeverTakesANeighbourForTheMirror() {
        let fetched = item("rss:f:wanted")
        let newest = item("rss:f:neighbour")
        // The fetched episode wins over the neighbour on every path.
        let byFeed = PlayerCoordinator.standbyTail(fetched: fetched, showNewest: newest, allowsShowNewest: true)
        #expect(byFeed.0?.id == "rss:f:wanted" && byFeed.1 == "feed")
        // The mirror and the claim play: nothing, said as nothing (red
        // probe: the old chain answered the neighbour here).
        let mirror = PlayerCoordinator.standbyTail(fetched: nil, showNewest: newest, allowsShowNewest: false)
        #expect(mirror.0 == nil && mirror.1 == "none")
        // Only the start restore keeps the rotating-feed fallback.
        let restore = PlayerCoordinator.standbyTail(fetched: nil, showNewest: newest, allowsShowNewest: true)
        #expect(restore.0?.id == "rss:f:neighbour" && restore.1 == "show-newest")
        #expect(PlayerCoordinator.standbyTail(fetched: nil, showNewest: nil, allowsShowNewest: true).1 == "none")
    }

    @Test("The twin: the same episode under another feed key, never itself, never a neighbour")
    func twinIsTheSameEpisodeUnderAnotherKey() {
        let wanted = "rss:key-ipad:https://example.org/ep/42"
        let guids = ["rss:key-iphone:https://example.org/ep/41",
                     "rss:key-iphone:https://example.org/ep/42",
                     "rss:key-iphone:https://example.org/ep/43",
                     wanted]
        #expect(PodcastIdentity.twinEpisodeId(for: wanted, among: guids) == "rss:key-iphone:https://example.org/ep/42")
        #expect(PodcastIdentity.twinEpisodeId(for: "rss:key-ipad:https://example.org/ep/99", among: guids) == nil)
        #expect(PodcastIdentity.twinEpisodeId(for: "abs:book", among: guids) == nil, "not an rss id")
    }

    @Test("a guid that only counts names no twin in another feed, one made to be unique does", arguments: [
        ("42", false), ("ep-7", false), ("2026-12-01", false),
        ("6f1c1c4e-9d7a-4a60-9d3f-0f5a8f9c2b11", true), ("Buzzsprout-1234567", true), ("https://a.example/1", true),
    ])
    func aCountingGuidNamesNoTwin(guid: String, twin: Bool) {
        let other = "rss:other-show:\(guid)"
        #expect(PodcastIdentity.twinEpisodeId(for: "rss:show:\(guid)", among: [other]) == (twin ? other : nil))
    }

    @Test("A held pointer that turned finished clears the standby live")
    func heldFinishedClearsLive() async {
        let id = "rss:standby-test:\(UUID().uuidString)"
        let defaults = AppStorageKeys.store
        let coord = CoordinatorRig.make(provider: MockProvider())
        coord._seedActivePlayerForUITest(item: item(id), detail: detail(id),
                                         chapters: [], currentChapterIndex: 0, isFallback: false)
        defaults.set(id, forKey: AppStorageKeys.lastPlayedItemId)
        // Finished by numbers arrives (adopted positions or local finish).
        ListeningStore.store(id, entry: [100.0, 1000.0, 100.0], in: defaults)

        await coord.refreshStandbyFromTruth()

        #expect(coord.activeItem == nil)
        #expect(coord.viewModel == nil)
        #expect(defaults.string(forKey: AppStorageKeys.lastPlayedItemId) == nil)
    }

    /// Its old stand is its end until something of it is heard again, and
    /// the stop of the title before asks the standby question meanwhile.
    @Test("a heard title opened again stays while it starts, and leaves once a later mark finishes it, unless it plays", arguments: [false, true])
    func aHeardTitleOpenedAgainStays(playing: Bool) async throws {
        let id = "rss:standby-test:\(UUID().uuidString)"
        let defaults = AppStorageKeys.store
        let coord = CoordinatorRig.make(provider: MockProvider())
        coord._seedActivePlayerForUITest(item: item(id), detail: detail(id),
                                         chapters: [], currentChapterIndex: 0, isFallback: false)
        ListeningStore.store(id, entry: [100.0, 1000.0, 100.0], in: defaults)
        coord.beginOwnSession(item(id), origin: .gesture)
        await coord.refreshStandbyFromTruth()
        #expect(coord.activeItem?.id == id, "the old mark cleared the title just opened")
        #expect(coord.viewModel != nil)

        // Another device finishes it after the opening, or it ended here.
        let opened = try #require(coord.ownOpenedAtMs)
        ListeningStore.store(id, entry: [100.0, opened + 1_000, 100.0], in: defaults)
        coord.viewModel?.isPlaying = playing
        await coord.refreshStandbyFromTruth()
        #expect((coord.activeItem?.id == id) == playing)
    }

    @Test("the opening of one title does not hold another that is finished")
    func anOpeningHoldsOnlyItsTitle() async {
        let id = "rss:standby-test:\(UUID().uuidString)"
        let defaults = AppStorageKeys.store
        let coord = CoordinatorRig.make(provider: MockProvider())
        coord.beginOwnSession(item("rss:standby-test:opened-before"), origin: .gesture)
        // The mirror brought this one; nobody opened it here.
        coord._seedActivePlayerForUITest(item: item(id), detail: detail(id),
                                         chapters: [], currentChapterIndex: 0, isFallback: false)
        defaults.set(id, forKey: AppStorageKeys.lastPlayedItemId)
        ListeningStore.store(id, entry: [100.0, 1000.0, 100.0], in: defaults)
        await coord.refreshStandbyFromTruth()
        #expect(coord.activeItem == nil)
        #expect(coord.viewModel == nil)
    }

    /// Measured on 29: the iPad's episode was adopted at t, a book
    /// was opened at t+2 s, and the mirror swapped the book against the
    /// episode in the 1.5 s before `play()` (six times in 25 s). An own
    /// open younger than the adopted pointer is this device's session.
    @Test("an own open, younger than the adopted pointer, is never swapped")
    func ownOpenYoungerThanForeignPointerIsKept() {
        let verdict = PlayerCoordinator.standbyVerdict(
            stored: "rss:ipad:episode", held: "book-8yKp", isPlaying: false,
            ownOpenedAtMs: 2_000, foreignStampMs: 1_000,
            heldFinished: false, storedFinished: false)
        #expect(verdict == .keep)
        // No stamp at all for the foreign pointer: the own open wins too.
        #expect(PlayerCoordinator.standbyVerdict(
            stored: "rss:ipad:episode", held: "book-8yKp", isPlaying: false,
            ownOpenedAtMs: 2_000, foreignStampMs: nil,
            heldFinished: false, storedFinished: false) == .keep)
    }

    /// The mirror rule stays for real rest: an own open OLDER than the
    /// foreign pointer, paused, follows the fresher truth.
    @Test("An older own open, paused, follows the fresher foreign pointer")
    func olderOwnOpenStillFollowsTheMirror() {
        let verdict = PlayerCoordinator.standbyVerdict(
            stored: "rss:ipad:episode", held: "book-8yKp", isPlaying: false,
            ownOpenedAtMs: 1_000, foreignStampMs: 2_000,
            heldFinished: false, storedFinished: false)
        #expect(verdict == .swap("rss:ipad:episode"))
        // Playing stays untouchable whatever the stamps say.
        #expect(PlayerCoordinator.standbyVerdict(
            stored: "rss:ipad:episode", held: "book-8yKp", isPlaying: true,
            ownOpenedAtMs: 1_000, foreignStampMs: 2_000,
            heldFinished: false, storedFinished: false) == .keep)
    }

    /// The coordinator itself: seeded session, own open noted, a foreign
    /// pointer adopted with an OLDER stamp, revision burst: nothing moves.
    @Test("E83 at the coordinator: after the own open the burst swaps nothing")
    func coordinatorKeepsOwnOpenAgainstOlderForeignPointer() async {
        let own = "rss:standby-test:\(UUID().uuidString)"
        let foreign = "lv:standby-foreign-\(UUID().uuidString)"
        let defaults = AppStorageKeys.store
        let choices = UserChoiceCloudSync.shared
        let stampsBefore = choices.localStamps() ?? [:]
        // The stamps of the choices are the one runner's, put back.
        defer { choices._seedStampsForWitness(stampsBefore) }
        let coord = CoordinatorRig.make(provider: MockProvider())
        coord._seedActivePlayerForUITest(item: item(own), detail: detail(own),
                                         chapters: [], currentChapterIndex: 0, isFallback: false)
        coord.beginOwnSession(item(own), origin: .gesture)
        // The adoption lands after the own open, with the iPad's older event time.
        defaults.set(foreign, forKey: AppStorageKeys.lastPlayedItemId)
        var stamps = choices.localStamps() ?? [:]
        stamps[AppStorageKeys.lastPlayedItemId] = (coord.ownOpenedAtMs ?? 0) - 5_000
        choices._seedStampsForWitness(stamps)
        // The foreign title resolves: only the rule keeps it out.
        coord._testStandbyAnswer = { TitleHost.item($0) }

        await coord.refreshStandbyFromTruth()

        #expect(coord.activeItem?.id == own)
        #expect(coord.viewModel != nil)
    }

    /// Mechanics never note: the mirror's swap and the restore take the
    /// item, leave the pointer, the stamps and `ownOpenedAtMs` alone.
    @Test("mirror swap and restore do not note; only the gesture does")
    func onlyAGestureNotes() {
        let foreign = "rss:standby-test:\(UUID().uuidString)"
        let defaults = AppStorageKeys.store
        let choices = UserChoiceCloudSync.shared
        let stampsBefore = choices.localStamps() ?? [:]
        // The stamps of the choices are the one runner's, put back.
        defer { choices._seedStampsForWitness(stampsBefore) }
        defaults.set(foreign, forKey: AppStorageKeys.lastPlayedItemId)
        let stampsSeen = choices.localStamps()
        let coord = CoordinatorRig.make(provider: MockProvider())
        for origin in [PlayerCoordinator.OpenOrigin.mirror, .restore] {
            coord.beginOwnSession(item("rss:standby-test:own-\(UUID().uuidString)"), origin: origin)
            #expect(coord.ownOpenedAtMs == nil, "\(origin) must not stamp an own open")
            #expect(defaults.string(forKey: AppStorageKeys.lastPlayedItemId) == foreign, "\(origin) must leave the pointer")
            #expect(choices.localStamps() == stampsSeen)
        }
        let own = item("rss:standby-test:gesture-\(UUID().uuidString)")
        coord.beginOwnSession(own, origin: .gesture)
        #expect(coord.ownOpenedAtMs != nil)
        #expect(defaults.string(forKey: AppStorageKeys.lastPlayedItemId) == own.id)
    }

    @Test("A PLAYING session is never torn down — it claims instead")
    func playingSessionIsProtected() async {
        let id = "rss:standby-test:\(UUID().uuidString)"
        let defaults = AppStorageKeys.store
        let coord = CoordinatorRig.make(provider: MockProvider())
        coord._seedActivePlayerForUITest(item: item(id), detail: detail(id),
                                         chapters: [], currentChapterIndex: 0, isFallback: false)
        coord.viewModel?.isPlaying = true
        defaults.set(id, forKey: AppStorageKeys.lastPlayedItemId)
        ListeningStore.store(id, entry: [100.0, 1000.0, 100.0], in: defaults)

        await coord.refreshStandbyFromTruth()

        #expect(coord.activeItem?.id == id)   // untouched
        #expect(coord.viewModel != nil)
    }

    @Test("MIRROR: a touched but PAUSED session follows the fresher truth (finish clears)")
    func touchedPausedSessionFollowsTheMirror() async {
        let id = "rss:standby-test:\(UUID().uuidString)"
        let defaults = AppStorageKeys.store
        let coord = CoordinatorRig.make(provider: MockProvider())
        coord._seedActivePlayerForUITest(item: item(id), detail: detail(id),
                                         chapters: [], currentChapterIndex: 0, isFallback: false)
        coord.viewModel?.eventSinceLoad = true   // touched — but paused
        defaults.set(id, forKey: AppStorageKeys.lastPlayedItemId)
        ListeningStore.store(id, entry: [100.0, 1000.0, 100.0], in: defaults)

        await coord.refreshStandbyFromTruth()

        // Finished ⇒ both clear. "both empty" is also
        // "the same piece".
        #expect(coord.activeItem == nil)
        #expect(coord.viewModel == nil)
    }

    @Test("A foreign standby tombstone clears the paused standby live")
    func foreignTombstoneClearsLive() async {
        let id = "rss:standby-test:\(UUID().uuidString)"
        let defaults = AppStorageKeys.store
        let coord = CoordinatorRig.make(provider: MockProvider())
        coord._seedActivePlayerForUITest(item: item(id), detail: detail(id),
                                         chapters: [], currentChapterIndex: 0, isFallback: false)
        defaults.removeObject(forKey: AppStorageKeys.lastPlayedItemId)   // adopted tombstone
        // An adopted statement is stamped, a removal too.
        coord.choiceStamps = { [AppStorageKeys.lastPlayedItemId: 5_000] }

        await coord.refreshStandbyFromTruth()

        #expect(coord.activeItem == nil)
        #expect(coord.viewModel == nil)
    }

    // MARK: Another account

    /// A title of each server of the person, whose own account stays.
    nonisolated static let ofEachServer = ["book-standby-test", "abspod:show:standby-test", "sub:album:standby-test", "jf:book:standby-test"]

    /// One document per account, as the sync service keeps them.
    private final class AccountCarrier: ChoiceCarrier {
        var name: String { "accounts" }
        let scope: () -> String?
        var pots: [String: [String: Any]] = [:]
        init(scope: @escaping () -> String?) { self.scope = scope }
        func loadBlob() -> [String: Any] { pots[scope() ?? "-"] ?? [:] }
        func storeBlob(_ blob: [String: Any]) { pots[scope() ?? "-"] = blob }
        func flush() {}
        func start(onChange: @escaping @MainActor () -> Void) {}
        func stop() {}
    }

    /// The choices of the account before rest at a switch, the standby
    /// pointer with them; an account that says nothing about it takes no
    /// title out of the player.
    @Test("another sync account without a last title of its own leaves the restored title in the player", arguments: ofEachServer)
    func anAccountWithoutAPointerKeepsTheTitle(_ id: String) async throws {
        let defaults = AppStorageKeys.store
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("standby-owner-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) } // bearable, because the system clears its temporary folder
        var scope: String? = "account-a"
        var clock = 1000.0
        let sync = UserChoiceCloudSync(defaults: defaults, carrier: AccountCarrier(scope: { scope }), syncEnabled: { true },
                                       now: { clock += 1; return clock }, itemIdMap: { $0 }, identity: { scope },
                                       serviceAddress: { nil }, shelf: RestingShelf(directory: directory), idFormSettled: { true })
        sync.sourcesAdopted = {}
        defaults.set(id, forKey: AppStorageKeys.lastPlayedItemId)
        sync.noteScalar(key: AppStorageKeys.lastPlayedItemId, value: id)
        sync.reconcile()
        // Restored at the start: no gesture of this run opened it.
        let coord = CoordinatorRig.make(provider: MockProvider())
        coord.choiceStamps = { sync.localStamps() }
        coord._seedActivePlayerForUITest(item: item(id), detail: detail(id),
                                         chapters: [], currentChapterIndex: 0, isFallback: false)
        ListeningStore.store(id, entry: [50.0, 1000.0, 100.0], in: defaults)

        scope = "account-b"
        sync.reconcile()
        try #require(defaults.string(forKey: AppStorageKeys.lastPlayedItemId) == nil, "the precondition: the new account names no last title")
        await coord.refreshStandbyFromTruth()

        #expect(coord.activeItem?.id == id, "the title left the player with the account's choices")
        #expect(coord.viewModel != nil)
        #expect(AppStorageKeys.heardLastItemIdValue == nil, "it counts as heard to its end")
    }

    /// The two halves in one: the round that takes the removal over stamps
    /// it, and the player reads that stamp. Nothing was said about the
    /// pointer here before, as in an account that is new on this device.
    @Test("another device's nothing on standby, taken over by a real round, clears the paused title")
    func anAdoptedRemovalClearsTheTitle() async {
        let id = "book-standby-test"
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("standby-removal-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) } // bearable, because the system clears its temporary folder
        let carrier = AccountCarrier(scope: { "account-a" })
        let sync = UserChoiceCloudSync(defaults: AppStorageKeys.store, carrier: carrier, syncEnabled: { true },
                                       now: { 1000 }, itemIdMap: { $0 }, identity: { "account-a" },
                                       serviceAddress: { nil }, shelf: RestingShelf(directory: directory), idFormSettled: { true })
        sync.sourcesAdopted = {}
        let coord = CoordinatorRig.make(provider: MockProvider())
        coord.choiceStamps = { sync.localStamps() }
        coord._seedActivePlayerForUITest(item: item(id), detail: detail(id),
                                         chapters: [], currentChapterIndex: 0, isFallback: false)
        carrier.pots["account-a"] = [AppStorageKeys.lastPlayedItemId: UserChoiceEntry(value: nil, t: 5_000).plist]

        sync.reconcile()
        await coord.refreshStandbyFromTruth()

        #expect(coord.activeItem == nil, "the other device's statement is not heard")
        #expect(coord.viewModel == nil)
    }

    /// A runner of the choices on the case's own settings, and a player that
    /// notes there; `scope` answers whose the choices are.
    private func owned(_ carrier: AccountCarrier, in directory: URL) -> (sync: UserChoiceCloudSync, coord: PlayerCoordinator) {
        let sync = UserChoiceCloudSync(defaults: AppStorageKeys.store, carrier: carrier, syncEnabled: { true },
                                       now: { Date().timeIntervalSince1970 * 1000 }, itemIdMap: { $0 }, identity: carrier.scope,
                                       serviceAddress: { nil }, shelf: RestingShelf(directory: directory), idFormSettled: { true })
        sync.sourcesAdopted = {}
        let coord = CoordinatorRig.make(provider: MockProvider())
        coord.choices = { sync }
        coord.choiceStamps = { sync.localStamps() }
        return (sync, coord)
    }

    /// The hand-over could not run at the switch, as while the subscriptions
    /// are not loaded; the note of the next open is the first to run it.
    @Test("an open that first hands the choices over to the new sync account keeps its own pointer and its title")
    func anOpenOverAnOwedHandOverKeepsItsPointer() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("standby-owed-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) } // bearable, because the system clears its temporary folder
        var scope: String? = "account-a"
        let carrier = AccountCarrier(scope: { scope })
        let (sync, coord) = owned(carrier, in: directory)
        let key = AppStorageKeys.lastPlayedItemId
        AppStorageKeys.set("book-before", for: key)
        sync.noteScalar(key: key, value: "book-before")
        sync.subscriptionsFollow = { _, _ in false }
        scope = "account-b"
        sync.followOwner(previous: "account-a")
        #expect(AppStorageKeys.lastPlayedItemIdValue == "book-before", "the precondition: the hand-over is still owed")
        sync.subscriptionsFollow = { _, _ in true }

        let opened = "book-opened"
        coord._seedActivePlayerForUITest(item: item(opened), detail: detail(opened),
                                         chapters: [], currentChapterIndex: 0, isFallback: false)
        coord.beginOwnSession(item(opened), origin: .gesture)
        #expect(AppStorageKeys.lastPlayedItemIdValue == opened, "the hand-over took the pointer of the open")
        await coord.refreshStandbyFromTruth()
        #expect(coord.activeItem?.id == opened, "the opened title left the player")

        // It fails after all: the new account had no last title.
        coord.withdrawOwnSession()
        #expect(AppStorageKeys.lastPlayedItemIdValue == nil, "a pointer of the account before, or of a title that never played, stands")
        #expect(UserChoiceEntry.from(plist: carrier.pots["account-b"]?[key])?.value == nil)
    }

    /// The change is handed over before the open (an ordinary change), by
    /// the note of the open itself (it was owed), or after the open.
    nonisolated enum HandOver: CaseIterable, Sendable { case before, byTheOpen, after }

    @Test("an open that fails around a change of the sync account leaves each person the title they heard last",
          arguments: HandOver.allCases)
    func aFailedOpenKeepsEachPersonsHeardLast(_ handOver: HandOver) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("standby-heard-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) } // bearable, because the system clears its temporary folder
        var scope: String? = "account-a"
        let carrier = AccountCarrier(scope: { scope })
        let (sync, coord) = owned(carrier, in: directory)
        sync.reconcile()
        AppStorageKeys.heardLastItemIdValue = "heard-by-a"

        if handOver == .after { coord.beginOwnSession(item("book-opened"), origin: .gesture) }
        sync.subscriptionsFollow = { _, _ in handOver != .byTheOpen }
        scope = "account-b"
        sync.followOwner(previous: "account-a")
        sync.subscriptionsFollow = { _, _ in true }
        if handOver != .after { coord.beginOwnSession(item("book-opened"), origin: .gesture) }
        coord.withdrawOwnSession()
        #expect(AppStorageKeys.heardLastItemIdValue == nil, "the next person is told what the one before heard last")

        // An open that began before the change forgot the title for its own
        // person already; the other two leave it to rest.
        guard handOver != .after else { return }
        scope = "account-a"
        sync.followOwner(previous: "account-b")
        #expect(AppStorageKeys.heardLastItemIdValue == "heard-by-a", "the title did not come back to its person")
    }

    /// The open forgot the title before the sign-in, so nothing of it was
    /// there to rest.
    @Test("an open that fails after another user signed in at a server leaves the title heard there to the first user")
    func aFailedOpenKeepsTheTitleOfTheServersUser() async {
        AppStorageKeys.set("https://music-\(UUID().uuidString.lowercased()).example", for: AppStorageKeys.subsonicServerURL)
        AppStorageKeys.set("anna", for: AppStorageKeys.subsonicUsername)
        let id = "sub:album:\(UUID().uuidString)"
        let coord = CoordinatorRig.make(provider: MockProvider())
        AppStorageKeys.heardLastItemIdValue = id
        coord.beginOwnSession(item("rss:feed:opened"), origin: .gesture)
        AppStorageKeys.set("ben", for: AppStorageKeys.subsonicUsername)
        coord.withdrawOwnSession()
        #expect(AppStorageKeys.heardLastItemIdValue == nil, "the next user is told what the one before heard last")
        AppStorageKeys.set("anna", for: AppStorageKeys.subsonicUsername)
        AppSession.shared.notifySourcesChanged()
        await eventually("the first user finds the title again") { AppStorageKeys.heardLastItemIdValue == id }
    }

    /// The first user's title is no less theirs on the other devices of the
    /// same person, so the change says nothing about it.
    @Test("the title that waits at a music server rests with its user, the other devices keep it, and no round brings it to the next user",
          .ownWidgetFiles, arguments: ["subsonic", "jellyfin"])
    func theWaitingTitleOfAMusicServerRests(kind: String) async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("standby-user-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) } // bearable, because the system clears its temporary folder
        let carrier = AccountCarrier(scope: { "account-a" })
        let (sync, coord) = owned(carrier, in: directory)
        let key = AppStorageKeys.lastPlayedItemId
        let url = "https://\(kind)-\(UUID().uuidString.lowercased()).example"
        let id = (kind == "subsonic" ? "sub:album:" : "jf:book:") + UUID().uuidString
        func signIn(_ user: String) {
            if kind == "subsonic" {
                SubsonicProvider.forgetAccessOnSwitch(to: url, user: user, player: coord)
                AppStorageKeys.set(url, for: AppStorageKeys.subsonicServerURL)
                AppStorageKeys.set(user, for: AppStorageKeys.subsonicUsername)
            } else {
                JellyfinProvider.forgetAccessOnSwitch(to: url, user: user, player: coord)
                AppStorageKeys.set(url, for: AppStorageKeys.jellyfinServerURL)
                AppStorageKeys.set(user, for: AppStorageKeys.jellyfinUsername)
            }
            AppSession.shared.notifySourcesChanged()
        }
        signIn("anna")
        AppStorageKeys.set(id, for: key)
        sync.noteScalar(key: key, value: id)
        sync.reconcile()

        signIn("ben")
        #expect(AppStorageKeys.lastPlayedItemIdValue == nil, "the next user is offered the title of the one before")
        sync.reconcile()
        #expect(AppStorageKeys.lastPlayedItemIdValue == nil, "a round brought the title to the next user")
        #expect(UserChoiceEntry.from(plist: carrier.pots["account-a"]?[key])?.value == .string(id), "the other devices lost the title")

        signIn("anna")
        await eventually("the first user finds the title again") { AppStorageKeys.lastPlayedItemIdValue == id }
    }

    @Test("an open that fails after another user signed in at a server offers them nothing of the first and leaves their own title heard last")
    func aFailedOpenOffersTheNextUserNothing() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("standby-next-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) } // bearable, because the system clears its temporary folder
        let carrier = AccountCarrier(scope: { "account-a" })
        let (sync, coord) = owned(carrier, in: directory)
        let key = AppStorageKeys.lastPlayedItemId
        AppStorageKeys.set("https://music-\(UUID().uuidString.lowercased()).example", for: AppStorageKeys.subsonicServerURL)
        AppStorageKeys.set("anna", for: AppStorageKeys.subsonicUsername)
        let (waits, heard, ofBen) = ("sub:album:\(UUID().uuidString)", "sub:album:\(UUID().uuidString)", "sub:album:\(UUID().uuidString)")
        AppStorageKeys.set(waits, for: key)
        sync.noteScalar(key: key, value: waits)
        AppStorageKeys.heardLastItemIdValue = heard
        coord.beginOwnSession(item("rss:feed:opened"), origin: .gesture)
        AppStorageKeys.set("ben", for: AppStorageKeys.subsonicUsername)
        // Came back with its user while the open ran.
        AppStorageKeys.heardLastItemIdValue = ofBen

        coord.withdrawOwnSession()
        #expect(AppStorageKeys.lastPlayedItemIdValue == nil, "the next user is offered the title of the one before")
        #expect(AppStorageKeys.heardLastItemIdValue == ofBen, "the title of the next user is lost")
        #expect(UserChoiceEntry.from(plist: carrier.pots["account-a"]?[key])?.value == .string(waits), "the other devices name a title that never played")

        // Leaves with its user.
        AppStorageKeys.heardLastItemIdValue = nil
        AppStorageKeys.set("anna", for: AppStorageKeys.subsonicUsername)
        AppSession.shared.notifySourcesChanged()
        await eventually("the first user finds both again") {
            AppStorageKeys.lastPlayedItemIdValue == waits && AppStorageKeys.heardLastItemIdValue == heard
        }
    }

    /// The title being opened never played: neither the other devices nor
    /// the user who leaves keep it as the one that waits.
    @Test("an open that ends with another user's sign-in goes back to the title that waited before it",
          .heldTrack, .ownWidgetFiles, .timeLimit(.minutes(1)), arguments: [true, false])
    func anOpenEndedByTheSignInGivesBackWhatWaited(aFeedWaited: Bool) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("standby-ended-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) } // bearable, because the system clears its temporary folder
        let carrier = AccountCarrier(scope: { "account-a" })
        let (sync, coord) = owned(carrier, in: directory)
        let key = AppStorageKeys.lastPlayedItemId
        let url = "https://music-\(UUID().uuidString.lowercased()).example"
        AppStorageKeys.set(url, for: AppStorageKeys.subsonicServerURL)
        AppStorageKeys.set("anna", for: AppStorageKeys.subsonicUsername)
        let waited = (aFeedWaited ? "rss:feed:" : "sub:album:") + UUID().uuidString
        AppStorageKeys.set(waited, for: key)
        sync.noteScalar(key: key, value: waited)
        let provider = HeldDetailProvider(file: URL(string: try HeldTrack.address()))
        coord.route = { _ in provider }
        defer { coord.viewModel?.stop() }
        let opened = item("sub:album:\(UUID().uuidString)")
        let opening = Task { @MainActor in
            await Reachability.$assumed.withValue(true) { await coord.open(item: opened, autoplay: false) }
        }
        try #require(try await provider.asked(), "the precondition: the open waits for its detail")
        #expect(AppStorageKeys.lastPlayedItemIdValue == opened.id, "the precondition: the gesture took the pointer")

        SubsonicProvider.forgetAccessOnSwitch(to: url, user: "ben", player: coord)
        AppStorageKeys.set("ben", for: AppStorageKeys.subsonicUsername)
        provider.release()
        await opening.value
        #expect(AppStorageKeys.lastPlayedItemIdValue == (aFeedWaited ? waited : nil))
        #expect(UserChoiceEntry.from(plist: carrier.pots["account-a"]?[key])?.value == .string(waited), "the other devices keep a title that never played")

        guard !aFeedWaited else { return }
        AppStorageKeys.set("anna", for: AppStorageKeys.subsonicUsername)
        AppSession.shared.notifySourcesChanged()
        await eventually("the first user finds the title that waited") { AppStorageKeys.lastPlayedItemIdValue == waited }
    }

    @Test("the idle bar is told when a change of account brings another title heard last")
    func theIdleBarHearsAnotherHeardLast() async {
        let coord = CoordinatorRig.make(provider: MockProvider())
        @MainActor final class Told { var count = 0 }
        let told = Told()
        let listening = coord.objectWillChange.sink { told.count += 1 }
        defer { listening.cancel() }
        NotificationCenter.default.post(name: .userChoicesAdopted, object: nil,
                                        userInfo: ["keys": [AppStorageKeys.heardLastItemId]])
        await eventually("the player tells its surfaces") { told.count > 0 }
    }

    @Test("an open that fails after another sync account came notes nothing of the account before",
          arguments: [nil, "book-before"], [true, false])
    func aFailedOpenAfterTheSwitchNotesNothing(before: String?, handedOver: Bool) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("standby-failed-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) } // bearable, because the system clears its temporary folder
        var scope: String? = "account-a"
        let carrier = AccountCarrier(scope: { scope })
        let (sync, coord) = owned(carrier, in: directory)
        let key = AppStorageKeys.lastPlayedItemId
        if let before {
            AppStorageKeys.set(before, for: key)
            sync.noteScalar(key: key, value: before)
        }
        coord.beginOwnSession(item("book-opened"), origin: .gesture)
        scope = "account-b"
        // Otherwise the withdrawal is the first to ask whose the choices are.
        if handedOver { sync.followOwner(previous: "account-a") }

        coord.withdrawOwnSession()

        #expect(carrier.pots["account-b"]?[key] == nil, "a statement of the account before stands in the new one's document")
        #expect(sync.localStamps()?[key] == nil, "it is stamped as the new account's")
        #expect(AppStorageKeys.lastPlayedItemIdValue == nil, "a title of the account before is offered")
    }

    @Test("a title kept without a pointer leaves once it counts as finished, as one heard to its end")
    func aKeptTitleThatFinishesIsCleared() {
        func verdict(finished: Bool, stamp: Double?) -> PlayerCoordinator.StandbyVerdict {
            PlayerCoordinator.standbyVerdict(stored: nil, held: "book", isPlaying: false, ownOpenedAtMs: nil,
                                             foreignStampMs: stamp, heldFinished: finished, storedFinished: false)
        }
        #expect(verdict(finished: true, stamp: nil) == .clearFinished)
        #expect(verdict(finished: false, stamp: nil) == .keep)
        #expect(verdict(finished: true, stamp: 5_000) == .clearTombstone)
    }

    /// No row, a row of a title nobody began, and rows that do not know the
    /// title's length, at its end as well.
    nonisolated static let missingStands: [[Double]?] = [nil, [0, 1000, 100], [50, 1000], [100, 1000]]

    @Test("a stand that is missing is not a finished one: the title and its pointer stay", arguments: ofEachServer, missingStands)
    func aMissingStandKeepsTheTitle(_ id: String, stand: [Double]?) async {
        let defaults = AppStorageKeys.store
        let coord = CoordinatorRig.make(provider: MockProvider())
        coord._seedActivePlayerForUITest(item: item(id), detail: detail(id),
                                         chapters: [], currentChapterIndex: 0, isFallback: false)
        defaults.set(id, forKey: AppStorageKeys.lastPlayedItemId)
        if let stand { ListeningStore.store(id, entry: stand, in: defaults) }

        await coord.refreshStandbyFromTruth()

        #expect(coord.activeItem?.id == id, "\(String(describing: stand)) counts as finished")
        #expect(coord.viewModel != nil)
        #expect(defaults.string(forKey: AppStorageKeys.lastPlayedItemId) == id)
        #expect(AppStorageKeys.heardLastItemIdValue == nil)
    }

    @Test("A finished FOREIGN pointer is never adopted live (guard parity)")
    func finishedForeignPointerIsNotAdopted() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let id = "rss:standby-test:\(UUID().uuidString)"
        let defaults = AppStorageKeys.store
        // The foreign title resolves and opens: only the rule keeps it out.
        let coord = host.coordinator()
        defer { coord.viewModel?.stop() }
        coord._testStandbyAnswer = { TitleHost.item($0) }
        defaults.set(id, forKey: AppStorageKeys.lastPlayedItemId)
        ListeningStore.store(id, entry: [100.0, 1000.0, 100.0], in: defaults)

        await Reachability.$assumed.withValue(true) { await coord.refreshStandbyFromTruth() }

        #expect(coord.activeItem == nil, "a finished title appeared on standby")
        #expect(host.asked.isEmpty, "a finished title was fetched")
    }

    @Test("an open that fails takes back the sent standby pointer")
    func aFailedOpenWithdrawsTheBroadcastPointer() async {
        // The pointer goes out at the GRIP, before loading: the other
        // devices should learn of the takeover when someone taps,
        // not when the bytes are there. If the open fails, the
        // standby of all devices would afterwards point at a title that never played.
        let before = "abspod:the-one-that-really-played"
        AppStorageKeys.lastPlayedItemIdValue = before

        let coord = CoordinatorRig.make(provider: MockProvider())
        // MockProvider throws on the detail fetch, so the failure path is the
        // real path of this run and not a replica.
        await coord.open(item: item("abspod:never-opens"), autoplay: false)

        #expect(coord.activeItem == nil, "the failed title stands as the active one")
        #expect(AppStorageKeys.lastPlayedItemIdValue == before,
                "the pointer does not say again what it said before")
    }

    @Test("an overtaking gesture does not make the overtaken title the one to go back to")
    func anOvertakingGestureDoesNotBecomeTheFallback() {
        // A really played. A gesture on B moves the pointer, a
        // gesture on C overtakes B, C fails. Back must go to A, not B:
        // B never played, it was only tapped.
        let played = "abspod:A-really-played"
        AppStorageKeys.lastPlayedItemIdValue = played

        let coord = CoordinatorRig.make(provider: MockProvider())
        coord.beginOwnSession(item("abspod:B-tapped"), origin: .gesture)
        coord.beginOwnSession(item("abspod:C-overtakes"), origin: .gesture)
        coord.withdrawOwnSession()

        #expect(AppStorageKeys.lastPlayedItemIdValue == played,
                "what comes back is not the title that really played")
    }

    /// The open that stands confirms its session: what the pointer said
    /// before it is forgotten, so a later open that fails goes back to this
    /// title and not behind it.
    @Test("after a title opened and the next one fails, the pointer names the one that opened")
    func theSuccessfulPathCallsTheConfirmation() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let opened = "opened-\(UUID().uuidString)", failing = "failing-\(UUID().uuidString)"
        host.refuses = [failing]
        let coord = host.coordinator()
        await Reachability.$assumed.withValue(true) {
            await coord.open(item: TitleHost.item(opened), autoplay: false)
            #expect(coord.viewModel != nil, "the precondition: the first title stands")
            await coord.open(item: TitleHost.item(failing), autoplay: false)
        }
        #expect(coord.activeItem == nil, "the precondition: the second title failed")
        #expect(AppStorageKeys.lastPlayedItemIdValue == opened, "the pointer names a title from before the one that opened")
    }

    @Test("after a successful open there is nothing left to take back")
    func a_successful_open_leaves_nothing_to_withdraw() {
        let played = "abspod:A-really-played"
        AppStorageKeys.lastPlayedItemIdValue = played

        let coord = CoordinatorRig.make(provider: MockProvider())
        coord.beginOwnSession(item("abspod:B-opens"), origin: .gesture)
        coord.confirmOwnSession()
        coord.withdrawOwnSession()

        #expect(AppStorageKeys.lastPlayedItemIdValue == "abspod:B-opens",
                "the title that opened lost the pointer")
    }
}
#endif
