// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The way back of the move into rows holds only while no build writes
    /// or reads an old name again: an older build must find none of them.
    @Suite struct CarrierMoveFenceTests {
        static let home = "Sources/Storage/CarrierRows.swift"

        /// The names the move takes out of the defaults, as its specs
        /// spell them.
        struct OldNames {
            let owners: [String]
            let scopedOwners: [String]
            let tokens: [String]
            let versions: [String]
            let prefixes: [String]

            init(spec file: TreeFile) {
                func strings(_ label: String) -> [String] {
                    file.squeezed.components(separatedBy: label + ": [").dropFirst().flatMap { rest -> [String] in
                        let list = rest.prefix { $0 != "]" }
                        return list.split(separator: ",").compactMap { item in
                            let item = item.trimmingCharacters(in: .whitespaces)
                            return item.hasPrefix("\"") ? item.trimmingCharacters(in: ["\""]) : nil
                        }
                    }
                }
                owners = strings("legacyOwners")
                scopedOwners = strings("legacyScopedOwners")
                tokens = strings("legacyTokens")
                versions = strings("legacyScopedVersions")
                prefixes = strings("legacyPrefixes")
            }

            func isKey(_ key: String) -> Bool {
                owners.contains(key) || scopedOwners.contains { key == $0 || key.hasPrefix($0 + ".") }
                    || prefixes.contains { key.hasPrefix($0) }
            }
        }

        @Test("the specs are read whole: nine owners, six per identity, four tokens, three versions, two prefixes")
        func theSpecsAreRead() throws {
            let home = try Tree.shared.file(Self.home)
            Fence.eachFile([home], offenders: ["legacyOwners", "legacyScopedOwners", "legacyTokens", "legacyScopedVersions", "legacyPrefixes"].map {
                home.replacing($0 + ": [", with: $0 + ": [\"\", ")
            }) { file in
                let old = OldNames(spec: file)
                return zip([old.owners, old.scopedOwners, old.tokens, old.versions, old.prefixes], [9, 6, 4, 3, 2])
                    .filter { $0.count != $1 }.map { "\($1) names expected, read \($0)" }
            }
        }

        /// The names a source declares for an old key: a constant whose value
        /// is one, or a function whose text begins with one (a key per entry).
        static func names(declaredIn code: String, of old: OldNames) -> Set<String> {
            let patterns = [#"let\s+(\w+)\s*(?::\s*String\s*)?=\s*"([^"\\]*)"#, #"func\s+(\w+)\([^)]*\)\s*->\s*String\s*\{\s*"([^"\\]*)"#]
            var names: Set<String> = []
            for pattern in patterns {
                let regex = try! NSRegularExpression(pattern: pattern)
                for match in regex.matches(in: code, range: NSRange(code.startIndex..., in: code)) {
                    guard let name = Range(match.range(at: 1), in: code), let value = Range(match.range(at: 2), in: code) else { continue }
                    if old.isKey(String(code[value])) { names.insert(String(code[name])) }
                }
            }
            return names
        }

        /// The types a source declares, so that `Type.name` finds the file
        /// whose constants it means.
        static func typesDeclared(in code: String) -> Set<String> {
            let regex = try! NSRegularExpression(pattern: #"\b(?:class|struct|enum|actor|extension)\s+(\w+)"#)
            return Set(regex.matches(in: code, range: NSRange(code.startIndex..., in: code)).compactMap {
                Range($0.range(at: 1), in: code).map { String(code[$0]) }
            })
        }

        /// Whether a source reads an old key from the defaults, through any
        /// door: a read of the defaults by key, or a read of the house door
        /// `AppStorageKeys`. The key is an old name as text, a name the same
        /// source declares for one (`own`, also as `Self.`), or `Type.name`
        /// of a type whose source declares it (`byType`). The value decides,
        /// not the name: the same name for another key is no reader. Writes and
        /// removals are no reads.
        static func readsAnOldKey(_ code: String, of old: OldNames, own: Set<String>, byType: [String: Set<String>]) -> Bool {
            let defaults = #"\.(?:data|object|dictionary|array|stringArray|string|integer|double|float|bool|url)\(forKey:\s*"#
            let door = #"AppStorageKeys\.(?:data|object|dictionary|array|stringArray|string|int|double|float|bool|exists)\(\s*"#
            return names(anOldKeyAfter: "(?:" + defaults + "|" + door + ")", in: code, of: old, own: own, byType: byType)
        }

        /// The same for a write: a mirror written whole under its old name
        /// would be found by an older build.
        static func writesAnOldKey(_ code: String, of old: OldNames, own: Set<String>, byType: [String: Set<String>]) -> Bool {
            let door = #"(?:\.set\([^\n]*forKey:\s*|AppStorageKeys\.set\([^\n]*for:\s*)"#
            return names(anOldKeyAfter: door, in: code, of: old, own: own, byType: byType)
        }

        private static func names(anOldKeyAfter door: String, in code: String, of old: OldNames,
                                  own: Set<String>, byType: [String: Set<String>]) -> Bool {
            let regex = try! NSRegularExpression(pattern: door + #"("[^"\\]*|[A-Za-z_][\w.]*)"#)
            for match in regex.matches(in: code, range: NSRange(code.startIndex..., in: code)) {
                guard let range = Range(match.range(at: 1), in: code) else { continue }
                let key = String(code[range])
                if key.hasPrefix("\"") {
                    if old.isKey(String(key.dropFirst())) { return true }
                    continue
                }
                let parts = key.split(separator: ".").map(String.init)
                guard let name = parts.last else { continue }
                if parts.count == 1 || (parts.count == 2 && parts[0] == "Self") {
                    if own.contains(name) { return true }
                } else if byType[parts[parts.count - 2]]?.contains(name) == true {
                    return true
                }
            }
            return false
        }

        @Test("the reader of old keys sees every door and the value of the constant, not its name; writing and deleting do not read")
        func theReaderSeesEveryDoorAndTheValue() throws {
            let old = OldNames(spec: try Tree.shared.file(Self.home))
            let carrier = "struct OldCarrier {\n    static let mirrorKey = \"cloudStandMirror\"\n    static let queueKey: String = \"cloudStandQueue\"\n"
                + "    static func ring(_ id: String) -> String { \"jumpRing.\\(id)\" }\n}"
            let own = Self.names(declaredIn: carrier, of: old)
            #expect(own == ["mirrorKey", "queueKey", "ring"], "the declared names of old keys: \(own.sorted())")
            let feed = "enum FeedAuth {\n    static let stampsKey = \"feedAuthStamps\"\n}"
            #expect(Self.names(declaredIn: feed, of: old).isEmpty, "another key under a shared name")
            #expect(!old.isKey("maerSyncStandsQueueRemovals"), "a key of this build that begins like an old one")
            let byType = ["OldCarrier": own, "FeedAuth": [], "UserChoiceCloudSync": ["stampsKey"]]
            func inside(_ text: String) -> TreeFile { TreeFile(path: "Sources/OldCarrier.swift", text: text) }
            func outside(_ text: String) -> TreeFile { TreeFile(path: "Sources/X.swift", text: text) }
            Fence.eachFile([
                // The value decides, not the name.
                outside("let s = defaults.dictionary(forKey: FeedAuth.stampsKey)"),
                // A write, a removal and a store's own document are no reads.
                inside("defaults.set(data, forKey: Self.mirrorKey)\ndefaults.removeObject(forKey: Self.mirrorKey)"),
                inside("ablage.loadNow([String: [String]].self, name: document)"),
            ], offenders: [
                // By key, through the house door, a type's constant, an old name as text.
                inside("let d = defaults.data(forKey: Self.mirrorKey)"),
                inside("let m = AppStorageKeys.dictionary(mirrorKey)"),
                outside("let d = store.object(forKey: OldCarrier.mirrorKey)"),
                outside("let d = defaults.data(forKey: \"maerSyncStandsQueue\")"),
                // An owner per identity, a key per entry, and the function that makes one.
                outside("let d = defaults.data(forKey: \"maerSyncChoices.\\(scope)\")"),
                outside("let r = defaults.data(forKey: \"bookmarkCache.\\(id)\")"),
                outside("let r = AppStorageKeys.data(OldCarrier.ring(id))"),
            ]) { file in
                Self.readsAnOldKey(file.code, of: old, own: file.name == "OldCarrier.swift" ? own : [], byType: byType) ? ["reads an old key"] : []
            }
            #expect(Self.writesAnOldKey("defaults.set(data, forKey: Self.mirrorKey)", of: old, own: own, byType: [:]), "a write by key")
            #expect(!Self.writesAnOldKey("let d = defaults.data(forKey: Self.mirrorKey)", of: old, own: own, byType: [:]), "a read is no write")
        }

        @Test("no source names an old token or version outside the move, and none reads or writes an old key")
        func theOldNamesStayInTheMove() throws {
            let files = try Tree.shared.sources()
            var read: (home: TreeFile?, names: [ObjectIdentifier: Set<String>], types: [ObjectIdentifier: Set<String>]) = (nil, [:], [:])
            try Fence.wholeSet(files, offenders: [
                TreeFile(path: "Sources/X.swift", text: "static let tokenKey = \"cloudStandToken\""),
                TreeFile(path: "Sources/X.swift", text: "let version = \"maerSyncStandsVersion\""),
                TreeFile(path: "Sources/X.swift", text: "let d = defaults.data(forKey: \"cloudStandMirror\")"),
                TreeFile(path: "Sources/X.swift", text: "let d = defaults.data(forKey: CloudKitStandCarrier.mirrorKey)"),
                TreeFile(path: "Sources/X.swift", text: "defaults.set(blob, forKey: CloudKitStandCarrier.queueKey)"),
            ]) { files in
                let home = try files.at(Self.home)
                let old = OldNames(spec: home)
                // The home alone says which names are old: read once per file while it stands.
                if home !== read.home { read = (home, [:], [:]) }
                var byType: [String: Set<String>] = [:]
                var own: [String: Set<String>] = [:]
                for file in files {
                    let id = ObjectIdentifier(file)
                    let names = read.names[id] ?? Self.names(declaredIn: file.code, of: old)
                    let types = read.types[id] ?? Self.typesDeclared(in: file.code)
                    (read.names[id], read.types[id]) = (names, types)
                    own[file.path] = names
                    for type in types { byType[type, default: []].formUnion(names) }
                }
                var findings = byType["CloudKitStandCarrier"]?.contains("mirrorKey") == true ? [] : ["the constant of an old key is not seen"]
                for file in files {
                    let named = (old.tokens + old.versions).filter { file.code.contains("\"\($0)\"") }
                    if file.path != Self.home, !named.isEmpty { findings.append("\(file.path) names \(named)") }
                    if Self.readsAnOldKey(file.code, of: old, own: own[file.path] ?? [], byType: byType) {
                        findings.append("\(file.path) reads an old key by its name")
                    }
                    if Self.writesAnOldKey(file.code, of: old, own: own[file.path] ?? [], byType: byType) {
                        findings.append("\(file.path) writes an old key")
                    }
                }
                return findings
            }
        }

        @Test("no source reads or writes the stamps of the choices in the defaults")
        func theStampsStayInTheRows() throws {
            let files = try Tree.shared.sources()
            let sync = try files.at("Sources/Networking/UserChoiceCloudSync.swift")
            Fence.wholeSet(files, offenders: [
                sync.appending("\ndefaults.set(stamps, forKey: Self.stampsKey)"),
                TreeFile(path: "Sources/X.swift", text: "let s = defaults.dictionary(forKey: UserChoiceCloudSync.stampsKey)"),
            ]) { files in
                var findings: [String] = []
                var named: [String: Int] = [:]
                for file in files {
                    if file.code.contains("forKey: Self.stampsKey") || file.code.contains("forKey: UserChoiceCloudSync.stampsKey") {
                        findings.append("\(file.path) reads or writes the stamps in the defaults")
                    }
                    // The stamps of the feed logins have a key of the same
                    // name in their own file.
                    let count = file.code.components(separatedBy: "stampsKey").count - 1
                    if count > 0, file.name != "PodcastFeedAuth.swift" { named[file.name] = count }
                }
                // The declaration and the branch for a rest of an earlier build.
                if named != ["UserChoiceCloudSync.swift": 2] { findings.append("the stamps' key stands in \(named)") }
                return findings
            }
        }
    }
}
