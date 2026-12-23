// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A sort kind and a direction that travelled together: setting the kind
/// wrote its default direction into storage and cloud first, and the
/// adoption then read that default instead of the direction that came.
@MainActor
@Suite(.ownStores)
struct SortAdoptionTests {
    /// A library sorted by title, ascending, which tells no cloud.
    private func unsorted() -> LibraryViewModel {
        let model = LibraryViewModel(provider: MockProvider(), database: OwnDatabase.make())
        model.notesChoice = { _, _ in }
        model.sortOption = .titel
        return model
    }

    /// What another device decided, as the cloud lays it into the settings.
    private func travelled(_ kind: SortOption, ascending: Bool?) {
        AppStorageKeys.set(kind.rawValue, for: AppStorageKeys.librarySortOption)
        AppStorageKeys.set(ascending, for: AppStorageKeys.librarySortAscending)
    }

    @Test("a kind and a direction that travelled together: the travelled direction stands")
    func theTravelledDirectionStands() {
        let model = unsorted()
        travelled(.autor, ascending: false)
        model.adoptTravelledSortState()
        #expect(model.sortOption == .autor)
        #expect(model.sortAscending == false, "the default of the kind went over the travelled direction")
        #expect(AppStorageKeys.exists(AppStorageKeys.librarySortAscending))
        #expect(!AppStorageKeys.bool(AppStorageKeys.librarySortAscending))
    }

    @Test("the adoption tells the cloud no default direction")
    func noDefaultGoesToTheCloud() {
        let model = unsorted()
        var notes: [(key: String, value: Any?)] = []
        model.notesChoice = { notes.append(($0, $1)) }
        travelled(.autor, ascending: false)
        model.adoptTravelledSortState()
        let directions = notes.filter { $0.key == AppStorageKeys.librarySortAscending }.map { $0.value as? Bool }
        #expect(directions == [false], "the default direction of the kind went to the cloud: \(directions)")
    }

    @Test("only a kind travelled: its default direction holds, as before")
    func onlyAKindTakesItsDefault() {
        let model = unsorted()
        travelled(.zuletztGehoert, ascending: nil)
        model.adoptTravelledSortState()
        #expect(model.sortOption == .zuletztGehoert)
        #expect(model.sortAscending == false)
    }

    @Test("the person's choice of a kind still sets its default direction")
    func aChoiceSetsTheDefault() {
        let model = unsorted()
        model.sortAscending = true
        model.sortOption = .zuletztHinzugefuegt
        #expect(model.sortAscending == false)
    }
}
#endif
