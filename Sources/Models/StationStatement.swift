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
        guard case .data(let data) = value,
              let station = try? JSONDecoder().decode(RadioStation.self, from: data) else { return .unreadable }
        return .station(station)
    }
}

/// What a synced statement about the chosen stream of a station says.
nonisolated enum VariantStatement: Equatable {
    case stream(String)
    case tombstone
    case unreadable

    /// No value is a tombstone. A value of another kind, or one this build
    /// cannot read, says nothing: the choice here stays as it is.
    static func read(_ entry: UserChoiceEntry) -> VariantStatement {
        if entry.unknownKind { return .unreadable }
        guard let value = entry.value else { return .tombstone }
        guard case .string(let url) = value else { return .unreadable }
        return .stream(url)
    }
}
