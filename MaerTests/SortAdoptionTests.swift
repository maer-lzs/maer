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
@Suite(.serialized)
struct SortAdoptionTests {
    private func withSortDefaults(_ body: (LibraryViewModel, UserDefaults) -> Void) {
        let defaults = UserDefaults.standard
        let keys = [AppStorageKeys.librarySortOption, AppStorageKeys.libraryFilterOption, AppStorageKeys.librarySortAscending]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        let vm = LibraryViewModel(provider: LocalProvider.shared, database: OwnDatabase.make())
        vm.sortOption = .titel
        body(vm, defaults)
    }

    @Test("a kind and a direction that travelled together: the travelled direction stands")
    func theTravelledDirectionStands() {
        withSortDefaults { vm, defaults in
            defaults.set(SortOption.autor.rawValue, forKey: AppStorageKeys.librarySortOption)
            defaults.set(false, forKey: AppStorageKeys.librarySortAscending)
            vm.adoptTravelledSortState()
            #expect(vm.sortOption == .autor)
            #expect(vm.sortAscending == false, "the default of the kind went over the travelled direction")
            #expect(defaults.object(forKey: AppStorageKeys.librarySortAscending) as? Bool == false)
        }
    }

    @Test("the adoption tells the cloud no default direction")
    func noDefaultGoesToTheCloud() {
        withSortDefaults { vm, defaults in
            var notes: [(String, Any?)] = []
            vm.notesChoice = { notes.append(($0, $1)) }
            defaults.set(SortOption.autor.rawValue, forKey: AppStorageKeys.librarySortOption)
            defaults.set(false, forKey: AppStorageKeys.librarySortAscending)
            vm.adoptTravelledSortState()
            let directions = notes.filter { $0.0 == AppStorageKeys.librarySortAscending }.map { $0.1 as? Bool }
            #expect(!directions.contains(true), "the default direction of the kind went to the cloud: \(directions)")
        }
    }

    @Test("only a kind travelled: its default direction holds, as before")
    func onlyAKindTakesItsDefault() {
        withSortDefaults { vm, defaults in
            defaults.set(SortOption.zuletztGehoert.rawValue, forKey: AppStorageKeys.librarySortOption)
            defaults.removeObject(forKey: AppStorageKeys.librarySortAscending)
            vm.adoptTravelledSortState()
            #expect(vm.sortOption == .zuletztGehoert)
            #expect(vm.sortAscending == false)
        }
    }

    @Test("the person's choice of a kind still sets its default direction")
    func aChoiceSetsTheDefault() {
        withSortDefaults { vm, _ in
            vm.sortAscending = true
            vm.sortOption = .zuletztHinzugefuegt
            #expect(vm.sortAscending == false)
        }
    }
}
#endif
