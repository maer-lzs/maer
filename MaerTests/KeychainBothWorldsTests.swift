// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Security
@testable import Maer

/// The keychain door addresses items in TWO worlds: the local one and the
/// iCloud keychain. Every query that names an item must say which worlds
/// it means, or it means "local only" by Apple's default.
///
/// Three of the four calls in the door said it and wrote down why. `save`
/// did not, and both halves of it went wrong: its clearing left a
/// synchronized twin standing, and its add then met that twin, answered
/// `errSecDuplicateItem` and wrote nothing, while the status was dropped.
/// A person changing a feed password changed nothing and was told nothing.
///
/// What a save leaves is asked of the case's own keychain and of the
/// system's: that the system keeps two items of one account, refuses the
/// second and deletes only the world it is told is its behaviour, not ours.
@Suite(.ownStores)
struct KeychainBothWorldsTests {
    /// The worlds the item stands in: false on this device, true in the
    /// iCloud keychain.
    private func worlds(of key: String) throws -> [Bool] {
        try #require(KeychainStore.made(withPrefix: key), "the keychain could not be listed")[key, default: []].map(\.synchronizable)
    }

    /// Runs `body` on the system's keychain or on the case's own.
    private func on(system: Bool, _ body: () throws -> Void) rethrows {
        try KeychainCalls.$own.withValue(system ? nil : KeychainCalls.own, operation: body)
    }

    @Test("a second save lands even if the entry is in the iCloud keychain", arguments: [true, false])
    func theSecondWriteLands(system: Bool) throws {
        try on(system: system) {
            let key = "test.bothworlds.\(UUID().uuidString)"
            defer { KeychainStore.delete(forKey: key) }
            KeychainStore.save("first", forKey: key, synchronizable: true)
            try #require(try worlds(of: key) == [true], "the precondition: one item, and it travels")
            #expect(KeychainStore.save("second", forKey: key, synchronizable: true))
            #expect(KeychainStore.load(forKey: key) == "second", "the second change did not land")
            #expect(try worlds(of: key) == [true], "the second save laid an item beside the first")
        }
    }

    @Test("a save into the other world leaves no twin, and a delete reaches both worlds", arguments: [true, false], [true, false])
    func turningTravelOffLeavesNoTwin(travelledFirst: Bool, system: Bool) throws {
        try on(system: system) {
            let key = "test.bothworlds.off.\(UUID().uuidString)"
            defer { KeychainStore.delete(forKey: key) }
            KeychainStore.save("before", forKey: key, synchronizable: travelledFirst)
            try #require(try worlds(of: key) == [travelledFirst], "the precondition: one item in its world")
            KeychainStore.save("after", forKey: key, synchronizable: !travelledFirst)
            #expect(try worlds(of: key) == [!travelledFirst], "a twin stays in the world the item left")
            #expect(KeychainStore.load(forKey: key) == "after")
            KeychainStore.delete(forKey: key)
            #expect(try worlds(of: key).isEmpty, "an item outlived its delete")
        }
    }

    @Test("a write the keychain refuses says so, names its status and leaves the item before", arguments: [true, false])
    func aRefusedWriteSaysSo(travels: Bool) throws {
        let own = try #require(OwnStores.current)
        let key = "test.bothworlds.refused"
        KeychainStore.save("before", forKey: key, synchronizable: true)
        own.keychain.refuseWrites(errSecInteractionNotAllowed)
        #expect(!KeychainStore.save("after", forKey: key, synchronizable: travels), "a refused write said it held")
        #expect(KeychainStore.failedStatus(forKey: key) == errSecInteractionNotAllowed)
        #expect(KeychainStore.load(forKey: key) == "before", "a refused write took the item before")
    }
}
#endif
