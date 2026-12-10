// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Every sentence the app looks up by its English key has that key in the
/// string catalog; a key that is called but not in the catalog shows in
/// English in every language. Counted are the calls
/// `String(localized: "…")` with a plain literal. A literal with an
/// interpolation is not counted: its key is a format (`%@`, `%lld`) whose
/// kind the source does not say for sure. Nor is a key held in a variable,
/// or a key reached another way (`Text("…")`). Comment lines do not count.
struct LocalizedKeyFenceTests {
    /// The plain literal keys of `String(localized:)` in a text, by line.
    nonisolated static func keys(in text: String) -> [(line: Int, key: String)] {
        let call = #/String\(localized:\s*"((?:[^"\\]|\\.)*)"/#
        var out: [(line: Int, key: String)] = []
        for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            guard !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") else { continue }
            for match in line.matches(of: call) {
                let raw = String(match.1)
                guard !raw.contains("\\(") else { continue }
                let key = raw.replacingOccurrences(of: "\\\"", with: "\"")
                    .replacingOccurrences(of: "\\n", with: "\n")
                    .replacingOccurrences(of: "\\\\", with: "\\")
                out.append((index + 1, key))
            }
        }
        return out
    }

    @Test("the counter sees a key, passes over a comment and an interpolation, and reads an escaped quote")
    func theCounterSeesTheKeys() {
        #expect(Self.keys(in: #"let a = String(localized: "Add Chapter")"#).map(\.key) == ["Add Chapter"])
        #expect(Self.keys(in: #"    // String(localized: "Gone")"#).isEmpty)
        #expect(Self.keys(in: #"String(localized: "Played \(count) times")"#).isEmpty)
        #expect(Self.keys(in: #"String(localized: "Say \"yes\"")"#).map(\.key) == [#"Say "yes""#])
    }

    @Test("Fence: every key String(localized:) calls with a plain literal is in the string catalog", .needsTheSources)
    func everyLiteralKeyIsInTheCatalog() throws {
        let data = try Data(contentsOf: SourceTree.root.appendingPathComponent("Sources/Localizable.xcstrings"))
        let strings = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["strings"] as? [String: Any] ?? [:]
        var missing: [String] = []
        for file in ProjectFileIntegrityTests.sourceFiles() {
            for found in Self.keys(in: try SourceTree.text(file)) where strings[found.key] == nil {
                missing.append("\(file.lastPathComponent):\(found.line): \(found.key)")
            }
        }
        #expect(missing.isEmpty, "keys called but not in the catalog, shown in English everywhere: \(missing)")
    }
}
#endif
