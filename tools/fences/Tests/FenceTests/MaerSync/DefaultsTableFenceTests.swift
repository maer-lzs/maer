// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// A table kept in the defaults and read with `?? [:]` takes a value it
    /// cannot read as none; written back, that value is gone. Every such key
    /// that its file writes asks the one rule first
    /// (`CorruptStore.setAsideUnlessTable`).
    @Suite struct DefaultsTableFenceTests {
        /// Files that keep the other form, with the reason.
        static let otherForm: [String: String] = [
            "StandCarrier.swift": "the iCloud store, no UserDefaults; the rule takes the defaults",
            "ChoiceCarrier.swift": "the iCloud store, no UserDefaults; the rule takes the defaults",
            "PlaylistCarrier.swift": "the iCloud store, no UserDefaults; a list that does not read goes back as it lies there",
        ]

        /// Tables that are still lost when they cannot be read, by file; one
        /// that asks the rule leaves this list.
        static let unasked: [String: Set<String>] = ["PodcastFeedAuth.swift": ["removedKey"]]

        static func unguarded(in code: String) throws -> [String] {
            let read = try NSRegularExpression(pattern:
                #"(?:\.dictionary\(forKey:\s*|AppStorageKeys\.dictionary\()\s*([A-Za-z_][A-Za-z0-9_.]*)\s*\)[^\n]*?\?\?\s*\[:\]"#)
            let range = NSRange(code.startIndex..., in: code)
            var keys: Set<String> = []
            for match in read.matches(in: code, range: range) {
                if let r = Range(match.range(at: 1), in: code) { keys.insert(String(code[r])) }
            }
            return try keys.sorted().filter { key in
                let k = NSRegularExpression.escapedPattern(for: key)
                let written = try NSRegularExpression(pattern:
                    #"\.set\([^\n]*forKey:\s*"# + k + #"\)|AppStorageKeys\.set\([^\n]*for:\s*"# + k + #"\)"#)
                guard written.firstMatch(in: code, range: range) != nil else { return false }
                let asked = try NSRegularExpression(pattern: #"setAsideUnlessTable\(of:[^\n]*defaultsKey:\s*"# + k + #"[,)\s]"#)
                return asked.firstMatch(in: code, range: range) == nil
            }
        }

        @Test("a table read as none and written back asks the set-aside rule first")
        func everyTableWriteSetsAsideFirst() throws {
            let files = try Tree.shared.sources().filter { Self.otherForm[$0.name] == nil }
            try Fence.eachFile(files, offenders: [
                TreeFile(path: "Sources/X.swift", text: "var m = defaults.dictionary(forKey: k) as? [String: Int] ?? [:]\ndefaults.set(m, forKey: k)"),
                TreeFile(path: "Sources/PodcastFeedAuth.swift", text: "import Foundation"),
            ]) { file in
                let lost = Set(try Self.unguarded(in: file.code)), known = Self.unasked[file.name] ?? []
                return lost.subtracting(known).sorted().map { "\($0) loses a value it cannot read to the next write" }
                    + known.subtracting(lost).sorted().map { "\($0) asks the rule now and leaves the list" }
            }
        }

        @Test("the fence sees a written table without the rule, and not one with it")
        func theFenceReads() throws {
            let bare = "var m = defaults.dictionary(forKey: k) as? [String: Int] ?? [:]\ndefaults.set(m, forKey: k)"
            #expect(try Self.unguarded(in: bare) == ["k"])
            let asked = "CorruptStore.setAsideUnlessTable(of: Int.self, defaultsKey: k, defaults: defaults, label: \"x\")\n" + bare
            #expect(try Self.unguarded(in: asked).isEmpty)
            #expect(try Self.unguarded(in: "let m = defaults.dictionary(forKey: k) ?? [:]").isEmpty, "a read alone is no write")
        }
    }
}
