// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Synchronization

/// One text file of the tree. What the fences make of its text is made once
/// per file and kept, since many fences ask for the same form.
public final class TreeFile: Sendable {
    /// The path below the root of the repository.
    public let path: String
    /// The last component of the path.
    public let name: String
    public let text: String

    private struct Made: Sendable {
        var lines: [String]?
        var code: String?
        var codeLines: [Substring]?
        var squeezed: String?
        var dense: String?
        var uncommented: String?
    }

    private let made = Mutex(Made())

    /// A planted file is made the same way, with a text of its own.
    public init(path: String, text: String) {
        self.path = path
        name = path.split(separator: "/").last.map(String.init) ?? path
        self.text = text
    }

    /// Every line, empty ones too: line `n` of an editor is `lines[n - 1]`.
    public var lines: [String] {
        made.withLock { made in
            if let lines = made.lines { return lines }
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            made.lines = lines
            return lines
        }
    }

    /// The text without its comment lines. A fence that looks for code reads
    /// this form, or a comment about the code would satisfy it.
    public var code: String {
        made.withLock { made in
            if let code = made.code { return code }
            let code = Self.withoutCommentLines(text)
            made.code = code
            return code
        }
    }

    /// The lines of `code` that are not empty.
    public var codeLines: [Substring] {
        let code = self.code
        return made.withLock { made in
            if let codeLines = made.codeLines { return codeLines }
            let codeLines = code.split(separator: "\n")
            made.codeLines = codeLines
            return codeLines
        }
    }

    /// `code` with every run of whitespace as one space, so a fence that
    /// looks for a statement does not hang on a line break.
    public var squeezed: String {
        let code = self.code
        return made.withLock { made in
            if let squeezed = made.squeezed { return squeezed }
            let squeezed = code.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            made.squeezed = squeezed
            return squeezed
        }
    }

    /// `code` without any whitespace, for a form that may be spaced or
    /// broken over lines at any point.
    public var dense: String {
        let code = self.code
        return made.withLock { made in
            if let dense = made.dense { return dense }
            let dense = String(code.filter { !$0.isWhitespace })
            made.dense = dense
            return dense
        }
    }

    /// Every line without its comment, the one behind code too. The lines
    /// keep their numbers; a comment line is an empty one.
    public var uncommented: String {
        made.withLock { made in
            if let uncommented = made.uncommented { return uncommented }
            let uncommented = text.split(separator: "\n", omittingEmptySubsequences: false)
                .map(Self.withoutComment).joined(separator: "\n")
            made.uncommented = uncommented
            return uncommented
        }
    }

    /// A line without its comment. A `//` inside a string literal (an
    /// address) is none, so only one after an even number of quotes cuts.
    public static func withoutComment(_ line: Substring) -> Substring {
        guard line.contains("//") else { return line }
        var quotes = 0
        var index = line.startIndex
        while index < line.endIndex {
            if line[index] == "\"" { quotes += 1 }
            let next = line.index(after: index)
            if line[index] == "/", next < line.endIndex, line[next] == "/", quotes % 2 == 0 {
                return line[..<index]
            }
            index = next
        }
        return line
    }

    /// How often a passage stands in the code, comment lines left out.
    public func count(of passage: String) -> Int {
        code.components(separatedBy: passage).count - 1
    }

    /// How many lines of code carry one of the spellings; a line with two of
    /// them is one site.
    public func lineCount(ofAny spellings: [String]) -> Int {
        let code = self.code
        guard spellings.contains(where: { code.contains($0) }) else { return 0 }
        return codeLines.filter { line in spellings.contains { line.contains($0) } }.count
    }

    public static func withoutCommentLines(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    /// This file with a passage replaced, for an offender made of a real file.
    public func replacing(_ old: String, with new: String) -> TreeFile {
        TreeFile(path: path, text: text.replacingOccurrences(of: old, with: new))
    }

    /// This file with a passage at its end.
    public func appending(_ more: String) -> TreeFile {
        TreeFile(path: path, text: text + more)
    }
}
