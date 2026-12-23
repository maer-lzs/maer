// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing

/// How the source fences read code: comments out, whitespace closed, a
/// declaration cut at its braces, the shipped files walked.
nonisolated enum SourceText {
    /// The same source text without comment lines. A reader that counts
    /// comments finds a number in the comment beside the code and stays green
    /// when the code itself is gone.
    static func stripped(_ raw: String) -> String { withoutCommentLines.value(for: raw) }

    private static let withoutCommentLines = TextMemo<String> { raw in
        raw.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    /// Comment lines out, every run of whitespace one space: the form the
    /// source fences read code in. The one copy for the whole test target.
    static func squeezed(_ raw: String) -> String { squeezedTexts.value(for: raw) }

    private static let squeezedTexts = TextMemo<String> { raw in
        stripped(raw)
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// A file below the repository root, read and squeezed.
    static func squeezedSource(_ relative: String) throws -> String {
        squeezed(try String(contentsOf: SourceTree.root.appendingPathComponent(relative), encoding: .utf8))
    }

    /// A line without any whitespace.
    static func withoutWhitespace(_ line: some StringProtocol) -> String {
        String(line.filter { !$0.isWhitespace })
    }

    /// A line without its comment. A `//` inside a string literal (an
    /// address) is no comment, so only one after an even number of quotes cuts.
    static func withoutComment(_ line: Substring) -> Substring {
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

    /// Names a file binds to the session itself, so `session.libraryItem`
    /// counts like `AppSession.shared.libraryItem`. A binding to a member
    /// (`let music = AppSession.shared.musicProvider`) is no alias.
    static func sessionAliases(in text: String) -> [String] {
        let pattern = #/\b(?:let|var)\s+(\w+)\s*(?::\s*AppSession)?\s*=\s*AppSession\.shared\b(?!\s*\.)/#
        return text.matches(of: pattern).map { String($0.output.1) }
    }

    /// The body of the function whose signature starts with `signature`, up
    /// to its closing brace at the same depth.
    static func declaration(of signature: String, in code: String) -> String? {
        guard let start = code.range(of: signature) else { return nil }
        var depth = 0
        var seenOpen = false
        var index = start.lowerBound
        while index < code.endIndex {
            let char = code[index]
            if char == "{" { depth += 1; seenOpen = true }
            if char == "}" { depth -= 1 }
            index = code.index(after: index)
            if seenOpen && depth == 0 { return String(code[start.lowerBound..<index]) }
        }
        return nil
    }

    /// Every source file, so a sweep sees the whole class instead of the
    /// files someone remembered.
    /// Through the one walk, so a run without the sources is red here
    /// unless the case's head skips it.
    static func sourceFiles(sourceLocation: SourceLocation = #_sourceLocation) -> [URL] {
        SourceTree.files(under: SourceTree.root.appendingPathComponent("Sources"), sourceLocation: sourceLocation)
            .filter { $0.pathExtension == "swift" }
    }

    /// Walks every shipped Swift file and hands out its text.
    static func sourceTexts(in folders: [String] = ["Sources", "MaerWidgets", "LiveActivityWidget"]) -> [(name: String, text: String)] {
        let root = SourceTree.root
        var found: [(String, String)] = []
        for folder in folders {
            let dir = root.appendingPathComponent(folder)
            for url in SourceTree.files(under: dir) where url.pathExtension == "swift" {
                guard let text = try? SourceTree.text(url) else { continue }
                found.append((url.lastPathComponent, text))
            }
        }
        return found
    }
}

/// Cuts a declaration's body brace-exact. A character window would read past
/// the closing brace and answer for the code after it.
func functionBody(of head: String, in text: String) -> String? {
    guard let start = text.range(of: head) else { return nil }
    var depth = 0
    var index = text.index(before: start.upperBound)
    while index < text.endIndex {
        let character = text[index]
        if character == "{" { depth += 1 }
        if character == "}" {
            depth -= 1
            if depth == 0 { return String(text[start.upperBound..<index]) }
        }
        index = text.index(after: index)
    }
    return nil
}
#endif
