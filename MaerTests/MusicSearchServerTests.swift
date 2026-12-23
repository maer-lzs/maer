// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
import UIKit
@testable import Maer

/// Which music server: the search can be narrowed under
/// music to one of the two servers, by the source of the hit.
@MainActor
struct MusicSearchServerTests {
    @Test("without a choice every hit stays, with a choice only the hits of this server, by identifier")
    func narrowingByTheHitsServer() {
        for id in ["sub:song:1", "jf:song:1", "freecatalog:jamendo:1"] {
            #expect(MusicSourceRule.keeps(id, chosen: nil), "\(id)")
        }
        #expect(MusicSourceRule.keeps("jf:song:1", chosen: .jellyfin))
        #expect(!MusicSourceRule.keeps("sub:song:1", chosen: .jellyfin))
        #expect(MusicSourceRule.keeps("sub:song:1", chosen: .subsonic))
        #expect(!MusicSourceRule.keeps("freecatalog:jamendo:1", chosen: .subsonic),
                "a hit no music server holds is not that server's")
    }

    @Test("the row exists only with two music servers, in their order and with the name of the capsule")
    func choicesOnlyWithTwoServers() {
        let names = ["sub": "Navidrome", "jf": "Jellyfin"]
        #expect(MusicSourceRule.searchChoices(serving: .one(.jellyfin), active: [.jellyfin], names: names).isEmpty)
        #expect(MusicSourceRule.searchChoices(serving: .both, active: [.subsonic, .jellyfin], names: names)
                == [MusicServerChoice(server: .subsonic, name: "Navidrome"),
                    MusicServerChoice(server: .jellyfin, name: "Jellyfin")])
        #expect(MusicSourceRule.searchChoices(serving: .both, active: [.subsonic, .jellyfin], names: ["jf": "Jellyfin"])
                == [MusicServerChoice(server: .jellyfin, name: "Jellyfin")],
                "a server without a name is not offered under a guess")
        #expect(MusicSourceRule.Server.subsonic.providerId == "sub")
        #expect(MusicSourceRule.Server.jellyfin.providerId == "jf")
    }

    @Test("No empty row while the search runs; afterwards that of the library or that of the one server")
    func noEmptyLineWhileSearching() {
        func line(library: Bool, shown: Bool, narrowed: Bool, searching: Bool, failed: Bool = false) -> SearchEmptyLine? {
            SearchEmptyLine.of(libraryEmpty: library, shownEmpty: shown, narrowed: narrowed,
                               searching: searching, allSourcesFailed: failed)
        }
        // The narrowed server has not answered yet, then answers with nothing.
        #expect(line(library: false, shown: true, narrowed: true, searching: true) == nil,
                "no line while the server may still bring a hit")
        #expect(line(library: false, shown: true, narrowed: true, searching: false) == .server)
        // The whole library, the same transition.
        #expect(line(library: true, shown: true, narrowed: false, searching: true) == nil)
        #expect(line(library: true, shown: true, narrowed: false, searching: false) == .library)
        #expect(line(library: true, shown: true, narrowed: true, searching: false) == .library,
                "an empty library is said as the library's, not as one server's")
        #expect(line(library: false, shown: false, narrowed: false, searching: false) == nil, "hits stand, no line")
        #expect(line(library: false, shown: false, narrowed: true, searching: false) == nil, "the server has hits")
        #expect(line(library: true, shown: true, narrowed: true, searching: false, failed: true) == nil,
                "a failure has its own page")
    }

    private static let both = [MusicServerChoice(server: .subsonic, name: "Navidrome"),
                               MusicServerChoice(server: .jellyfin, name: "Jellyfin")]

    @Test("the search is narrowed only under music and while the picked server is offered; the choice shows with a query and two servers")
    func theChoiceHoldsOnlyUnderMusic() {
        for scope in SearchScope.allCases {
            let isMusic = scope == .music
            #expect(MusicSourceRule.searchChoice(.jellyfin, scope: scope, among: Self.both) == (isMusic ? .jellyfin : nil), "\(scope)")
            #expect(MusicSourceRule.offersSearchChoice(scope: scope, isQueryActive: true, among: Self.both) == isMusic, "\(scope)")
        }
        #expect(MusicSourceRule.searchChoice(nil, scope: .music, among: Self.both) == nil)
        #expect(MusicSourceRule.searchChoice(.jellyfin, scope: .music, among: [Self.both[0]]) == nil,
                "a server that stopped serving music still narrows")
        #expect(!MusicSourceRule.offersSearchChoice(scope: .music, isQueryActive: false, among: Self.both))
        #expect(!MusicSourceRule.offersSearchChoice(scope: .music, isQueryActive: true, among: [Self.both[0]]))
    }

    @Test("a narrowed page keeps the hits of the server by their identifier, and no empty section")
    func aNarrowedPageKeepsTheServersHits() {
        func hit(_ id: String, _ title: String) -> SearchResult {
            SearchResult(id: id, kind: .album, title: title, subtitle: nil, coverURL: nil)
        }
        let sections = [
            GlobalSearchModel.Section(kind: .album, results: [hit("sub:album:1", "Jellyfin Live"), hit("jf:album:1", "A"), hit("jam:1", "B")]),
            GlobalSearchModel.Section(kind: .artist, results: [hit("sub:artist:1", "C")]),
        ]
        #expect(SearchScreen.narrowed(sections, to: nil) == sections)
        let narrowed = SearchScreen.narrowed(sections, to: .jellyfin)
        #expect(narrowed.map(\.kind) == [.album], "a section without a hit of the server still stands")
        #expect(narrowed.flatMap(\.results).map(\.id) == ["jf:album:1"], "not the hit's id decides")
    }

    /// In a row the last choice ran past the edge at AX3, findable only by
    /// scrolling.
    @Test("at large text the choices stand one below the other, at the usual size in one line")
    func theChoicesStackAtLargeText() {
        func height(_ servers: [MusicServerChoice], _ size: DynamicTypeSize) -> CGFloat {
            UIHostingController(rootView: MusicServerRow(servers: servers, chosen: nil) { _ in }.environment(\.dynamicTypeSize, size))
                .sizeThatFits(in: CGSize(width: 340, height: CGFloat.greatestFiniteMagnitude)).height
        }
        #expect(height(Self.both, .accessibility3) > height([Self.both[0]], .accessibility3), "the choices stand in one line")
        #expect(height(Self.both, .large) == height([Self.both[0]], .large))
    }
}
#endif
