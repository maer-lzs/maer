// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A regular expression, compiled once and kept in a `static let` or a
/// table: a literal inside a loop would be built anew for every file. A
/// pattern that does not compile stops the run, since one that finds
/// nothing would leave its fence green.
///
/// Its `\b` stands wherever a name meets a sign that is part of no name, so
/// `\bapiClient` finds `self.apiClient`. A regular expression of Swift
/// (`#/…/#`, `Regex`) sees no boundary behind that dot unless it says
/// `.wordBoundaryKind(.simple)`; a fence takes this type.
public struct Pattern: Sendable {
    public let text: String
    /// A text every match holds: where it is missing, nothing is asked.
    let needle: String?
    private let expression: NSRegularExpression

    public init(_ text: String) {
        self.text = text
        needle = Self.needle(of: text)
        do {
            // Without `.useUnicodeWordBoundaries`, which would miss `self.name`.
            expression = try NSRegularExpression(pattern: text, options: [])
        } catch {
            preconditionFailure("no regular expression: \(text)")
        }
    }

    /// The longest run of plain signs outside every group, or nil when a
    /// match may go without one: the pattern has a choice at its top, a flag
    /// or a sign this reader does not know, or its runs are too short.
    static func needle(of pattern: String) -> String? {
        var runs = [""]
        var depth = 0
        // Lines as grounds of `^` and `$` leave every plain sign as it is.
        var rest = pattern.hasPrefix("(?m)") ? pattern.dropFirst(4) : Substring(pattern)
        func quantified() { if depth == 0 { runs[runs.count - 1] = String(runs[runs.count - 1].dropLast()) } }
        while let sign = rest.popFirst() {
            switch sign {
            case "\\":
                guard let next = rest.popFirst(), next != "Q" else { return nil }
                if next.isLetter || next.isNumber { runs.append("") } else if depth == 0 { runs[runs.count - 1].append(next) }
            case "[":
                var last: Character = "["
                while let next = rest.popFirst() {
                    if next == "[" { return nil }
                    if next == "]", last != "[" { break }
                    if next == "\\" { _ = rest.popFirst() }
                    last = next
                }
                runs.append("")
            case "(":
                if rest.first == "?", !["?:", "?=", "?!", "?<"].contains(where: { rest.hasPrefix($0) }) { return nil }
                depth += 1
                runs.append("")
            case ")":
                depth -= 1
                runs.append("")
            case "|":
                if depth == 0 { return nil }
            case "?", "*", "{":
                quantified()
                if sign == "{" { while let next = rest.popFirst(), next != "}" {} }
                runs.append("")
            case ".", "^", "$", "+": runs.append("")
            default: if depth == 0 { runs[runs.count - 1].append(sign) }
            }
        }
        let longest = runs.max { $0.utf8.count < $1.utf8.count } ?? ""
        return longest.utf8.count >= 3 ? longest : nil
    }

    /// Whether the text may hold a match at all.
    private func mayStand(in text: String) -> Bool { needle.map(text.contains) ?? true }

    public func count(in text: String) -> Int {
        guard mayStand(in: text) else { return 0 }
        return expression.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
    }

    public func isFound(in text: String) -> Bool {
        mayStand(in: text) && expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    public func replacing(in text: String, with template: String) -> String {
        guard mayStand(in: text) else { return text }
        return expression.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    /// Where a match stands, as distances in bytes, with its text and groups.
    public struct Place: Sendable {
        public let start: Int
        public let end: Int
        public let groups: [String]
        public var text: String { groups[0] }
    }

    public func places(in text: String) -> [Place] {
        guard mayStand(in: text) else { return [] }
        let utf8 = text.utf8
        var (read, at) = (text.startIndex, 0)
        return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let whole = Range(match.range, in: text) else { return nil }
            at += utf8.distance(from: read, to: whole.lowerBound)
            read = whole.lowerBound
            let groups = (0..<match.numberOfRanges).map { group in
                Range(match.range(at: group), in: text).map { String(text[$0]) } ?? ""
            }
            return Place(start: at, end: at + utf8.distance(from: whole.lowerBound, to: whole.upperBound), groups: groups)
        }
    }

    /// Every match with its groups: `[0]` is the whole match, a group that
    /// took no part is empty.
    public func matches(in text: String) -> [[String]] {
        guard mayStand(in: text) else { return [] }
        return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            (0..<match.numberOfRanges).map { group in
                Range(match.range(at: group), in: text).map { String(text[$0]) } ?? ""
            }
        }
    }
}
