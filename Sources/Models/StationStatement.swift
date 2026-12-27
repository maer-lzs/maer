// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What a synced statement about a favourite or an own station says.
nonisolated enum StationStatement: Equatable {
    case station(RadioStation)
    case tombstone
    case unreadable

    /// No value is a tombstone. A value this build cannot read as a station
    /// says nothing: the local list stays as it is.
    static func read(_ value: UserChoiceValue?) -> StationStatement {
        guard let value else { return .tombstone }
        guard case .data(let data) = value, let station = asSent(data) else { return .unreadable }
        // An earlier build sends the address with its sign-in: it is not
        // taken over, and goes nowhere from here.
        return .station(StationSignIn.bare(station))
    }

    /// The station as it was sent, its address untouched.
    private static func asSent(_ data: Data) -> RadioStation? { try? JSONDecoder().decode(RadioStation.self, from: data) }

    /// The statements of a document whose station carries a sign-in in its
    /// address, as an earlier build sent them, each without it at its own
    /// time. A station that does not read is left alone, and so is one that
    /// `value` does not encode.
    static func bared(in blob: [String: Any], value: (RadioStation) -> UserChoiceValue?) -> [String: UserChoiceEntry] {
        let families = [UserChoiceCatalog.manualStationPrefix, UserChoiceCatalog.favoritePrefix, UserChoiceCatalog.recentStationPrefix]
        var out: [String: UserChoiceEntry] = [:]
        for (key, raw) in blob where families.contains(where: { key.hasPrefix($0) }) {
            // Only an address with a sign-in holds this sign: most stations are not decoded.
            guard let entry = UserChoiceEntry.from(plist: raw), case .data(let data)? = entry.value, data.range(of: Data("@".utf8)) != nil,
                  let station = asSent(data), ([station] + station.variantList).contains(where: { StationSignIn.of($0.streamURL) != nil }),
                  let bare = value(StationSignIn.bare(station)) else { continue }
            out[key] = UserChoiceEntry(value: bare, t: entry.t)
        }
        return out
    }
}

/// What a synced statement of one kind says: its value, a tombstone, or
/// nothing this build can read.
nonisolated enum ChoiceStatement<Value: Equatable>: Equatable {
    case value(Value)
    case tombstone
    case unreadable

    /// `kind` takes the value of the one kind the family holds. No value is
    /// a tombstone. A value of another kind, or an entry of a kind this build
    /// does not know, says nothing: what is here stays as it is.
    static func read(_ entry: UserChoiceEntry, _ kind: (UserChoiceValue) -> Value?) -> ChoiceStatement {
        if entry.unknownKind { return .unreadable }
        guard let value = entry.value else { return .tombstone }
        guard let read = kind(value) else { return .unreadable }
        return .value(read)
    }
}
