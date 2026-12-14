// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A table kept in the defaults and read with `?? [:]` takes a value it
/// cannot read as none; written back, that value is gone. Every such key
/// that its file writes asks the one rule first
/// (`CorruptStore.setAsideUnlessTable`), the class of FeedRefusal:92.
struct DefaultsTableFenceTests {
    /// Files that keep the other form, with the reason.
    static let otherForm: [String: String] = [
        "FeedRefusal.swift": "refuses the write over a value it cannot read, as its sibling does",
        "FeedAdoptionPending.swift": "refuses the write over a value it cannot read, decided in the review of 6b",
        "StandCarrier.swift": "the iCloud store, no UserDefaults; the rule takes the defaults",
        "ChoiceCarrier.swift": "the iCloud store, no UserDefaults; the rule takes the defaults",
    ]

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

    @Test("Fence: a table read as none and written back asks the set-aside rule first", .needsTheSources)
    func everyTableWriteSetsAsideFirst() throws {
        var offenders: [String] = []
        for file in SourceTree.files(under: SourceTree.root.appendingPathComponent("Sources"))
        where file.pathExtension == "swift" && Self.otherForm[file.lastPathComponent] == nil {
            let code = SyncContractFenceTests.stripped(try SourceTree.text(file))
            for key in try Self.unguarded(in: code) { offenders.append("\(file.lastPathComponent) \(key)") }
        }
        #expect(offenders.isEmpty, "these tables lose a value they cannot read to the next write: \(offenders)")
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
#endif
