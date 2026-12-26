// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The shape of a list on the wire is written and read by one pair,
    /// `KeyValuePlaylistCarrier.payload(of:device:)` and `entry(from:)`. The
    /// three wires (key-value store, service, CloudKit) wrap it, and no other
    /// source spells the keys of the shape again.
    @Suite struct PlaylistShapeFenceTests {
        static let home = "Sources/Networking/PlaylistCarrier.swift"

        /// The keys of a list as the pair writes them.
        static let shapeKeys = ["added", "device", "items", "name", "nameUpdatedAt", "removed", "snapshots", "titles", "updatedAt"]

        /// Keys other sources use for a field of their own, each with where.
        static let sharedWords: [String: String] = [
            "device": "the device of a playback claim, a statistics record, a gpodder request and a sync service request",
            "name": "the device name of a playback claim, a Subsonic playlist request, a table name read from SQLite",
            "removed": "the removed address in the notice of known servers and its reader",
        ]

        /// How often each wire writes and reads through the pair.
        // STOCK WITHOUT SINGLE REASONS: a wire writes in one place and reads in
        // one place.
        /// The key-value store reads twice: what it holds, and at the write
        /// which entries do not read and stay.
        static let wires: [String: [Int]] = ["PlaylistCarrier.swift": [1, 2], "MaerSyncCarriers.swift": [1, 1],
                                             "CloudKitPlaylistCarrier.swift": [1, 1]]

        /// How often a source writes and reads through the pair. Outside the
        /// pair's own file only the qualified call counts, so a function of
        /// the same name on another type is not taken for it.
        static func pairCalls(in file: TreeFile) throws -> [Int] {
            let ownFile = file.path == home
            let owner = ownFile ? #"(?:KeyValuePlaylistCarrier\.|Self\.|^|[^A-Za-z0-9_.])"# : #"KeyValuePlaylistCarrier\."#
            return try ["payload(of", "entry(from"].map { name in
                guard file.code.contains(name) else { return 0 }
                let found = file.code.matches(of: try Regex(owner + NSRegularExpression.escapedPattern(for: name))
                    .anchorsMatchLineEndings()).count
                // In its own file the declaration reads like an unqualified call.
                return ownFile ? found - (file.code.components(separatedBy: "func \(name)").count - 1) : found
            }
        }

        /// The shape keys a source spells as a dictionary key, by subscript
        /// or in a literal.
        static func keysSpelled(in file: TreeFile) throws -> Set<String> {
            Set(try shapeKeys.filter { key in
                try file.code.contains("\"\(key)\"") && (file.code.contains("[\"\(key)\"]") || file.code.contains(Regex("\"\(key)\"\\s*:")))
            })
        }

        static func rule(_ files: [TreeFile]) throws -> [String] {
            var found: [String] = []
            var calls: [String: [Int]] = [:]
            var spelled: [String: Set<String>] = [:]
            for file in files {
                let pair = try pairCalls(in: file)
                if pair != [0, 0] { calls[file.name] = zip(calls[file.name] ?? [0, 0], pair).map(+) }
                for key in try keysSpelled(in: file) { spelled[key, default: []].insert(file.path) }
            }
            for name in Set(calls.keys).union(wires.keys).sorted() where calls[name] != wires[name] {
                found.append("\(name) writes and reads \(calls[name] ?? [0, 0]) times through the pair, not \(wires[name] ?? [0, 0])")
            }
            for key in shapeKeys {
                let places = spelled[key] ?? []
                let others = places.subtracting([home])
                if !places.contains(home) { found.append("the pair no longer spells \(key)") }
                if sharedWords[key] == nil {
                    found += others.sorted().map { "\($0) spells the list's \(key) again" }
                } else if others.isEmpty {
                    found.append("no other source uses \(key) any more, so it belongs to the list alone")
                }
            }
            return found
        }

        @Test("the three wires go through the one pair, and no other source spells the shape of a list")
        func oneShapeForThreeWires() throws {
            let fourth = TreeFile(path: "Sources/Networking/FourthCarrier.swift",
                                  text: "let p = KeyValuePlaylistCarrier.payload(of: e, device: nil)")
            let spelled = TreeFile(path: "Sources/Networking/OwnShape.swift", text: "d[\"titles\"] = t")
            let literal = TreeFile(path: "Sources/Networking/OwnShape.swift", text: "let p = [\"snapshots\": s]")
            let gone = TreeFile(path: "Sources/Networking/CloudKitPlaylistCarrier.swift", text: "import CloudKit")
            try Fence.wholeSet(Tree.shared.shipped(), offenders: [fourth, spelled, literal, gone], rule: Self.rule)
        }

        @Test("the reader counts calls of the pair, not declarations nor functions of the same name elsewhere")
        func theReader() throws {
            func calls(_ code: String, inHome: Bool) throws -> [Int] {
                try Self.pairCalls(in: TreeFile(path: inHome ? Self.home : "Sources/X.swift", text: code))
            }
            #expect(try calls("if let e = Self.entry(from: v) {}", inHome: true) == [0, 1])
            #expect(try calls("x = payload(of: e, device: d)", inHome: true) == [1, 0])
            #expect(try calls("static func entry(from raw: Any?)\nstatic func payload(of e: E, device: String?)", inHome: true) == [0, 0])
            #expect(try calls("items.compactMap(entry(from:))", inHome: false) == [0, 0])
        }
    }
}
