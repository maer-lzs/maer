// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Synchronization
import TreeReader

/// What several fences make of one file, made once. The file is kept with
/// its value, so no other file can take its identity.
final class FileMemo<Value: Sendable>: Sendable {
    private struct Kept: Sendable {
        let file: TreeFile
        let value: Value
    }

    private let kept = Mutex<[ObjectIdentifier: Kept]>([:])
    private let make: @Sendable (TreeFile) -> Value

    init(_ make: @escaping @Sendable (TreeFile) -> Value) { self.make = make }

    func value(of file: TreeFile) -> Value {
        let id = ObjectIdentifier(file)
        if let known = kept.withLock({ $0[id] }) { return known.value }
        let value = make(file)
        kept.withLock { $0[id] = Kept(file: file, value: value) }
        return value
    }
}

/// The findings of several checks as one list. A chain of `+` over lists of
/// literals takes the compiler long to read.
func allOf(_ parts: [String]...) -> [String] { parts.flatMap { $0 } }

/// How the fences of this folder read code.
enum CodeReader {
    private static let expressions = Mutex<[String: NSRegularExpression]>([:])
    private static let patterns = Mutex<[String: Pattern]>([:])

    private static func pattern(_ text: String) -> Pattern {
        if let known = patterns.withLock({ $0[text] }) { return known }
        let made = Pattern(text)
        patterns.withLock { $0[text] = made }
        return made
    }

    /// A pattern, compiled once. The patterns are literals of the fences, so
    /// one that does not compile stops the run at once.
    static func expression(_ pattern: String) -> NSRegularExpression {
        if let known = expressions.withLock({ $0[pattern] }) { return known }
        guard let made = try? NSRegularExpression(pattern: pattern) else { preconditionFailure("the pattern does not compile: \(pattern)") }
        expressions.withLock { $0[pattern] = made }
        return made
    }

    static func count(_ pattern: String, in text: String) -> Int {
        self.pattern(pattern).count(in: text)
    }

    static func matches(_ pattern: String, in text: String) -> [String] {
        groups(pattern, in: text).map { $0[0] }
    }

    /// Every match with its groups, the whole match first; a group that took
    /// no part is empty.
    static func groups(_ pattern: String, in text: String) -> [[String]] {
        self.pattern(pattern).matches(in: text)
    }

    static func occurrences(of needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }

    private static let bareTexts = FileMemo<String> { withoutWhitespace($0.text) }
    private static let bareCodes = FileMemo<String> { withoutWhitespace($0.code) }

    /// The text without any whitespace, so a call broken over lines is found
    /// in one spelling.
    static func bare(_ file: TreeFile) -> String { bareTexts.value(of: file) }

    /// The same without the comment lines.
    static func bareCode(_ file: TreeFile) -> String { bareCodes.value(of: file) }

    static func withoutWhitespace(_ text: some StringProtocol) -> String { String(text.filter { !$0.isWhitespace }) }

    /// The lines of the file outside comments, trimmed, with their number.
    static func codeLines(_ file: TreeFile) -> [(number: Int, line: String)] {
        file.lines.enumerated().compactMap { index, line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.hasPrefix("//") ? nil : (number: index + 1, line: trimmed)
        }
    }

    static func lineNumber(of index: String.Index, in text: String) -> Int {
        text[..<index].utf8.count { $0 == 10 } + 1
    }

    /// Whether the end of `before` lies inside a string literal of the line.
    static func endsInAString(_ before: Substring) -> Bool { before.count { $0 == "\"" } % 2 == 1 }

    /// The lines outside comments with whether each stands inside `#if DEBUG`.
    /// The other branch of the condition stands outside it.
    static func linesWithDebug(_ file: TreeFile) -> [(number: Int, line: String, inDebug: Bool)] {
        var conditions: [Bool] = []
        var out: [(Int, String, Bool)] = []
        for (number, line) in codeLines(file) {
            if line.hasPrefix("#if") { conditions.append(line == "#if DEBUG"); continue }
            if line.hasPrefix("#else") {
                if !conditions.isEmpty { conditions[conditions.count - 1] = false }
                continue
            }
            if line.hasPrefix("#endif") { _ = conditions.popLast(); continue }
            out.append((number, line, conditions.contains(true)))
        }
        return out
    }

    /// The numbers of the counted things per file name, for a stock.
    static func counts(_ files: [TreeFile], _ count: (TreeFile) throws -> Int) rethrows -> [String: Int] {
        var out: [String: Int] = [:]
        for file in files {
            let found = try count(file)
            if found > 0 { out[file.name, default: 0] += found }
        }
        return out
    }
}

/// The folders whose Swift files hold the tests of this repository.
enum TestCode {
    static let folders = ["MaerTests", "MaerUITests", "tools/fences/Tests", "tools/rules/Tests"]

    /// A folder that is empty or gone throws: the others would hide it.
    static func files() throws -> [TreeFile] {
        try folders.flatMap { folder -> [TreeFile] in
            let files = try Tree.shared.files(in: [folder])
            guard !files.isEmpty else { throw EmptyFolder(folder: folder) }
            return files
        }
    }

    struct EmptyFolder: Error { let folder: String }
}
