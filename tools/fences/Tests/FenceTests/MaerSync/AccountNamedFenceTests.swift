// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The person can change while something waits or runs. What is put down
    /// for later names its account, and whoever writes after a wait asks
    /// right before the write whether that account is still the one signed in
    /// (`AccountStamp`, `AccountRound`). Every other place gives its reason.
    ///
    /// How a write is found, and what is not seen, stands at `LateWrites`.
    /// What waits is found by its name, so one that does not say that it
    /// waits is not asked.
    @Suite struct AccountNamedFenceTests {
        // MARK: Writing after a wait

        /// The properties that keep, over all sources, and what changes one.
        private static let kept = Result { () throws -> (names: Set<String>, assignment: Pattern) in
            let names = Set(try Tree.shared.sources().flatMap { LateWrites.keepers.value(of: $0) })
            return (names, LateWrites.assignment(to: names))
        }

        /// The writes of a body: the calls that put something down or change
        /// something at a server, and the changes of a property that keeps.
        private static func writes(of body: String, own: Set<String>, assignment: Pattern) -> [Pattern.Place] {
            let assigned = assignment.places(in: body).filter { place in
                !["", "self", "Self"].contains(place.groups[1]) || own.contains(place.groups[2])
            }
            return (LateWrites.write.places(in: body) + LateWrites.verb.places(in: body) + assigned).sorted { $0.start < $1.start }
        }

        private static let late = FileMemo<[String: Int]> { file in
            guard file.code.contains("await") || file.code.contains("Task"), case .success(let kept) = kept else { return [:] }
            let own = Set(LateWrites.keepers.value(of: file))
            var out: [String: Int] = [:]
            let functions = LateWrites.functions(of: file)
            let helper = LateWrites.helpers(among: functions) { writes(of: $0, own: own, assignment: kept.assignment) }
            for (name, body) in functions {
                let direct = writes(of: body, own: own, assignment: kept.assignment)
                let all = (direct + (helper?.places(in: body) ?? [])).sorted { $0.start < $1.start }
                let count = LateWrites.unasked(body, writes: all)
                if count > 0 { out["\(file.name) \(name)", default: 0] += count }
            }
            return out
        }

        /// The writes behind a wait that ask nobody, by file and function. A
        /// reason that begins with "Open" names a place that should ask.
        static let unaskedStock: [String: (count: Int, reason: String)] = [
            "ABSPodcastProvider.swift flushPendingPlayedWrites": (2, "The marks and their account are read in one step, behind the wait that asks who is signed in; that account is asked again before the write."),
            "AudiobookPreloader.swift once": (3, "Which files on this device the run loaded, by title; a failure by hand comes back only where the phase stands, and a download whose account was left ends without one."),
            "BookFinishMark.swift apply": (1, "Only a title of the catalogue waits before the stamp is taken, and it has no account."),
            "BookmarkQueue.swift flush": (3, "Each operation carries its account, and the lists are written by what each holds, whoever is signed in."),
            "BookmarksSheet.swift create": (1, "The operation got its account before the request (`BookmarkQueue.named`)."),
            "BookmarksSheet.swift delete": (1, "The operation got its account before the request (`BookmarkQueue.named`)."),
            "CloudKitChoiceCarrier.swift fetch": (2, "The image of the zone and the mark that the choices moved: the Apple account of the device owns them, a carrier that stopped writes nothing."),
            "CloudKitChoiceCarrier.swift init": (1, "Begins anew because the Apple account of the device is another one."),
            "CloudKitChoiceCarrier.swift sendNow": (2, "The image and the queue of the zone: the Apple account of the device owns them, a round under another one ends."),
            "CloudKitPlaylistCarrier.swift fetch": (1, "The mark that the playlists moved: the Apple account of the device owns it, a carrier that stopped writes nothing."),
            "CloudKitPlaylistCarrier.swift init": (1, "Begins anew because the Apple account of the device is another one."),
            "CloudKitStandCarrier.swift fetch": (1, "The mark that the stands moved: the Apple account of the device owns it, a carrier that stopped writes nothing."),
            "CloudKitStandCarrier.swift init": (1, "Begins anew because the Apple account of the device is another one."),
            "CloudKitStatsCarrier.swift flushNow": (1, "The mark that the totals moved: the Apple account of the device owns it, a carrier that stopped writes nothing."),
            "CloudKitStatsCarrier.swift init": (1, "Begins anew because the Apple account of the device is another one."),
            "HeldHistory.swift forgetReturned": (1, "Asks for each entry whether its account is the one signed in now, and lets go only of rows the database holds."),
            "CloudZoneRound.swift keepToken": (1, "The place in the zone: the Apple account of the device owns it, a carrier that stopped writes nothing."),
            "CloudZoneRound.swift pull": (1, "The place in the zone that the system no longer takes is forgotten, whoever is asked."),
            "CloudZoneRound.swift run": (2, "The owner of the zone and the name of its push: the Apple account of the device is what is asked, a carrier that stopped writes nothing."),
            "DownloadManager.swift download": (2, "The files are whole and the title is loaded; `endsNow` asks right before."),
            "DownloadManager.swift downloadByHand": (1, "Only where the phase says failed, and a download whose account was left ends without that phase (`failureClears`)."),
            "DownloadManager.swift resumeDownload": (1, "Only where the phase says failed, and a download whose account was left ends without that phase (`failureClears`)."),
            "FileDownloader.swift downloadOnce": (1, "Where a transfer's file goes: the title's own folder."),
            "FreeCatalogProvider.swift keep": (1, "The kept titles of the catalogue: a document of the device, whose is not asked."),
            "FreeCatalogProvider.swift saveBars": (1, "What the catalogue sets out: a document of the device, whose is not asked."),
            "GPodderClient+Nextcloud.swift read": (1, "The refusal of one sign-in stands under its address and name, and only that one takes it away."),
            "GPodderClient+Nextcloud.swift recognisesNextcloud": (1, "What a server is, under the address it was asked at."),
            "GPodderSettingsView.swift signInInBrowser": (1, "The sign-in itself: this is where the account is kept."),
            "NextcloudSignIn.swift run": (1, "The sign-in itself: an access the server hands out once is kept whatever happened meanwhile."),
            "NextcloudSignIn.swift store": (1, "The sign-in itself: the access is written before anything else is waited for."),
            "GPodderSync.swift applyConflictResolution": (1, "The client made before the sign-in is the account."),
            "GPodderSync.swift reconcile": (1, "The round is asked right before; the wait before it was taken stands in the task of a `defer`, which runs at the end."),
            "JellyfinProvider.swift finishQuickConnect": (1, "The sign-in itself: it asks for a switch before it keeps the user."),
            "JellyfinProvider.swift refreshKnownLibraries": (1, "Asked by the client; the task between stands in the branch of another one."),
            "JellyfinProvider.swift removeSongs": (1, "The client it began with is the account."),
            "JellyfinProvider.swift sendHeldPlays": (1, "The client it began with is the account, and only the plays of that account go through it."),
            "JellyfinProvider.swift write": (2, "The client it began with is the account, and the files of a book are those of the answer it asked for."),
            "JellyfinSourceView.swift startQuickConnect": (1, "The sign-in itself: this is where the account is kept."),
            "LibraryViewModel.swift choicesAdopted": (1, "The order of the page, read from the store in the same step."),
            "LibriVoxImporter.swift run": (1, "Loads the cover from the catalogue; nothing goes to the server there."),
            "LocalLibrary.swift takeLengths": (1, "A title of this device, which has no account; it is found again by its id."),
            "MaerSyncCarriers.swift sendWhole": (1, "Writes what is in memory now under the name of the account signed in now."),
            "MusicAlbumView.swift remove": (1, "The call itself is the first wait, the one above it only stands around it."),
            "MetricReceiver.swift write": (1, "The measurements of the system: a document of the device, whose is not asked."),
            "NavidromeRekeyRun.swift runIfDue": (1, "The server is in the key, and the pass moves ids only."),
            "PlaybackNotices.swift queueSave": (1, "The notices keep their own shelf; the document and what it holds were taken before the wait."),
            "PlayerCoordinator.swift beginOwnSession": (1, "The wait stands in a closure for the cover, which runs on its own."),
            "PlayerViewModel+NowPlaying.swift setupRemoteCommandCenter": (1, "The way to repeat, a setting of this device."),
            "PlayerViewModel.swift adoptResolvedDurations": (1, "Only a title of the catalogue has estimated durations, and it has no account."),
            "PlayerViewModel.swift load": (1, "The last backward jumps of a title, a diagnosis of this device."),
            "PlayerViewModel.swift tick": (1, "The task above it stands for itself; the place is written in the step of the clock."),
            "PlaylistCard.swift server": (2, "Each is a closure of its own, begun by the tap on the card."),
            "PodcastHelpers.swift run": (1, "Why a download failed, under the show of this device."),
            "PodcastServerSave.swift send": (1, "The wait is the other way out, a witness's; the callers ask."),
            "PodcastSubscriptionSync.swift reconcile": (1, "The wait since the question stands in the way of a show the server has, which goes on to the next."),
            "PodcastSubscriptions.swift init": (1, "The lengths of the stock it just loaded, beside the places they belong to."),
            "PodcastSubscriptions.swift lookForFreeTwin": (1, "What a search found for a feed, a fact about the feed."),
            "PodcastSubscriptions.swift refreshAll": (1, "`stillHolds` asks after each feed; its turn is taken once the stock is loaded."),
            "RadioLogoService.swift runChain": (1, "How often a logo of the table did not show on this device, by its file; whose is not asked."),
            "ReviewPromptBook.swift asksNow": (1, "When this device asked for a review last."),
            "StandMirror.swift note": (1, "The stock it is for is asked before the write is handed over (`followed`)."),
            "StandMirror.swift start": (4, "Each write names the stock it is for (`followed`), and the walk belongs to the start."),
            "SubsonicClient.swift get": (5, "What a server speaks, under the address it was asked at."),
            "SubsonicClient.swift keyOfferAnswer": (1, "The version a server names, under the address it was asked at."),
            "SubsonicProvider.swift removeSongs": (1, "The client it began with is the account."),
            "SubsonicProvider.swift counter": (1, "The client it was made for is the account."),
            "SubsonicProvider.swift sendHeldPlays": (1, "The client it began with is the account, and only the plays of that account go through it."),
            "SubsonicProvider.swift write": (1, "The client it began with is the account."),
            "SubsonicSourceView.swift loadLibraries": (1, "The page that changes the account empties the choice itself, and that one wins over what was loaded."),
            "SyncQueue.swift settleOwedForgets": (1, "Takes out only the forgets it read before the wait; one owed meanwhile stays owed."),
            "SyncQueue.swift settleStrandedHolds": (1, "Asks right before that the hold is still the one it found."),
        ]

        @Test("whoever writes after a wait asks right before the write whose it is, or says why not")
        func everyLateWriteAsks() throws {
            #expect(Self.unaskedStock.values.allSatisfy { !$0.reason.isEmpty })
            let offenders = [
                "func a() async {\n    let page = await source.page()\n    defaults.set(page, forKey: key)\n}",
                "func a() async throws {\n    try round.check()\n    let list = try await client.playlists()\n    try await client.addSongs(ids, to: list[0])\n}",
                "func a() {\n    guard turn == stockTurn else { return }\n    Task { SyncQueue.shared.enqueue(entry) }\n}",
                "func a() async {\n    await load()\n    ListeningStore.store(id, entry: entry, epoch: nil)\n}",
                "init(x: () -> Void = {}) async {\n    await x()\n    AppStorageKeys.jellyfinUserIdValue = id\n}",
                // The account taken behind the wait, or told by the wrong one.
                "func a() async {\n    let page = await source.page()\n    let account = AccountStamp.now(of: id)\n    await queue.enqueue(itemId: id, account: account)\n}",
                "func a() async {\n    let page = await source.page()\n    await queue.enqueue(itemId: id, account: AccountStamp.now(of: id))\n}",
                "func a() async {\n    let page = await source.page()\n    let turn = serverTurn\n    guard turn == serverTurn else { return }\n    defaults.set(page, forKey: key)\n}",
                "func a() async {\n    await load()\n    ListeningStore.record(id, position: 1, epoch: standEpoch)\n}",
                // Taken behind the wait, two at once.
                "func a() async {\n    let page = await source.page()\n    let (account, turn) = (AccountStamp.now(of: id), stockTurn)\n    guard turn == stockTurn else { return }\n    defaults.set(page, forKey: key)\n}",
                "func a() async {\n    let (page, account) = (await source.page(), AccountStamp.now(of: id))\n    await queue.enqueue(itemId: page, account: account)\n}",
                // Asked in another case, or in the condition of another `if`.
                "func a() async {\n    await load()\n    switch step {\n    case .one:\n        guard round.holds else { return }\n    case .two:\n        defaults.set(1, forKey: key)\n    }\n}",
                "func a() async {\n    await load()\n    if notes, !isOfAnotherAccount {\n        note()\n    }\n    defaults.set(1, forKey: key)\n}",
                // A property that keeps, of this file and of another one, a row, an entry of the queue.
                "var pendingPlayedWrites: [String: Bool] {\n    get { [:] }\n    set { AppStorageKeys.set(newValue, for: key) }\n}\nfunc a() async {\n    await load()\n    pendingPlayedWrites[id] = true\n}",
                "func a() async {\n    await load()\n    DownloadManager.pausedByHand.insert(id)\n}",
                // A value taken away, by the call and by a setter.
                "func a() async {\n    await load()\n    AppStorageKeys.remove(key)\n}",
                "var pendingPlayedWrites: [String] {\n    get { [] }\n    set { AppStorageKeys.remove(key) }\n}\nfunc a() async {\n    await load()\n    pendingPlayedWrites = []\n}",
                "func a() async {\n    await load()\n    rows.setEntry(owner, id, entry)\n}",
                "func a() async {\n    await load()\n    await queue.remove(itemId: id)\n}",
                // Behind a helper of the same file, which asks nobody either.
                "func keep(_ row: Row) {\n    defaults.set(row, forKey: key)\n}\nfunc a() async {\n    let row = await source.row()\n    keep(row)\n}",
                "static func keep(_ row: Row) {\n    AppStorageKeys.remove(row)\n}\nfunc a() async {\n    let row = await source.row()\n    Self.keep(row)\n}",
                // The other calls that change something at a server.
                "func a() async throws {\n    let album = try await source.album()\n    try await client.setFavorite(itemId: album, on: true)\n}",
                "func a() async throws {\n    let list = try await source.list()\n    try await music.deletePlaylist(itemId: list)\n}",
            ]
            Fence.stock(try Tree.shared.sources().filter { $0.name != "UITestSeed.swift" }, keyed: Self.unaskedStock.mapValues(\.count),
                        offenders: offenders.map { .planted($0) }) { Self.late.value(of: $0) }
            for asked in [
                "func a() async throws {\n    let page = await source.page()\n    try round.check()\n    defaults.set(page, forKey: key)\n}",
                "func a() async throws {\n    try await provider.updateProgress(itemId: id)\n}",
                "func a() async {\n    let account = AccountStamp.now(of: id)\n    await load()\n    await queue.enqueue(itemId: id, account: account)\n}",
                "func a() async {\n    let turn = serverTurn\n    await load()\n    if turn == serverTurn { defaults.set(1, forKey: key) }\n}",
                "func a() async {\n    let (account, turn) = (AccountStamp.now(of: id), stockTurn)\n    await load()\n    guard turn == stockTurn else { return }\n    AppStorageKeys.remove(key)\n    await queue.enqueue(itemId: id, account: account)\n}",
                "func a() async {\n    await load()\n    if serverIsLeft() { return }\n    defaults.set(1, forKey: key)\n}",
                "func a() async {\n    switch step {\n    case .one:\n        await load()\n        return\n    case .two: break\n    }\n    defaults.set(1, forKey: key)\n}",
                "func a() async {\n    await load()\n    let pendingPlayedWrites = 1\n    other.count = 2\n}",
                "func a() async {\n    await load()\n    await queue.remove(itemId: id, ifStill: seen)\n}",
                "func a() async {\n    // await load()\n    defaults.set(1, forKey: key)\n}",
                "func keep(_ row: Row) {\n    guard round.holds else { return }\n    defaults.set(row, forKey: key)\n}\nfunc a() async {\n    let row = await source.row()\n    keep(row)\n}",
                "func keep(_ row: Row) {\n    defaults.set(row, forKey: key)\n}\nfunc a() async {\n    let row = await source.row()\n    guard round.holds else { return }\n    keep(row)\n    other.keep(row)\n}",
                "protocol P {\n    func a() async\n\n    func b()\n}",
            ] {
                #expect(Self.late.value(of: .planted(asked)).isEmpty, "\(asked)")
            }
        }

        // MARK: What waits

        /// A type that says by its name that it waits, or a key that does.
        static let waiting = Pattern(#"\b(?:struct|class|actor) (\w*(?:Pending|Waiting|Queued|Unsent|Held)\w*)[^{\n]*\{"#)
        static let waitingKey = Pattern(#"\blet \w+(?:: String)? = "(\w*(?:[pP]ending|[qQ]ueue|[uU]nchecked|[wW]aiting|[uU]nsent|[hH]eld|UserRemoved|Owed)\w*)""#)
        private static let stamp = Pattern(#"\b(?:let|var) \w+: (?:AccountStamp|MusicAccountSwitch\.Account)\b"#)

        /// Each type and key that waits, as "file name", without the types
        /// that hold a stamp.
        static func unnamed(in file: TreeFile) -> [String: Int] {
            let code = file.uncommented
            let bytes = Array(code.utf8)
            var out: [String: Int] = [:]
            for place in waiting.places(in: code) {
                let body = SwiftBrackets.closing(bytes, from: place.end - 1).map { String(decoding: bytes[place.start...$0], as: UTF8.self) } ?? ""
                if !stamp.isFound(in: body) { out["\(file.name) \(place.groups[1])", default: 0] += 1 }
            }
            for match in waitingKey.matches(in: code) { out["\(file.name) \(match[1])", default: 0] += 1 }
            return out
        }

        /// Who waits without a stamp, and whose it is all the same.
        static let waitingStock: [String: String] = [
            "AppStorageKeys.swift absPendingPlayedMoments": "The moments of the marks in `absPendingPlayedWrites`: they rest, come back and go with them.",
            "AppStorageKeys.swift absPendingPlayedWrites": "Rests with the account at a sign-in; the flush and a late mark ask by its stamp.",
            "AppStorageKeys.swift gpodderHeldAddresses": "Cleared at another gpodder account.",
            "AppStorageKeys.swift gpodderHeldApart": "Cleared at another gpodder account.",
            "AppStorageKeys.swift gpodderPendingRemoveLocal": "Cleared at another gpodder account.",
            "AppStorageKeys.swift gpodderPendingRemoveServer": "Cleared at another gpodder account.",
            "AppStorageKeys.swift gpodderUserRemovedFeeds": "The list of an earlier build, which names no account: it is counted for a log line and never sent.",
            "AppStorageKeys.swift heldStands": "Each entry holds a stamp (`HeldStands`).",
            "AppStorageKeys.swift heldStandsReviewed": "Whether this device looked at its old positions, nothing that waits.",
            "AppStorageKeys.swift heldStandsSince": "A moment of this device, nothing that waits.",
            "AppStorageKeys.swift pendingBookmarkOps": "Each operation holds its server and user.",
            "AppStorageKeys.swift pendingDownloadDestinations": "The path is the title's own folder.",
            "AppStorageKeys.swift podcastFoldersEnqueued": "What this device put in its own Up Next.",
            "AppStorageKeys.swift podcastFoldersNoticePending": "A notice this device owes.",
            "AppStorageKeys.swift podcastServerUncheckedFeeds": "Rests with the subscriptions of the account.",
            "AppStorageKeys.swift searchBooksOwed": "What the search of this device still holds of servers left.",
            "AppStorageKeys.swift syncQueueHeldServers": "The servers held for a change of the account are its content.",
            "AppStorageKeys.swift syncQueueLeftAccounts": "Who left is its content.",
            "AppStorageKeys.swift syncQueueOwedForgets": "The servers to forget are its content.",
            "CellularDownload.swift PendingDownload": "Waits for the answer of the person on the page, in memory only.",
            "CloudKitChoiceCarrier.swift cloudChoiceQueue": "Records for the Apple account of the device; another one empties the queue.",
            "CloudKitPlaylistCarrier.swift cloudPlaylistQueue": "Records for the Apple account of the device; another one empties the queue.",
            "CloudKitStandCarrier.swift cloudStandQueue": "Records for the Apple account of the device; another one empties the queue.",
            "CloudKitStandCarrier.swift cloudStandQueueRemovals": "Records for the Apple account of the device; another one empties the queue.",
            "CloudKitStatsCarrier.swift cloudStatsQueue": "Records for the Apple account of the device; another one empties the queue.",
            "DownloadManager.swift HeldDownloads": "Which downloads run, stand paused or have failed, in memory only; each of them names its accounts in its control.",
            "DownloadManager.swift Held": "A weak hold of a progress, nothing that waits.",
            "FetchHoldback.swift FetchHeldBack": "An error, nothing that waits.",
            "ForeignImportSheet.swift PendingForeignImport": "The file of an open sheet, in memory only.",
            "ForeignMarks.swift Held": "The marks read last, in memory only.",
            "ForeignMarks.swift Pending": "Clears collected within one step.",
            "ForeignServerProgress.swift HeldFeedEntries": "The entries of a feed the server has, read anew at each question, in memory only.",
            "HeldNotes.swift HeldNotes": "Each entry holds its scope, and the hold its target.",
            "HeldNotes.swift KeptWaiting": "The reader of one entry, which holds its scope.",
            "HeldNotes.swift Waiting": "Its scope is the account.",
            "HeldPlay.swift HeldPlay": "Its service and account are a field, and only the client of that account sends it.",
            "HeldPlays.swift HeldPlays": "Each play holds its account.",
            "HeldUnfinished.swift HeldUnfinished": "What the last answer held; forgotten when the server leaves.",
            "ListeningStats.swift RowsHeld": "An error, nothing that waits.",
            "ListeningStats.swift statsOwed": "Kept per identity of the account.",
            "ListeningStore.swift HeldWrite": "Held per stock, until the stock reads.",
            "MaerSyncCarriers.swift maerSyncChoicesPending": "Kept per identity of the account.",
            "MaerSyncCarriers.swift maerSyncPlaylistsPending": "Kept per identity of the account.",
            "MaerSyncCarriers.swift maerSyncStandsQueue": "Kept per identity of the account.",
            "MaerSyncCarriers.swift maerSyncStandsQueueRemovals": "Kept per identity of the account.",
            "PlayerViewModel.swift HeldPoint": "A place in the queue of the player, in memory only.",
            "RoutinePlayback.swift Held": "The lines of a list on show, in memory only.",
        ]

        @Test("what is put down for later names its account, or says why it needs none")
        func whatWaitsNamesItsAccount() throws {
            #expect(Self.waitingStock.values.allSatisfy { !$0.isEmpty })
            let queue = try Tree.shared.file("Sources/Networking/SyncQueue.swift")
            Fence.stock(try Tree.shared.sources(), keyed: Self.waitingStock.mapValues { _ in 1 }, offenders: [
                .planted("struct PendingStar: Codable {\n    let itemId: String\n}"), .planted("static let k = \"starsPending\""),
                queue.replacing("AccountStamp", with: "String"),
            ], counts: Self.unnamed)
            #expect(Self.unnamed(in: .planted("struct PendingStar: Codable {\n    var account: AccountStamp? = nil\n}")).isEmpty)
        }
    }
}
