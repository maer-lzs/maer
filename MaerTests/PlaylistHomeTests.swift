// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Maer

/// Where a device playlist stands (`PlaylistHome`): by what it holds.
struct PlaylistHomeTests {
    private static func home(_ ids: [String], form: ProgressMark.StartedForm? = nil) -> PlaylistHome {
        PlaylistHome.of(itemIds: ids, isRoutine: ids.contains(where: ItemNamespace.isRoutineRule)) { _ in form }
    }

    @Test("each kind has its place: music in the music tab, podcasts at podcasts, audiobooks in the library")
    func eachKindHasItsPlace() {
        #expect(Self.home(["sub:song:1", "jf:album:2"]) == .music)
        #expect(Self.home(["rss:feed:ep1", "abspod:lib:ep2"]) == .podcasts)
        #expect(Self.home(["li_book1", "local:file", "jf:book:3", "lv:42"]) == .library)
    }

    @Test("mixed, radio and an unknown kind sit on Start, a routine always")
    func mixedListsStandOnStart() {
        #expect(Self.home(["sub:song:1", "rss:feed:ep1"]) == .start)
        #expect(Self.home(["li_book1", "rss:feed:ep1"]) == .start)
        #expect(Self.home(["radio:station"]) == .start)
        #expect(Self.home(["weird:thing"]) == .start)
        #expect(Self.home(["rss:feed:ep1", "rule:newest:feed"]) == .start, "a routine")
        #expect(PlaylistHome.of(kinds: [.music], isRoutine: true) == .start)
    }

    @Test("an empty list stays in the music tab, where it is created")
    func anEmptyListStaysInMusic() {
        #expect(Self.home([]) == .music)
    }

    @Test("a catalog title follows its form: a reading is an audiobook, an album is music")
    func aCatalogTitleFollowsItsForm() {
        #expect(Self.home(["lv:42"]) == .library)
        #expect(Self.home(["jam:7"]) == .music)
        #expect(Self.home(["lva:x"], form: .album) == .music)
        #expect(Self.home(["lva:x"]) == .library)
    }

    @Test("the lists of a home are called routines while every one is a routine, else playlists")
    func thePageTakesTheSectionsName() {
        func list(_ ids: [String]) -> MaerPlaylists.Playlist {
            MaerPlaylists.Playlist(id: UUID().uuidString, name: "Test", updatedAt: 1, itemIds: ids)
        }
        let routine = list(["rule:newest:feed"]), mixed = list(["sub:song:1", "rss:feed:ep1"])
        #expect(PlaylistHome.title(of: [routine, routine]) == "Routines")
        #expect(PlaylistHome.title(of: [routine, mixed]) == "Playlists")
        #expect(PlaylistHome.title(of: [mixed]) == "Playlists")
        #expect(PlaylistHome.title(of: []) == "Playlists", "no list is no routine")
    }

    private enum Page: CaseIterable, Sendable {
        case library, podcasts, startOpenedEmpty, startAfterTheLastRoutine, startAfterTheLastMixedList

        var home: PlaylistHome {
            switch self {
            case .library: .library
            case .podcasts: .podcasts
            case .startOpenedEmpty, .startAfterTheLastRoutine, .startAfterTheLastMixedList: .start
            }
        }
        /// What the one list holds that goes while the page is open.
        var goes: [String]? {
            switch self {
            case .startAfterTheLastRoutine: ["rule:newest:feed"]
            case .startAfterTheLastMixedList: ["sub:song:1", "rss:feed:ep1"]
            case .library, .podcasts, .startOpenedEmpty: nil
            }
        }
        var name: String { self == .startAfterTheLastRoutine ? String(localized: "Routines") : String(localized: "Playlists") }
    }

    /// Tells when a view was drawn again after the lists changed.
    private struct Follower: View {
        @ObservedObject private var lists = MaerPlaylists.shared
        let drawn: () -> Void
        var body: some View {
            Color.clear.frame(height: 1).onChange(of: lists.playlists.count) { drawn() }
        }
    }

    @Test("the page of all playlists carries its name without a list, on Start the one it showed last",
          .timeLimit(.minutes(1)), arguments: Page.allCases)
    @MainActor private func thePageCarriesTheName(_ now: Page) async throws {
        let lists = MaerPlaylists.shared
        try #require(SharedRows.playlists(at: now.home).isEmpty, "the precondition: no list stands there")
        let list = now.goes.map { lists.create(name: "Goes", itemIds: $0) }
        defer { if let list { lists.delete(playlistId: list.id) } }
        let (changes, change) = AsyncStream.makeStream(of: Void.self)
        let page = NavigationStack {
            VStack {
                Follower { change.yield() }
                MaerPlaylistsPage(home: now.home, playerCoordinator: CoordinatorRig.make(provider: MockProvider()))
            }
        }
        try await DrawnSurface.inWindow(page, size: CGSize(width: 400, height: 800)) { window in
            if let list {
                await Self.waitForTitle(now.name, in: window)
                try #require(Self.title(in: window) == now.name, "the precondition: the page is named after its list")
                lists.delete(playlistId: list.id)
                for await _ in changes { break }
                await Self.turns(of: window)
            } else {
                await Self.waitForTitle(now.name, in: window)
            }
            #expect(Self.title(in: window) == now.name)
        }
    }

    @MainActor private static func title(in window: UIWindow) -> String {
        DrawnSurface.views(UINavigationBar.self, in: window).compactMap { $0.topItem?.title }.first { !$0.isEmpty } ?? ""
    }

    /// Until the title stands, five seconds at the most.
    @MainActor private static func waitForTitle(_ name: String, in window: UIWindow) async {
        let clock = ContinuousClock()
        let end = clock.now + .seconds(5)
        while title(in: window) != name, clock.now < end { await turns(of: window) }
    }

    /// The turns of the main queue in which a change of a view reaches the
    /// navigation bar.
    @MainActor private static func turns(of window: UIWindow) async {
        for _ in 0..<20 {
            window.layoutIfNeeded()
            await withCheckedContinuation { turn in DispatchQueue.main.async { turn.resume() } }
        }
    }

    @Test("a list whose content changes moves along")
    func aListMovesWithItsContent() {
        var ids = ["rss:feed:ep1"]
        #expect(Self.home(ids) == .podcasts)
        ids.append("sub:song:1")
        #expect(Self.home(ids) == .start, "a song joined the episodes")
        ids.removeFirst()
        #expect(Self.home(ids) == .music, "only the song is left")
        ids.removeAll()
        #expect(Self.home(ids) == .music, "emptied")
    }
}
#endif
