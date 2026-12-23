// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The words of a sync and of an import in the string catalog.
    @Suite struct SyncWordFenceTests {
        static let catalog = "Sources/Localizable.xcstrings"
        static let counts = ["%lld positions sent", "%lld positions received",
                             "%lld subscriptions sent", "%lld subscriptions received"]
        static let unplaced = "No matching episode: %lld"
        /// "Up", "down", "in" and "out" read as moving a row in a list; what
        /// an import could not place has no matching episode.
        static let gone: Set<String> = ["%lld positions up", "%lld positions down", "%lld positions in", "%lld positions out",
                                        "%lld subscriptions up", "%lld subscriptions down", "Not matched to any episode: %lld"]

        /// A catalog of the given entries.
        static func planted(_ strings: [String: [String: Any]]) throws -> TreeFile {
            TreeFile(path: catalog, text: String(decoding: try JSONSerialization.data(withJSONObject: ["strings": strings]), as: UTF8.self))
        }

        static func comments(of file: TreeFile) throws -> [String: String] {
            let json = try JSONSerialization.jsonObject(with: Data(file.text.utf8)) as? [String: Any]
            return (json?["strings"] as? [String: Any] ?? [:]).compactMapValues { ($0 as? [String: Any])?["comment"] as? String }
        }

        static func findings(in file: TreeFile) throws -> [String] {
            let keys = Set(try StringCatalog.keys(of: file))
            let comments = try comments(of: file)
            return gone.intersection(keys).sorted().map { "still in the catalog: \($0)" }
                + (counts + [unplaced]).filter { !keys.contains($0) }.map { "gone from the catalog: \($0)" }
                + counts.filter { (comments[$0] ?? "").isEmpty }.map { "no comment for translators: \($0)" }
        }

        @Test("the counts say sent and received with a comment for translators, the keys of before are gone")
        func theCountsSaySentAndReceived() throws {
            var kept: [String: [String: Any]] = [:]
            for key in Self.counts + [Self.unplaced] { kept[key] = ["comment": "c"] }
            var uncommented = kept
            uncommented[Self.counts[0]] = [:]
            var offenders = [try Self.planted(uncommented)]
            for key in Self.gone.sorted() {
                var old = kept
                old[key] = [:]
                offenders.append(try Self.planted(old))
            }
            let clean = try Self.findings(in: Self.planted(kept))
            #expect(clean.isEmpty, "the offenders fall for another reason than theirs: \(clean)")
            try Fence.eachFile([Tree.shared.file(Self.catalog)], offenders: offenders) { try Self.findings(in: $0) }
        }

        /// The French texts of the two explanations, and what is wrong there.
        static func explanations(in file: TreeFile) throws -> [String] {
            let values = try StringCatalog.values(of: file)
            var out: [String] = []
            for head in ["A plain OPML carries subscriptions only.", "AntennaPod's database carries"] {
                let french = values.filter { $0.key.hasPrefix(head) && $0.language == "fr" }
                guard french.count == 1 else { out.append("\(head): \(french.count) French texts"); continue }
                let key = french[0].key, text = french[0].text
                if key.contains("moment") || !key.contains("timestamp") { out.append("\(head): the key does not say timestamp") }
                if !text.contains("horodatage") || text.contains("sans moment") || text.contains("aucun moment") { out.append("\(head): \(text)") }
            }
            return out
        }

        /// A state without a moment reads as an instant in time, not as the
        /// time a state was recorded; a timestamp is that. French says
        /// horodatage for it, and keeps "le moment de leur enregistrement"
        /// for when they were recorded.
        @Test("the two import explanations say timestamp, French horodatage")
        func theImportSaysTimestamp() throws {
            func entry(_ french: String) -> [String: Any] {
                ["localizations": ["fr": ["stringUnit": ["state": "translated", "value": french]]]]
            }
            let opml = "A plain OPML carries subscriptions only. A state without a timestamp only fills gaps."
            let antenna = "AntennaPod's database carries positions. Marked by hand it carries no timestamp."
            let good = "Un état sans horodatage."
            let offenders = [
                try Self.planted([opml: entry(good), antenna: entry("Un état sans moment.")]),
                try Self.planted([opml: entry("Sans horodatage, aucun moment."), antenna: entry(good)]),
                try Self.planted([opml.replacingOccurrences(of: "timestamp", with: "moment"): entry(good), antenna: entry(good)]),
                try Self.planted([opml: entry(good)]),
            ]
            let clean = try Self.explanations(in: Self.planted([opml: entry(good), antenna: entry(good)]))
            #expect(clean.isEmpty, "the offenders fall for another reason than theirs: \(clean)")
            try Fence.eachFile([Tree.shared.file(Self.catalog)], offenders: offenders) { try Self.explanations(in: $0) }
        }
    }
}
