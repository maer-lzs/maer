// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A start button that is offered whether or not a list holds something to
/// play now: a tap that starts nothing says so in the player's channel.
@MainActor
struct ListStartSaysTests {
    /// What a list whose show this device does not know is said to be.
    nonisolated enum Kind: CaseIterable, Sendable {
        case folder, routine

        var entry: String {
            switch self {
            case .folder: "show:unknown-here"
            case .routine: "rule:newest:unknown-here"
            }
        }
        var sentence: String {
            switch self {
            case .folder: String(localized: "This playlist has nothing to play right now.")
            case .routine: String(localized: "This routine picks nothing right now.")
            }
        }
    }

    @Test("a start that finds nothing to play says so, in order and shuffled", .ownStores,
          arguments: Kind.allCases, [false, true])
    func aStartWithNothingSaysSo(kind: Kind, shuffled: Bool) async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let store = MaerPlaylists(database: own.database())
        let list = store.create(name: "Runde", itemIds: [kind.entry])
        try #require(list.itemIds == [kind.entry], "the precondition: the list holds the entry")
        let notices = PlaybackNotices(ablage: Ablage(directory: own.file("notices")))
        let coordinator = CoordinatorRig.make(provider: MockProvider(), notices: notices)
        let started = await Reachability.$assumed.withValue(false) {
            await RoutinePlayback.startOrSay(list, in: store, on: coordinator, shuffled: shuffled)
        }
        #expect(!started && coordinator.activeItem == nil, "the precondition: nothing plays")
        #expect(notices.shown == .openFailed(kind.sentence, .nothingYet), "the tap says nothing")
        #expect(PlaylistPlaysStore.moments().isEmpty, "a start of nothing counts as heard")
    }

    @Test("a list that starts says nothing of the kind", .ownStores)
    func aListThatStartsStaysSilent() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let store = MaerPlaylists(database: own.database())
        // A catalogue id plays from itself, without a server.
        let list = store.create(name: "Abends", itemIds: ["jam:1"])
        let notices = PlaybackNotices(ablage: Ablage(directory: own.file("notices")))
        let coordinator = CoordinatorRig.make(provider: MockProvider(), notices: notices)
        let started = await RoutinePlayback.startOrSay(list, in: store, on: coordinator)
        #expect(started)
        #expect(!Kind.allCases.contains { notices.shown == .openFailed($0.sentence, .nothingYet) })
    }
}
#endif
