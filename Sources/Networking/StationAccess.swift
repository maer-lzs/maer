// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The sign-in of a station whose address was entered with a name and a
/// password (`https://name:password@host/stream`).
nonisolated enum StationAccess {
    static func account(_ stationId: String) -> String { "stationAuth." + stationId }

    /// The station as it is kept and sent, with its sign-in in the keychain.
    static func kept(_ station: RadioStation) -> RadioStation { station }

    /// The station as a statement of another device gives it.
    static func adopted(_ station: RadioStation) -> RadioStation { station }

    static func set(_ stationId: String, user: String, password: String) -> Bool { false }

    /// The headers of a stream of the station for one address; nil while
    /// the sign-in cannot be read.
    static func headers(for station: RadioStation, to url: URL) -> [String: String]? { [:] }

    /// The step of an update: the sign-ins of the stations kept before.
    /// `restate` gets every station whose statement went out with one.
    static func takeOut(defaults: UserDefaults = AppStorageKeys.store,
                        restate: (_ prefix: String, _ station: RadioStation) -> Void) {}
}
