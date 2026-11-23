// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Which colour a surface carries, for the view of the type colours: a
/// media tab its own colour, Start, search and settings the neutral accent
/// (nil), the player the colour of what plays. Start in colour gives each
/// element the colour of its medium; a widget row the colour of its medium,
/// its heading neutral or the colour of its first entry.
struct SurfaceTintTests {
    @Test("the four media tabs carry their colour; Start, search and settings stay neutral")
    func tabs() {
        #expect(SurfaceTint.type(of: .tab(.audiobooks)) == .audiobooks)
        #expect(SurfaceTint.type(of: .tab(.podcasts)) == .podcasts)
        #expect(SurfaceTint.type(of: .tab(.music)) == .music)
        #expect(SurfaceTint.type(of: .tab(.radio)) == .radio)
        #expect(SurfaceTint.type(of: .tab(.home)) == nil)
        #expect(SurfaceTint.type(of: .search) == nil)
        #expect(SurfaceTint.type(of: .settings) == nil)
    }

    @Test("the player carries the colour of what plays, neutral when nothing does")
    func player() {
        #expect(SurfaceTint.type(of: .player(playing: .audiobooks)) == .audiobooks)
        #expect(SurfaceTint.type(of: .player(playing: .podcasts)) == .podcasts)
        #expect(SurfaceTint.type(of: .player(playing: nil)) == nil)
        #expect(SurfaceTint.type(of: .player(playing: .home)) == nil)
    }

    @Test("Start is neutral; in colour each element carries its medium, what has none stays neutral")
    func start() {
        #expect(SurfaceTint.type(of: .startElement(.podcasts)) == nil)
        #expect(SurfaceTint.type(of: .startElement(.podcasts), colourfulStart: true) == .podcasts)
        #expect(SurfaceTint.type(of: .startElement(.radio), colourfulStart: true) == .radio)
        #expect(SurfaceTint.type(of: .startElement(nil), colourfulStart: true) == nil)
    }

    @Test("a widget row carries its medium; the heading is neutral or takes the first entry's colour")
    func widget() {
        #expect(SurfaceTint.type(of: .widgetRow(.audiobooks)) == .audiobooks)
        #expect(SurfaceTint.type(of: .widgetRow(.podcasts)) == .podcasts)
        #expect(SurfaceTint.type(of: .widgetRow(nil)) == nil)
        #expect(SurfaceTint.type(of: .widgetHeading(first: .podcasts)) == nil)
        #expect(SurfaceTint.type(of: .widgetHeading(first: .podcasts), heading: .firstEntry) == .podcasts)
        #expect(SurfaceTint.type(of: .widgetHeading(first: nil), heading: .firstEntry) == nil)
    }
}
#endif
