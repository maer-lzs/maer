// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

// The few names of the layers above that files of `Sources/Models` call. A
// rule never gets here: each door stops the run and says why. That keeps the
// tests of this package away from the keychain of the Mac and from iCloud. A
// case that needs one of them belongs to the app's tests.

nonisolated private func outside(_ door: String) -> Never {
    fatalError("\(door) is outside the rules: hand the value in, or test this in the app")
}

nonisolated enum KeychainStore {
    static func save(_ value: String, forKey key: String) -> Bool { outside("KeychainStore.save") }
    static func load(forKey key: String) -> Secret? { outside("KeychainStore.load") }
    static func read(forKey key: String) -> KeychainRead { outside("KeychainStore.read") }
    @discardableResult
    static func delete(forKey key: String) -> Bool { outside("KeychainStore.delete") }
}

nonisolated enum KeychainRead: Equatable, Sendable {
    case value(Secret), missing, unreadable, undecodable
}

nonisolated enum StationAccess {
    static func list(_ given: [RadioStation], over there: [RadioStation],
                     standsElsewhere: (_ stationId: String) -> Bool) -> [RadioStation] {
        // The one part a rule reaches: a list without a station entered by hand.
        guard (given + there).contains(where: \.isManual) else { return given }
        outside("StationAccess.list")
    }
}

nonisolated enum ServerGate {
    static func keep(_ address: String) { outside("ServerGate.keep") }
}

/// Only the names count here: no key reaches a keychain.
nonisolated enum KeychainKey {
    static let podcastIndexSecret = "never-read"
    static let gpodderPassword = "never-read"
    static let subsonicPassword = "never-read"
    static let jellyfinPassword = "never-read"
    static let jellyfinToken = "never-read"
    static let maerSyncToken = "never-read"
}

@MainActor
final class UserChoiceCloudSync {
    static let shared = UserChoiceCloudSync()

    var ownerTurn: Int { outside("UserChoiceCloudSync") }
    func settles() -> Bool { outside("UserChoiceCloudSync") }
    func noteScalar(key: String, value: Any?) { outside("UserChoiceCloudSync") }
    func noteFavorite(_ station: RadioStation, added: Bool) { outside("UserChoiceCloudSync") }
    func noteManualStation(_ station: RadioStation, removed: Bool) { outside("UserChoiceCloudSync") }
    func noteVariant(key: String, streamURL: String?) { outside("UserChoiceCloudSync") }
    func noteRecentStation(_ station: RadioStation, removed: Bool) { outside("UserChoiceCloudSync") }
    func noteSearch(_ term: String, removed: Bool) { outside("UserChoiceCloudSync") }
    func noteSearchesCleared(_ terms: [String]) { outside("UserChoiceCloudSync") }
    func noteHidden(id: String, marker: Double?) { outside("UserChoiceCloudSync") }
}

/// Only the name counts: a rule listens for it, nobody here posts it.
nonisolated extension Notification.Name {
    static let userChoicesAdopted = Notification.Name("userChoicesAdopted")
}

/// The one case a rule reads: the status in an error of the server client.
enum APIError: Error {
    case http(Int, String)
}
