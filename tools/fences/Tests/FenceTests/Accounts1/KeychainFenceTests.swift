// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The keychain keeps a local and a travelling item under one name. A
    /// query that names no world means the local one alone, and a status
    /// nobody reads hides a write that did not land.
    @Suite struct KeychainFenceTests {
        static let door = "Sources/Networking/KeychainStore.swift"
        /// The four calls of the system, each handed on once inside the door.
        static let handedOn = ["SecItemAdd($0, nil)", "SecItemUpdate($0, $1)", "SecItemCopyMatching(", "SecItemDelete($0)"]
        /// The one removal without a status to read: the twin in the other
        /// world is mostly not there, and the write before it holds.
        static let dropped = "_ = KeychainCalls.current.delete(place as CFDictionary)"

        static func findings(in file: TreeFile) -> [String] {
            guard file.path == door || file.code.contains("SecItem") else { return [] }
            let lines = file.codeLines.map { $0.trimmingCharacters(in: .whitespaces) }
            let system = lines.filter { $0.contains(#/\bSecItem(Add|Update|Delete|CopyMatching)\(/#) }
            guard file.path == door else { return system.map { "asks the keychain past the door: \($0)" } }
            var findings: [String] = []
            for call in handedOn where system.filter({ $0.contains(call) }).count != 1 {
                findings.append("\(call) is not handed on in one place")
            }
            if system.count != handedOn.count { findings.append("\(system.count) calls of the system") }
            // A status is read when the line keeps it under a name.
            for line in lines where line.contains(#/KeychainCalls\.current\.(update|copy|delete)\(/#) {
                if !line.contains(#/^(let |var )?(status|\(status, \w+\)) = KeychainCalls/#), line != dropped {
                    findings.append("a status is dropped: \(line)")
                }
            }
            if lines.filter({ $0 == dropped }).count != 1 { findings.append("the one dropped status is not there once") }
            for query in file.code.matches(of: #/\[String: Any\] = \[([^\]]*)\]/#).map({ String($0.output.1) })
            where query.contains("kSecAttrService") && !query.contains("kSecAttrSynchronizable") {
                findings.append("a query names no world: \(query.prefix(60))")
            }
            return findings
        }

        /// An entry that cannot be read is not one that is missing: taken for
        /// one, the next write takes its place.
        @Test("no reader answers an unreadable entry like a missing one")
        func unreadableIsNotMissing() throws {
            let joined = Pattern(#"case [^:{}]*\.missing\b[^:{}]*\.unreadable\b[^:{}]*:|case [^:{}]*\.unreadable\b[^:{}]*\.missing\b[^:{}]*:"#)
            let tag = try Tree.shared.file("Sources/Networking/OutwardServerTag.swift")
            Fence.eachFile(try Tree.shared.shipped(), offenders: [
                tag.replacing("case .missing:", with: "case .missing, .unreadable:"),
                .planted("switch read {\ncase .value(let v): v\ncase .unreadable,\n     .missing: nil\n}"),
            ]) { file in
                file.code.contains(".unreadable") ? joined.matches(in: file.squeezed).map { "takes them for one: \($0[0])" } : []
            }
        }

        @Test("only the door asks the keychain; it names the world of every query and reads every status")
        func everyCallSaysWhichWorldsAndReadsItsStatus() throws {
            let files = try Tree.shared.sources()
            let store = try files.at(Self.door)
            Fence.eachFile(files, offenders: [
                store.replacing("let status = KeychainCalls.current.delete(query as CFDictionary)", with: "_ = KeychainCalls.current.delete(query as CFDictionary)"),
                store.appending("\nlet status = SecItemDelete(query as CFDictionary)"),
                store.replacing("            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,\n", with: ""),
                TreeFile(path: "Sources/X.swift", text: "let status = SecItemDelete(query as CFDictionary)"),
            ], rule: Self.findings)
        }
    }
}
