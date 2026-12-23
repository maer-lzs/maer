// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
@testable import Maer

/// An author hit in search opens the books of that author. The field it
/// has to match carries two shapes: the same person written the other way
/// round, and several people in one field.
struct AuthorMatchTests {
    @Test("The same person, written the other way round: surname, first name matches first name surname")
    func swappedNameIsTheSamePerson() {
        #expect(AuthorMatch.field("Tolkien, J. R. R.", names: "J. R. R. Tolkien"))
        #expect(AuthorMatch.field("J. R. R. Tolkien", names: "Tolkien, J. R. R."))
        #expect(AuthorMatch.field("Döblin, Alfred", names: "Alfred Doblin"), "folded diacritics")
        #expect(!AuthorMatch.field("Tolkien, Christopher", names: "J. R. R. Tolkien"))
    }

    @Test("Several people in one field: a safe separator splits, a comma never")
    func severalPeopleInOneField() {
        #expect(AuthorMatch.field("Neil Gaiman & Terry Pratchett", names: "Terry Pratchett"))
        #expect(AuthorMatch.field("Neil Gaiman; Terry Pratchett", names: "Neil Gaiman"))
        #expect(AuthorMatch.field("Grimm und Grimm", names: "Grimm"))
        // The comma stays undivided: "Tolkien, J. R. R." would fall apart
        // into two people, and which of the two shapes a comma means is
        // not decidable without measured data. Named limit.
        #expect(AuthorMatch.people(in: "Tolkien, J. R. R.") == ["Tolkien, J. R. R."])
        #expect(AuthorMatch.people(in: "A & B").count == 2)
    }

    @Test("The form: folded, without punctuation, without double spaces; empty matches nothing")
    func normalisationAndEmptiness() {
        #expect(AuthorMatch.normalized("  J.  R. R.  Tolkien ") == "j r r tolkien")
        #expect(AuthorMatch.forms(of: "Tolkien, J. R. R.").contains("j r r tolkien"))
        #expect(!AuthorMatch.field(nil, names: "Tolkien"))
        #expect(!AuthorMatch.field("", names: "Tolkien"))
        #expect(!AuthorMatch.field("Tolkien", names: ""))
        #expect(!AuthorMatch.field("Tolkien", names: "."), "punctuation alone names nobody")
    }

    @Test("An author and a series hit open their page of the library, every other hit goes to the caller", .ownStores)
    @MainActor func searchPushesTheLibraryRoute() {
        var pages: [LibraryListRoute] = []
        var opened: [String] = []
        let screen = SearchScreen(
            libraryViewModel: LibraryViewModel(provider: MockProvider(), database: OwnDatabase.make()),
            model: GlobalSearchModel(providers: { [] }, catalog: { _, _ in [] }),
            playerCoordinator: CoordinatorRig.make(provider: MockProvider()),
            scope: .constant(.library),
            onOpen: { opened.append($0.id) },
            onOpenLibraryPage: { pages.append($0) })
        screen.choose(SearchResult(id: "author:Tolkien", kind: .author, title: "J. R. R. Tolkien"))
        screen.choose(SearchResult(id: "series:Ring", kind: .series, title: "Der Herr der Ringe"))
        #expect(pages == [.author("J. R. R. Tolkien"), .series("Der Herr der Ringe")])
        #expect(opened.isEmpty)
        let others = SearchResult.Kind.allCases.filter { $0 != .author && $0 != .series }
        for kind in others { screen.choose(SearchResult(id: kind.rawValue, kind: kind, title: "T")) }
        #expect(opened == others.map(\.rawValue))
        #expect(pages.count == 2, "a hit of another kind opens a page of the library")
    }
}
#endif
