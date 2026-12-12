// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Fields of a synced document this build does not know, kept as they
/// arrived so they are written back unchanged.
/// The wires that pass them carry different values: the key-value store
/// holds property list values (a date, data, no null), a CloudKit record
/// holds JSON (a null, no date). So each field is kept in the form of every
/// wire that can carry it, and a wire writes only what it can hold: a null
/// never reaches the key-value store, a date never reaches a record.
nonisolated struct PassedFields: Sendable, Equatable {
    /// The wire a list is written to.
    enum Wire: Sendable { case keyValue, record }

    /// The fields JSON can carry, with sorted keys; nil when there are none.
    private let json: Data?
    /// The fields a property list can carry, binary; nil when there are none.
    private let plist: Data?

    init(_ fields: [String: Any] = [:]) {
        self.init(json: fields, plist: fields)
    }

    private init(json fieldsForJSON: [String: Any], plist fieldsForPlist: [String: Any]) {
        let forJSON = fieldsForJSON.filter { JSONSerialization.isValidJSONObject([$0.key: $0.value]) }
        let forPlist = fieldsForPlist.filter { PropertyListSerialization.propertyList([$0.key: $0.value], isValidFor: .binary) }
        // bearable, because only values JSON accepts are left; a failure keeps no fields, as before this type
        json = forJSON.isEmpty ? nil : try? JSONBody.data(forJSON, options: [.sortedKeys])
        // bearable, because only values a property list accepts are left; a failure keeps no fields, as before this type
        plist = forPlist.isEmpty ? nil : try? PropertyListSerialization.data(fromPropertyList: forPlist, format: .binary, options: 0)
    }

    /// The fields the wire can carry, as they arrived.
    func fields(for wire: Wire) -> [String: Any] {
        switch wire {
        case .record:
            guard let json else { return [:] }
            // bearable, because the bytes were written by the init above from a valid object
            return ((try? JSONSerialization.jsonObject(with: json)) as? [String: Any]) ?? [:]
        case .keyValue:
            guard let plist else { return [:] }
            // bearable, because the bytes were written by the init above from a valid property list
            return ((try? PropertyListSerialization.propertyList(from: plist, format: nil)) as? [String: Any]) ?? [:]
        }
    }

    var isEmpty: Bool { json == nil && plist == nil }

    /// These fields, with the other side's added where this side has none,
    /// wire by wire.
    func supplemented(by other: PassedFields) -> PassedFields {
        guard !other.isEmpty else { return self }
        return PassedFields(json: fields(for: .record).merging(other.fields(for: .record)) { mine, _ in mine },
                            plist: fields(for: .keyValue).merging(other.fields(for: .keyValue)) { mine, _ in mine })
    }

    /// Equal when every wire would write the same fields. The binary
    /// property list does not order its keys, so that side compares values.
    static func == (lhs: PassedFields, rhs: PassedFields) -> Bool {
        lhs.json == rhs.json
            && NSDictionary(dictionary: lhs.fields(for: .keyValue)).isEqual(to: rhs.fields(for: .keyValue))
    }
}
