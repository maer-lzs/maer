// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Decisions of the listening state that fall in one function. The
    /// function has its own cases in the app's tests; here stands who asks it
    /// and with what, so a surface cannot answer by itself or ask with a
    /// fixed value.
    @Suite struct DecisionDoorFenceTests {
        static let decisions: [OneDecision] = [
            OneDecision("AddChapterRule.menuEntry(", in: "Sources/Models/AddChapterRule.swift", askedIn: [
                "Sources/Views/ChapterChainButton.swift": ["AddChapterRule.menuEntry(bookId: itemId, chapters: chapters, position: position, queue: queue.ids)"],
            ]),
            OneDecision("ChapterEntryRules.offersChain(", in: "Sources/Models/ChapterEntryRules.swift", askedIn: [
                "Sources/Views/ChapterChainButton.swift": ["ChapterEntryRules.offersChain(itemId: itemId, finished: finished, markedForm: ListeningStore.startedForm(itemId))"],
            ]),
            OneDecision("ChapterEntryRules.offeredEntry(", in: "Sources/Models/ChapterEntryRules.swift", askedIn: [
                "Sources/Views/BookDetailScreen.swift": ["ChapterEntryRules.offeredEntry(itemId: entry.id, chapter: chapter, chapters: chapters, shownAsBook: true)"],
                "Sources/Views/ChapterListView.swift": ["ChapterEntryRules.offeredEntry(itemId: itemId, chapter: chapter, chapters: chapters, shownAsBook: !isMusic)"],
            ], beside: [(#"ChapterEntryRules\.offersChapters\("#, "ChapterEntryRules.offersChapters(itemId: id, chapters: chapters)")]),
            OneDecision("ChapterEntryRules.follower(", in: "Sources/Models/ChapterEntryRules.swift", askedIn: [
                "Sources/Providers/PlayQueue.swift": ["ChapterEntryRules.follower(of: asked, chapters: chapters)"],
            ]),
            OneDecision("ChapterEntryRules.heardToTheEnd(", in: "Sources/Models/ChapterEntryRules.swift", askedIn: [
                "Sources/Providers/PodcastFolderMigration.swift": ["ChapterEntryRules.heardToTheEnd(stored: ListeningStore.storedEntry($0))"],
                "Sources/Views/TabContentLayout.swift": ["ChapterEntryRules.heardToTheEnd( stored: ListeningStore.storedEntry(itemId))"],
            ]),
            OneDecision("ChapterModel.timeLine(", in: "Sources/Models/ChapterModel.swift", askedIn: [
                "Sources/Views/BookDetailScreen.swift": ["ChapterModel.timeLine(chapter)"],
            ], beside: [(#"ChapterModel\.namesItsStart\("#, "ChapterModel.namesItsStart(chapter)")]),
            OneDecision("ChapterModel.ordered(", in: "Sources/Models/ChapterModel.swift", askedIn: [
                "Sources/Networking/DownloadManager.swift": ["ChapterModel.ordered(item.media.tracks ?? [])"],
                "Sources/ViewModels/PlayerViewModel.swift": [
                    "ChapterModel.ordered(detail.media.tracks ?? [])",
                    "ChapterModel.ordered(item.media.tracks ?? [])",
                ],
            ], beside: [(#"element\.index \?\? "#, "let first = one.element.index ?? one.offset")]),
            OneDecision("ChapterModel.resolved(detail:", in: "Sources/Models/ChapterModel.swift", askedIn: [
                "Sources/ViewModels/BookChapterSource.swift": ["ChapterModel.resolved(detail: detail)"],
                "Sources/ViewModels/PlayerCoordinator.swift": ["ChapterModel.resolved(detail: detail)"],
                "Sources/ViewModels/PlayerViewModel.swift": [
                    "ChapterModel.resolved(detail: detail)",
                    "ChapterModel.resolved(detail: item)",
                ],
                "Sources/Views/BookDetailScreen.swift": ["ChapterModel.resolved(detail: detail)"],
            ]),
            OneDecision("BookChapterSource.detail(", in: "Sources/ViewModels/BookChapterSource.swift", askedIn: [
                "Sources/AppSession.swift": ["BookChapterSource.detail( isDownloaded: downloads.isDownloaded(itemId: bookId), cached: { downloads.loadCachedDetail(forItemId: bookId) }, fetch: { try await provider(for: bookId).fetchItemDetail(itemId: bookId) })"],
            ]),
            OneDecision("session.chapterDetail(", in: "Sources/AppSession.swift", askedIn: [
                "Sources/ViewModels/PlayerCoordinator.swift": ["session.chapterDetail(bookId)"],
            ]),
            // The chapter source asks the stand the player left before the one of the row.
            OneDecision("libraryViewModel.playedStand(", in: "Sources/ViewModels/BookChapterSource.swift", askedIn: [
                "Sources/AppSession.swift": ["libraryViewModel.playedStand(of: $0)"],
            ]),
            OneDecision("FeaturedChapter.resting(", in: "Sources/ViewModels/BookChapterSource.swift", askedIn: [
                "Sources/Views/BookFeaturedCard.swift": ["FeaturedChapter.resting(bookId: entry.id, in: AppSession.shared.bookChapters)"],
            ]),
            OneDecision("FeaturedChapter.title(", in: "Sources/Models/FeaturedChapter.swift", askedIn: [
                "Sources/Views/BookFeaturedCard.swift": ["FeaturedChapter.title(heldChapter: chapter, isHeld: true, chapters: nil, position: nil)"],
            ]),
            OneDecision("ContinueRowsWriter.keepStanding(", in: "Sources/Providers/ContinueRowsWriter.swift", askedIn: [
                "Sources/AppSession.swift": ["ContinueRowsWriter.keepStanding(provider: { self.provider(for: $0) })"],
            ]),
            // Only the one place where a server leaves ends its player, forgets its
            // rows, and is asked by the three sign-ins.
            OneDecision(".endPlayback(ownedBy:", in: "Sources/ViewModels/PlayerCoordinator.swift", askedIn: [
                // Alone before the next account's access is stored, and as the
                // first step of the leaving.
                "Sources/Providers/ServerLeaving.swift": [".endPlayback(ownedBy: owns, replaced: replaced)", ".endPlayback(ownedBy: owns, replaced: replaced)"],
                "Sources/Providers/LocalProvider.swift": [".endPlayback(ownedBy: { $0 == itemId }, caller: \"its title was removed\")"],
            ]),
            OneDecision("ContinueRowsWriter.forgetServer(", in: "Sources/Providers/ContinueRowsWriter.swift", askedIn: [
                "Sources/Providers/ServerLeaving.swift": ["ContinueRowsWriter.forgetServer(owns, allRows: allRows)"],
                // Another account of the sync takes the device, with every title.
                "Sources/ViewModels/PlayerCoordinator.swift": ["ContinueRowsWriter.forgetServer({ _ in true }, allRows: true)"],
            ]),
            OneDecision("ServerLeaving.forget(", in: "Sources/Providers/ServerLeaving.swift", askedIn: [
                "Sources/Providers/JellyfinProvider.swift": ["ServerLeaving.forget(ItemNamespace.isJellyfin, covers: .jellyfin, replaced: true, player: player)"],
                "Sources/Providers/SubsonicProvider.swift": ["ServerLeaving.forget(ItemNamespace.isSubsonic, covers: .subsonic, replaced: true, player: player)"],
                "Sources/ViewModels/AuthViewModel.swift": ["ServerLeaving.forget(ItemNamespace.isAudiobookshelf, covers: .audiobookshelf, allRows: true, replaced: replaced, player: player)"],
            ]),
            // Another user at the same address is another account.
            OneDecision("ServerAddressSwitch.isAccountSwitch(", in: "Sources/Models/ServerAddressSwitch.swift", askedIn: [
                "Sources/Models/AddressMoves.swift": ["ServerAddressSwitch.isAccountSwitch(fromAddress: old, fromUser: former, toAddress: old, toUser: user)"],
                "Sources/Models/AccountStamp.swift": ["ServerAddressSwitch.isAccountSwitch(fromAddress: server, fromUser: user, toAddress: server, toUser: present)"],
                "Sources/Networking/GPodderSync.swift": ["ServerAddressSwitch.isAccountSwitch(fromAddress: AppStorageKeys.gpodderServerURLValue, fromUser: AppStorageKeys.gpodderUsernameValue, toAddress: newURL, toUser: newUser)"],
                "Sources/Providers/JellyfinProvider.swift": [
                    "ServerAddressSwitch.isAccountSwitch(fromAddress: AppStorageKeys.jellyfinServerURLValue, fromUser: storedUser, toAddress: newURL, toUser: newUser ?? storedUser)",
                    "ServerAddressSwitch.isAccountSwitch(fromAddress: builtFor, fromUser: builtUser, toAddress: AppStorageKeys.jellyfinServerURLValue, toUser: AppStorageKeys.jellyfinUsernameValue)",
                    "ServerAddressSwitch.isAccountSwitch(fromAddress: builtFor, fromUser: builtUser, toAddress: AppStorageKeys.jellyfinServerURLValue, toUser: AppStorageKeys.jellyfinUsernameValue)",
                    "ServerAddressSwitch.isAccountSwitch(fromAddress: AppStorageKeys.jellyfinServerURLValue, fromUser: AppStorageKeys.jellyfinUsernameValue, toAddress: client.serverURL, toUser: signed.userName)",
                ],
                "Sources/Networking/FormSecret.swift": ["ServerAddressSwitch.isAccountSwitch(fromAddress: stored, fromUser: fromUser, toAddress: new, toUser: toUser)"],
                "Sources/Models/MusicPageState.swift": ["ServerAddressSwitch.isAccountSwitch(fromAddress: before.address, fromUser: before.user, toAddress: now.address, toUser: now.user)"],
                "Sources/Providers/SubsonicProvider.swift": ["ServerAddressSwitch.isAccountSwitch(fromAddress: AppStorageKeys.subsonicServerURLValue, fromUser: storedUser, toAddress: newURL, toUser: newUser ?? storedUser)"],
            ]),
            // Every question about another device's claim names this device's own
            // last one, else the own claim read back counts as foreign.
            OneDecision("PlaybackClaimRules.hintClaim(", in: "Sources/Models/PlaybackClaim.swift", askedIn: [
                "Sources/Networking/PlaybackClaimSync.swift": ["PlaybackClaimRules.hintClaim(claim: current, ownDeviceId: ownDeviceId, ownLast: lastOwnClaim, nowMs: now())"],
                "Sources/Views/PlayingNow.swift": ["PlaybackClaimRules.hintClaim( claim: PlaybackClaimSync.shared.hint, ownDeviceId: SyncHistoryStore.deviceId, ownLast: PlaybackClaimSync.shared.lastOwnClaim, nowMs: nowMs)"],
            ]),
            OneDecision("PlaybackClaimRules.miniPlayAction(", in: "Sources/Models/PlaybackClaim.swift", askedIn: [
                "Sources/ViewModels/PlayerCoordinator.swift": ["PlaybackClaimRules.miniPlayAction( claim: PlaybackClaimSync.shared.hint, ownDeviceId: SyncHistoryStore.deviceId, ownLast: PlaybackClaimSync.shared.lastOwnClaim, ownItemId: viewModel.item?.id, isPlaying: viewModel.isPlaying, nowMs: Date().timeIntervalSince1970 * 1000)"],
            ]),
        ]

        @Test("a decision of the listening state falls in its one function, and its surfaces ask it", arguments: decisions.map(\.call))
        func theDecisionHasOneHome(_ call: String) throws {
            for decision in Self.decisions where decision.call == call { try Fence.decision(decision, in: Tree.shared.shipped()) }
        }
    }

    /// Up Next holds the chapter that plays now; who shows the list or picks
    /// from it reads the form without it.
    @Suite struct ShownQueueFenceTests {
        /// The readers of the shown list, each with the form it asks and how
        /// often at least. The car hears a change in two signals: one for its
        /// lists, one for the player's extras.
        static let readers: [(path: String, form: String, times: Int)] = [
            ("Sources/Views/PlayQueueView.swift", "queue.shownIds", 1),
            ("Sources/Views/HomeView.swift", "queue.shownIds", 1),
            ("Sources/CarPlay/CarPlaySceneDelegate.swift", "queue.shownIds", 1),
            ("Sources/CarPlay/CarPlaySceneDelegate.swift", "queue.shownChanges", 2),
            ("Sources/ViewModels/PlayerCoordinator.swift", "orders.shownIds", 1),
            ("Sources/Providers/PlayQueue.swift", "shownIds.prefix(", 1),
        ]
        /// Views that ask the whole list, and what for.
        static let whole = ["Sources/Views/ChapterChainButton.swift": "the last chapter added may be the one that plays"]

        static func findings(_ files: [TreeFile]) throws -> [String] {
            var out = try readers.filter { try files.at($0.path).code.components(separatedBy: $0.form).count - 1 < $0.times }
                .map { "\($0.path) does not read \($0.form)" }
            out += files.filter { ($0.path.hasPrefix("Sources/Views/") || $0.path.hasPrefix("Sources/CarPlay/")) && whole[$0.path] == nil }
                .filter { file in ["queue.ids", "queue.$ids", "queue.$running", "PlayQueue.shared.ids"].contains { file.code.contains($0) } }
                .map { "\($0.path) reads the whole queue, the running entry with it" }
            out += try whole.keys.filter { try !files.at($0).code.contains("queue.ids") }.map { "\($0) reads the whole queue no longer" }
            return out.sorted()
        }

        @Test("who shows Up Next or picks from it reads the list without the chapter that plays")
        func theShownList() throws {
            let files = try Tree.shared.shipped()
            var offenders = [TreeFile(path: "Sources/Views/Stranger.swift", text: "ForEach(queue.ids, id: \\.self) {}")]
            offenders += try Self.whole.keys.map { try files.at($0).replacing("queue.ids", with: "queue.shownIds") }
            offenders += try Self.readers.map { try files.at($0.path).replacing($0.form, with: "fixed") }
            try Fence.wholeSet(files, offenders: offenders, rule: Self.findings)
        }
    }

    /// The chapter form is spelled in the namespace alone; a chapter goes
    /// into Up Next, never into a playlist; the chain that put a whole book
    /// into Up Next is gone.
    @Suite struct ChapterFormFenceTests {
        static let namespace = "Sources/Models/ItemNamespace.swift"
        static let builders: Set<String> = [namespace, "Sources/Models/ChapterEntryRules.swift",
                                            "Sources/Providers/PlayQueue.swift", "Sources/ViewModels/PlayerCoordinator.swift"]

        static func form(_ file: TreeFile) -> [String] {
            var out: [String] = []
            if file.path != namespace, file.code.contains("\"chapter:") || file.code.contains("\"chapters:") {
                out.append("spells the chapter form")
            }
            if builders.contains(file.path) != file.code.contains("chapterEntryId(") {
                out.append(builders.contains(file.path) ? "builds no chapter entry and needs no exception" : "builds a chapter entry")
            }
            // The menu of an offered chapter closes the way into a playlist.
            for call in file.squeezed.components(separatedBy: "CatalogQueueButtons(itemId: offered").dropFirst()
            where !call.prefix(80).contains("offersPlaylist: false") {
                out.append("offers a chapter for a playlist")
            }
            return out
        }

        @Test("the chapter form is spelled in the namespace, entries are built in the queue and the coordinator, and no playlist takes one")
        func theFormHasOneHome() throws {
            let path = "Sources/Views/Stranger.swift"
            try Fence.eachFile(Tree.shared.shipped(), offenders: [
                TreeFile(path: path, text: "if id.hasPrefix(\"chapter:\") {}"),
                TreeFile(path: path, text: "if id.hasPrefix(\"chapters:\") {}"),
                TreeFile(path: path, text: "ItemNamespace.chapterEntryId(bookId: id, startMs: 0)"),
                TreeFile(path: path, text: "CatalogQueueButtons(itemId: offered)"),
                TreeFile(path: "Sources/Providers/PlayQueue.swift", text: ""),
            ], rule: Self.form)
        }

        /// The radio logo service has a `ChainOutcome` of its own; only the
        /// chapter type counts, qualified or declared in its file.
        static func chainLeftovers(in file: TreeFile) -> [String] {
            var found = ["enqueueChain(", "chainRefusal(", "ChapterEntryRules.ChainOutcome",
                         "\"This book already waits in Up Next.\"", "\"This book cannot go into Up Next.\""]
                .filter { file.text.contains($0) }
            if file.name == "ChapterEntryRules.swift", file.text.contains("enum ChainOutcome") { found.append("enum ChainOutcome") }
            return found
        }

        @Test("the chain to a book's end is gone: no call, no outcome, no sentence")
        func theChainIsGone() throws {
            let files = try Tree.shared.sources() + [Tree.shared.file("Sources/Localizable.xcstrings")]
            Fence.eachFile(files, offenders: [
                TreeFile(path: "Sources/Models/ChapterEntryRules.swift", text: "nonisolated enum ChapterEntryRules {\n    enum ChainOutcome: Equatable {}\n}"),
                TreeFile(path: "Sources/Providers/PlayQueue.swift", text: "func enqueueChain(bookId: String) {}"),
                TreeFile(path: "Sources/Providers/PlayQueue.swift", text: "-> ChapterEntryRules.ChainOutcome { .queued }"),
                TreeFile(path: "Sources/Localizable.xcstrings", text: "\"This book already waits in Up Next.\" : {"),
            ], rule: Self.chainLeftovers)
        }

        @Test("the outcome of the radio logo service is not the chain's")
        func theLogoOutcomePasses() {
            let logo = TreeFile(path: "Sources/Networking/RadioLogoService.swift",
                                text: "nonisolated enum ChainOutcome: Sendable {}\nfunc booking(_ outcome: ChainOutcome) {}")
            #expect(Self.chainLeftovers(in: logo).isEmpty)
        }
    }
}
