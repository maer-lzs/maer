// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The string catalogs lie as Xcode writes them. Whatever it would write
    /// otherwise, the next build in the editor writes, and a tree with a
    /// change stops the archive.
    @Suite struct CatalogFenceTests {
        static let path = "Sources/Localizable.xcstrings"

        /// The keys in the order of the file; a decoded dictionary loses it.
        static func keysInFileOrder(_ file: TreeFile) throws -> [String] {
            try file.lines.filter { $0.hasPrefix("    \"") && $0.hasSuffix("\" : {") }
                .map { try JSONDecoder().decode(String.self, from: Data($0.dropFirst(4).dropLast(4).utf8)) }
        }

        /// The order of Xcode, held to English so it does not follow the
        /// language of the machine.
        static func outOfOrder(_ keys: [String]) -> [String] {
            let english = Locale(identifier: "en_US")
            return zip(keys, keys.dropFirst()).compactMap { earlier, later in
                earlier.compare(later, options: [.caseInsensitive, .numeric, .widthInsensitive, .forcedOrdering], locale: english) == .orderedDescending
                    ? "\(earlier) > \(later)" : nil
            }
        }

        @Test("the string catalog lies in the order of Xcode")
        func theCatalogIsInXcodesOrder() throws {
            func catalog(_ keys: String...) -> TreeFile {
                TreeFile(path: Self.path, text: "{\n" + keys.map { "    \"\($0)\" : {\n    }" }.joined(separator: ",\n") + "\n}")
            }
            try Fence.eachFile([Tree.shared.file(Self.path)], offenders: [catalog("United Kingdom", "unexpected answer"), catalog()]) { file in
                let keys = try Self.keysInFileOrder(file)
                return keys.isEmpty ? ["no key was read"] : Self.outOfOrder(keys)
            }
            for pair in [["Last 7 Days", "Last 14 Days"], ["Not Assigned", "Not in your library yet"], ["unexpected answer", "United Kingdom"]] {
                #expect(Self.outOfOrder(pair).isEmpty, "\(pair)")
            }
        }

        /// The reader above knows the keys by their indent, so it is held
        /// against the decoded catalog.
        @Test("the string catalog carries no stale key, and every key is read in its place")
        func theCatalogCarriesNoStaleKey() throws {
            let catalog = try Tree.shared.file(Self.path)
            let read = try Self.keysInFileOrder(catalog)
            let decoded = try StringCatalog.keys(of: catalog)
            #expect(Set(read) == Set(decoded))
            let first = try #require(read.first { !$0.contains("\"") && !$0.contains("\\") && $0.count > 3 })
            Fence.eachFile([catalog], offenders: [catalog.replacing("    \"\(first)\" : {\n", with: "    \"\(first)\" : {\n      \"extractionState\" : \"stale\",\n")]) { file in
                CodeReader.matches(#""extractionState"\s*:\s*"stale""#, in: file.text)
            }
        }

        @Test("the string catalogs have no empty line")
        func theCatalogsHaveNoEmptyLine() throws {
            func blank(_ file: TreeFile) -> [String] {
                file.lines.enumerated().filter { $0.element.allSatisfy(\.isWhitespace) }.map { "line \($0.offset + 1)" }
            }
            let files = try Tree.shared.files(["Sources/Localizable.xcstrings", "Sources/InfoPlist.xcstrings"])
            Fence.eachFile(files, offenders: ["{\n  \"a\" : {\n\n  }\n}", "{\n    \n}", "{\n}\n"].map { TreeFile(path: Self.path, text: $0) }, rule: blank)
        }

        // MARK: Keys and their code

        /// A key as a whole literal in Swift: each specifier stands for an
        /// interpolation, the rest is its text in escaped form.
        static func literalPattern(of key: String) -> String { literal(of: key).pattern }

        /// The pattern with the texts between its interpolations, each as it
        /// stands in the code.
        static func literal(of key: String) -> (pattern: String, texts: [String]) {
            var pieces: [String] = []
            var rest = key.startIndex
            let specifier = CodeReader.expression(#"%(?:\d+\$)?(?:lld|ld|llu|lu|d|u|@|lf|\.\d+f|f)"#)
            for match in specifier.matches(in: key, range: NSRange(key.startIndex..., in: key)) {
                guard let range = Range(match.range, in: key) else { continue }
                pieces.append(String(key[rest..<range.lowerBound]))
                rest = range.upperBound
            }
            pieces.append(String(key[rest...]))
            let texts = pieces.map {
                $0.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n")
            }
            return ("\"" + texts.map(NSRegularExpression.escapedPattern).joined(separator: #"\\\(.*?\)"#) + "\"", texts)
        }

        /// A source with its `\u{…}` read as the characters they are.
        static func unescaped(_ source: String) -> String {
            guard source.contains("\\u{") else { return source }
            var text = source
            let escape = CodeReader.expression(#"\\u\{([0-9A-Fa-f]+)\}"#)
            for match in escape.matches(in: source, range: NSRange(source.startIndex..., in: source)).reversed() {
                guard let whole = Range(match.range, in: text), let hex = Range(match.range(at: 1), in: text),
                      let scalar = UInt32(text[hex], radix: 16).flatMap(Unicode.Scalar.init) else { continue }
                text.replaceSubrange(whole, with: String(Character(scalar)))
            }
            return text
        }

        private static let literals = FileMemo<Set<String>> { file in
            Set(CodeReader.matches(#""(?:[^"\\\n]|\\.)*""#, in: file.text))
        }

        /// The keys that stand nowhere as a literal. Most are a plain literal
        /// and found among those read once; the rest ask an expression of the
        /// lines that hold the longest text of the key, for a literal is one line.
        static func deadKeys(_ keys: [String], in source: TreeFile) -> [String] {
            let plain = literals.value(of: source)
            return keys.filter { key in
                if !key.contains("%"), !key.contains("\\"), !key.contains("\""), plain.contains("\"\(key)\"") { return false }
                let (pattern, texts) = literal(of: key)
                guard let longest = texts.max(by: { $0.utf8.count < $1.utf8.count }), !longest.isEmpty else {
                    return source.text.range(of: pattern, options: .regularExpression) == nil
                }
                return !source.text.ranges(of: longest).contains { hit in
                    source.text[source.text.lineRange(for: hit)].range(of: pattern, options: .regularExpression) != nil
                }
            }
        }

        static let swiftWithTexts = ["Sources", "LiveActivityWidget"]

        /// Xcode marks a key without its code stale at its next sync, so it
        /// is found here before. The keys looked up at run time are held as
        /// `manual`, which Xcode leaves alone.
        @Test("every key of the string catalog stands as a literal in the code")
        func everyCatalogKeyStandsInTheSources() throws {
            let catalog = try Tree.shared.file(Self.path)
            let texts = try Tree.shared.files(in: Self.swiftWithTexts).map(\.text)
            let source = TreeFile(path: "Sources", text: Self.unescaped(texts.joined(separator: "\n")))
            let dead = catalog.replacing("  \"strings\" : {\n", with: "  \"strings\" : {\n    \"A key no code names\" : {\n    },\n")
            var known: [String: Bool] = [:]
            try Fence.eachFile([catalog], offenders: [dead]) { file in
                let json = try JSONSerialization.jsonObject(with: Data(file.text.utf8)) as? [String: Any]
                let entries = json?["strings"] as? [String: [String: Any]] ?? [:]
                let keys = entries.filter { $0.value["extractionState"] as? String != "manual" }.keys.sorted()
                // Both catalogs hold nearly the same keys over one source.
                let new = keys.filter { known[$0] == nil }, gone = Set(Self.deadKeys(new, in: source))
                for key in new { known[key] = gone.contains(key) }
                return keys.isEmpty || texts.isEmpty ? ["no key or no source was read"] : keys.filter { known[$0] == true }.map { "no code for: \($0)" }
            }
            let planted = TreeFile(path: "Sources/X.swift", text: Self.unescaped(#"""
            Text("Playing on \(device)")
            status(String(localized: "Try again in \(Duration.text(minutes: m))."))
            Text("Nothing \u{2018}hidden\u{2019}")
            """#))
            #expect(Self.deadKeys(["Playing on %@", "Try again in %@.", "Nothing \u{2018}hidden\u{2019}"], in: planted).isEmpty)
            #expect(Self.deadKeys(["Playing on %@: %@"], in: planted).count == 1, "a longer key was taken for a shorter literal")
        }

        /// Xcode takes the literal out of the first tuple of a conditional
        /// and misses the second, which it then marks stale (measured on an
        /// archive). A wording stands in an initializer of its own.
        @Test("no wording stands as a tuple in the branch of a conditional")
        func noWordingStandsInATupleBranch() throws {
            func branches(_ file: TreeFile) -> [String] {
                guard file.text.contains(" (\"") else { return [] }
                return file.lines.enumerated().filter { CodeReader.count(#"(^|\s)[?:] \(""#, in: $0.element) > 0 }.map { "line \($0.offset + 1)" }
            }
            func planted(_ text: String) -> TreeFile { TreeFile(path: "Sources/X.swift", text: text) }
            try Fence.eachFile(Tree.shared.files(in: Self.swiftWithTexts), offenders: [
                "    ? (\"This playlist has no tracks yet.\", false)", "    : (\"The source answered without a track.\", true)",
                "let pair = isPlaylist ? (\"No tracks yet.\", false) : (\"No track.\", true)",
            ].map(planted), rule: branches)
            #expect(branches(planted("return (LocalizedStringResource(\"No tracks yet.\"), false)\nlet x = flag ? (count, true) : (0, false)\nshow(label: (\"Title\", 1))")).isEmpty)
        }
    }
}
