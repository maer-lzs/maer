// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The travelling choices of the person: what only the text of the
    /// sources can say about them.
    @Suite struct ChoiceFenceTests {
        static let merge = "Sources/Models/UserChoiceSync.swift"

        /// The declaration that follows the doc comment with a passage, or
        /// nil when the comment ends above something else.
        static func declaration(under passage: String, in file: TreeFile) -> String? {
            guard let line = file.lines.firstIndex(where: { $0.contains("///") && $0.contains(passage) }) else { return nil }
            return file.lines[(line + 1)...].map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.hasPrefix("///") }
        }

        @Test("the doc comment of the merged last-heard ring stands over it")
        func mergedRecentsKeepsItsComment() throws {
            let file = try Tree.shared.file(Self.merge)
            let moved = file.replacing("    static func mergedRecents(", with: "    static let between = 1\n    static func mergedRecents(")
            Fence.eachFile([file], offenders: [moved]) { file in
                let below = Self.declaration(under: "The last-heard stations across the person's devices", in: file)
                return below?.hasPrefix("static func mergedRecents(") == true ? [] : ["the comment stands over \(below ?? "nothing")"]
            }
        }

        // MARK: Every stored key has its class

        static let keys = "Sources/Models/AppStorageKeys.swift"
        /// Where the keys of the settings are named.
        static let keyFiles = [keys, "Sources/Models/RadioModels.swift", "Sources/Models/RecentSearches.swift"]
        /// Keys a type holds under a constant of its own, outside those files.
        static let ownConstants = [("Sources/Models/StockOwner.swift", "key"), ("Sources/Models/ArtworkMemoKey.swift", "name"),
                                   ("Sources/Networking/GPodderSync.swift", "key")]
        /// Names built like a family of keys that are none, with the reason.
        static let notKeys = [
            "gobackward.": "an SF Symbol name for the skip button, never stored",
            "goforward.": "an SF Symbol name for the skip button, never stored",
            "tab.": "the key of a tab's push actions, which compares them, never stored",
            "take.": "the name of a wait for rows read late, held in memory, never stored",
        ]

        static func captures(_ pattern: String, in text: String) throws -> [String] {
            let regex = try NSRegularExpression(pattern: pattern)
            return regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
                .compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }
        }

        /// The literal a constant holds, nil when it holds none here.
        static func literal(_ constant: String, in file: TreeFile?) throws -> String? {
            guard let file else { return nil }
            return try captures(#"static let \#(constant) *= *"([^"\\]+)""#, in: file.code).first
        }

        /// The names one table of the catalog gives a class. An entry named
        /// by a constant (`Holder.name`) is read where its type holds it.
        static func classified(_ table: String, in files: [TreeFile]) throws -> Set<String> {
            guard let code = files.first(where: { $0.path == merge })?.code,
                  let start = code.range(of: "static let \(table): [String: UserChoiceClass] = ["),
                  let end = code.range(of: "\n    ]", range: start.upperBound..<code.endIndex) else { return [] }
            let body = String(code[start.upperBound..<end.lowerBound])
            var names = Set(try captures(#""([^"]+)": \.(?:travels|device|machine)"#, in: body))
            for reference in try captures(#"\b([A-Z]\w*\.\w+): \.(?:travels|device|machine)"#, in: body) {
                let parts = reference.components(separatedBy: ".")
                if let name = try literal(parts[1], in: files.first(where: { $0.name == "\(parts[0]).swift" })) { names.insert(name) }
            }
            return names
        }

        @Test("every family of keys built anywhere in the sources has a class")
        func everyFamilyHasAClass() throws {
            let offender = TreeFile(path: "Sources/X.swift", text: "let k = \"planted.\\(id)\"")
            try Fence.wholeSet(Tree.shared.sources(), offenders: [offender]) { files in
                let known = try Self.classified("prefixes", in: files)
                var families: Set<String> = []
                for file in files { families.formUnion(try Self.captures(#""([A-Za-z]+\.)\\\("#, in: file.code)) }
                let notKeys = Set(Self.notKeys.keys)
                var out = known.isEmpty ? ["the reader does not see the table of the families"] : []
                out += families.subtracting(known).subtracting(notKeys).sorted().map { "a family of keys without a class: \($0)" }
                out += notKeys.subtracting(families).sorted().map { "named as no key, but gone from the sources: \($0)" }
                return out
            }
        }

        @Test("every stored key the key files and the named types hold has a class")
        func everyKeyHasAClass() throws {
            let file = try Tree.shared.file(Self.keys)
            let offenders = ["static let planted = \"plantedKey\"", "static let planted = PlantedHolder.storageKey",
                             "static let planted = \"plantedFamily.\""].map { file.appending("\nextension AppStorageKeys {\n    \($0)\n}\n") }
            try Fence.wholeSet(Tree.shared.sources(), offenders: offenders) { files in
                let statics = try Self.classified("statics", in: files), prefixes = try Self.classified("prefixes", in: files)
                var out = statics.isEmpty ? ["the reader does not see the table of the keys"] : []
                var found: Set<String> = []
                for path in Self.keyFiles {
                    guard let code = files.first(where: { $0.path == path })?.code else { out.append("gone: \(path)"); continue }
                    found.formUnion(try Self.captures(#"static let [A-Za-z]+ *= *"([^"\\]+)""#, in: code))
                    guard path == Self.keys else { continue }
                    for reference in try Self.captures(#"static let [A-Za-z]+ *= *([A-Z][A-Za-z]*\.[A-Za-z]+) *\n"#, in: code) {
                        let parts = reference.components(separatedBy: ".")
                        let name = try Self.literal(parts[1], in: files.first(where: { $0.name == "\(parts[0]).swift" }))
                        if let name { found.insert(name) } else { out.append("a key named by a constant the fence cannot read: \(reference)") }
                    }
                }
                for (path, constant) in Self.ownConstants {
                    let name = try Self.literal(constant, in: files.first(where: { $0.path == path }))
                    if let name { found.insert(name) } else { out.append("a key named by a constant the fence cannot read: \(path) \(constant)") }
                }
                // A literal that ends in a dot names a family of keys.
                let without = found.filter { $0.hasSuffix(".") ? !prefixes.contains($0) : !statics.contains($0) }
                return out + without.sorted().map { "a key without a class: \($0)" }
            }
        }
    }
}
