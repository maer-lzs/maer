// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
@testable import Maer

/// Visible things that hold: a list with nothing to play is no
/// error, an unread sign-in is named as such, the mini player's second line is readable on glass, the offer
/// after a rule "next" sets the show in order, and the band of the widget
/// grows at an accessibility size.
@MainActor
struct VisibleDecidedTests {
    /// Runs from iOS 27 on, where the shortcut that starts a list exists.
    @Test("a list with nothing to play right now says so with the info sign; a list not on this device keeps the warning")
    @available(iOS 27, *)
    func nothingToPlayIsNoError() {
        let list = MaerPlaylists.Playlist(id: "l", name: "L", updatedAt: 1, itemIds: [])
        #expect(PlaylistStart.cause(for: .start(list), started: false) == .nothingYet)
        #expect(PlaylistStart.cause(for: .missing, started: false) == .unknown)
        // A list still being read has its own sentence and the info sign.
        #expect(PlaylistStart.cause(for: .wait, started: false) == .nothingYet)
    }

    @Test("an unread sign-in at the start is named as such, never with the placeholder host")
    func anUnreadSignInIsNamed() {
        var facts = SourceMapFacts()
        facts.absConnected = true
        facts.absServer = "https://example.invalid"
        facts.absAccessUnread = true
        #expect(facts.state(of: .audiobooks) == .accessUnread)
        facts.absAccessUnread = false
        facts.absServer = "https://books.example.org"
        #expect(facts.state(of: .audiobooks) == .connected(host: "books.example.org"))
    }

    /// That every text has a value in each language is held by
    /// `PlaylistSurfaceFenceTests`.
    @Test("the card's line of an unread sign-in has its words, in English and German")
    func theUnreadLineHasItsWords() throws {
        var facts = SourceMapFacts()
        facts.absConnected = true
        facts.absAccessUnread = true
        #expect(SourceMapCard.stateLine(.audiobooks, facts: facts) == Text("Sign-in will be read once the iPhone is unlocked"))
        let german = try #require(Bundle.main.path(forResource: "de", ofType: "lproj").flatMap(Bundle.init(path:)))
        let words = "Sign-in will be read once the iPhone is unlocked"
        #expect(german.localizedString(forKey: words, value: nil, table: nil) == "Anmeldung wird gelesen, sobald das iPhone entsperrt ist")
    }

    /// WCAG contrast of the second line against the bar's own ground, in
    /// both appearances; the system's grey stays below it.
    @Test("the mini player's second line is readable: clearly stronger than the system's grey, in light and dark", arguments: [ColorScheme.light, .dark])
    func theSecondLineIsReadable(scheme: ColorScheme) throws {
        func distance(_ color: Color) throws -> Int {
            let ground = scheme == .light ? Color.white : Color.black
            let picture = try ViewPicture(Rectangle().fill(color).background(ground).environment(\.colorScheme, scheme), width: 4, height: 4)
            let base = try ViewPicture(ground.environment(\.colorScheme, scheme), width: 4, height: 4)
            return picture[1, 1].distance(to: base[1, 1])
        }
        let own = try distance(MiniBarSurface.secondLine), grey = try distance(.secondary)
        #expect(own >= 200, "the second line fades into the glass: \(own)")
        #expect(own > grey + 30, "the second line is no stronger than the system's grey: \(own), \(grey)")
    }

    @Test("the offer after a rule next sets the show in order; after newest it leaves the direction")
    func theOfferAfterNextIsInOrder() {
        #expect(RoutinePlayback.offerDirection(for: ["rule:next:2:abc"]) == .inOrder)
        #expect(RoutinePlayback.offerDirection(for: ["rule:newest:abc"]) == nil)
        #expect(RoutinePlayback.offerDirection(for: ["rss:abc:1"]) == nil)
    }

    @Test("at an accessibility size the band of the widget grows and its title takes two lines")
    func theBandGrows() {
        #expect(WidgetRows.bandCoverFraction(accessibilitySize: false) == 0.75)
        #expect(WidgetRows.bandCoverFraction(accessibilitySize: true) == 0.6)
        #expect(WidgetRows.bandTitleLines(accessibilitySize: false) == 1)
        #expect(WidgetRows.bandTitleLines(accessibilitySize: true) == 2)
    }
}
#endif
