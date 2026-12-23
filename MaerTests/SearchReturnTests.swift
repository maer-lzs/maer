// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Back from an author, a series or a group of the books tab, opened from
/// the search, leads into the search with its query and results; any other
/// push from the search closes it.
struct SearchReturnTests {
    @Test("any other way out of the search closes it")
    func anyOtherPushCloses() {
        var search = SearchReturn()
        #expect(search.pathChanged(from: 0, to: 1, showing: true) == .close)
        #expect(search.pathChanged(from: 1, to: 0, showing: false) == .none, "a closed search came back")
    }

    @Test("a page of the audiobooks sets the search aside; a book from there and back leads first to the page, then into the search")
    func aBooksPageStepsAsideAndComesBack() {
        var search = SearchReturn()
        search.opensPage()
        #expect(search.pathChanged(from: 0, to: 1, showing: true) == .stepAside)
        #expect(search.pathChanged(from: 1, to: 2, showing: false) == .none, "the book from the page")
        #expect(search.pathChanged(from: 2, to: 1, showing: false) == .none, "back from the book is the page, not the search")
        #expect(search.pathChanged(from: 1, to: 0, showing: false) == .comeBack)
        // The opening was taken by its push: the next push closes again.
        #expect(search.pathChanged(from: 0, to: 1, showing: true) == .close)
    }

    @Test("after a forget the search does not come back")
    func forgottenComesNotBack() {
        var search = SearchReturn()
        search.opensPage()
        #expect(search.pathChanged(from: 0, to: 1, showing: true) == .stepAside)
        search.forget()
        #expect(search.pathChanged(from: 1, to: 0, showing: false) == .none)
    }

    /// Home, a tap on a tab and a new search set the stack to its root too,
    /// and the depth falls as on the way back. They are no way back: the one
    /// place that sets a root forgets the search set aside, however deep the
    /// stack was.
    @Test("a jump to the root does not bring back a search that was set aside", arguments: [1, 2, 5])
    func aJumpToTheRootForgetsTheSearch(_ depth: Int) {
        var search = SearchReturn()
        search.opensPage()
        #expect(search.pathChanged(from: 0, to: 1, showing: true) == .stepAside)
        if depth > 1 { #expect(search.pathChanged(from: 1, to: depth, showing: false) == .none) }
        search.forget()
        #expect(search.pathChanged(from: depth, to: 0, showing: false) == .none, "the search came back by itself")
        #expect(search.pathChanged(from: 0, to: 1, showing: true) == .close, "the next push is a new way out")
    }

    @Test("the page opens from the state the search was in, and returns there")
    func comesBackAtItsOwnDepth() {
        var search = SearchReturn()
        search.opensPage()
        #expect(search.pathChanged(from: 2, to: 3, showing: true) == .stepAside)
        #expect(search.pathChanged(from: 3, to: 2, showing: false) == .comeBack)
    }
}
#endif
