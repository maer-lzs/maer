// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation

/// Fence against Xcode's automatic pbxproj damage: with the project open,
/// Xcode injects a reference to the project INTO ITSELF whenever the tree
/// underneath changes (measured three times in one day). The build survives,
/// so nothing notices until it is committed. This turns the guard into the
/// evidence chain: the run goes red BEFORE the commit, not silently healed
/// afterwards.
///
/// The project file is read from the source path baked in at compile time. If
/// it is not readable (a run on a device, a copied checkout), the case reports
/// nothing rather than failing on the environment. The check has value where
/// the damage happens, on the build machine.
struct ProjectFileIntegrityTests {
}
#endif

// MARK: - 🔴 gpodder comparison sets read ONE visibility rule

extension ProjectFileIntegrityTests {
    /// Finds hand-rolled "what does gpodder see" filters: a `.filter {` whose
    /// statement mentions `isTokenFeedURL`. The ONE sanctioned answer is
    /// `GPodderVisibleSubscriptions`. The third instance of "rule sits only
    /// where it was reported" was exactly this: two comparison sets, one of
    /// them missing the mirror half its own comment promised.
    ///
    /// Statements, not lines (same mechanic as the position fence): the
    /// offending filter spanned three lines with the condition on the second.
    static func handRolledGPodderFilters(in text: String) -> [Int] {
        guard text.contains("isTokenFeedURL") else { return [] }
        var offenders: [Int] = []
        var search = text.startIndex
        let openers = [".filter", ".first(where:", ".contains(where:", ".compactMap", ".allSatisfy"]
        while let hit = openers.compactMap({ text.range(of: $0, range: search..<text.endIndex) })
                .min(by: { $0.lowerBound < $1.lowerBound }) {
            search = hit.upperBound
            let windowEnd = text.index(hit.upperBound, offsetBy: 240, limitedBy: text.endIndex) ?? text.endIndex
            let statement = text[hit.lowerBound..<windowEnd]
                .components(separatedBy: .whitespacesAndNewlines).joined()
            guard statement.contains("isTokenFeedURL") else { continue }
            offenders.append(text[..<hit.lowerBound].filter { $0 == "\n" }.count + 1)
        }
        return offenders
    }

}

// MARK: - 🟡 Curated picks come from ONE probed source

// MARK: - One precondition, one scroll helper

// MARK: - The size class is not a caller's question

// MARK: - The source text speaks without us

extension ProjectFileIntegrityTests {

    /// Every comment of a file with its zero-based line index. Lines inside a
    /// multi-line string literal are content, not comments: the literal opens
    /// on a line ending in three quotes and closes on a line starting with them.
    static func comments(in text: String) -> [(index: Int, comment: String)] { commentsOfTexts.value(for: text) }

    private static let commentsOfTexts = TextMemo<[(index: Int, comment: String)]> { ProjectFileIntegrityTests.readComments(in: $0) }

    private nonisolated static func readComments(in text: String) -> [(index: Int, comment: String)] {
        var out: [(Int, String)] = []
        var insideString = false
        for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if insideString {
                // The closing line may carry a comment behind the delimiter.
                if trimmed.hasPrefix("\"\"\"") {
                    insideString = false
                    if let comment = commentPart(of: String(trimmed.dropFirst(3))) { out.append((index, comment)) }
                }
                continue
            }
            if trimmed.hasSuffix("\"\"\""), !trimmed.hasPrefix("//") { insideString = true }
            if let comment = commentPart(of: String(line)) { out.append((index, comment)) }
        }
        return out
    }

    /// The comment of a line: everything after the first `//` outside a
    /// string literal, plus the inside of a `/* … */` on the same line. A
    /// comment behind code is read like a comment line; a `//` inside a
    /// string (an address) is not a comment. A raw string (`#"…"#`) ends
    /// only at a quote followed by its own hashes; a lone quote, a backslash
    /// or a `//` inside it is text.
    nonisolated static func commentPart(of line: String) -> String? {
        var parts: [String] = []
        var inString = false
        var index = line.startIndex
        while index < line.endIndex {
            let character = line[index]
            if !inString, character == "#" {
                let hashes = line[index...].prefix { $0 == "#" }
                let afterHashes = hashes.endIndex
                if afterHashes < line.endIndex, line[afterHashes] == "\"" {
                    let close = "\"" + String(hashes)
                    guard let end = line[line.index(after: afterHashes)...].range(of: close) else { return nil }
                    index = end.upperBound
                    continue
                }
            }
            if inString {
                if character == "\\" {
                    index = line.index(after: index)
                    if index < line.endIndex { index = line.index(after: index) }
                    continue
                }
                if character == "\"" { inString = false }
            } else if character == "\"" {
                inString = true
            } else if line[index...].hasPrefix("//") {
                parts.append(String(line[index...]))
                break
            } else if line[index...].hasPrefix("/*") {
                let rest = line[line.index(index, offsetBy: 2)...]
                guard let close = rest.range(of: "*/") else {
                    parts.append(String(rest))
                    break
                }
                parts.append(String(rest[..<close.lowerBound]))
                index = close.upperBound
                continue
            }
            index = line.index(after: index)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// The letter shorthands of findings and orders (`E83`, `TF-9`,
    /// `GT-11`, `F5b-4`, `A27-3`). Outside vocabulary shares the shape and is
    /// named here, each entry read in its line, never matched around.
    static let outsideVocabulary: Set<String> = [
        "P18", "P31", "P154", "P463", "ISO8601", "UTF8", "UTF16", "SHA256", "SHA1", "MD5", "H264", "MP3",
        "HTTP2", "HTTP1", "IPV4", "IPV6", "A12", "A13", "AAC", "C0", "X25519", "HLS", "OPML2", "ID3", "S3",
        "M3U8", "GPL-3", "FNV-1a", "AX1", "AX2", "AX3", "AX4", "AX5", "UTF-8", "SHA-256", "ISO-639-3",
        "SWR1", "SWR3", "SWR4", "WDR-2", "SRF-1", "MP4", "RFC822",
    ]

    /// A slash in front does not hide one: `#51/W1` and `Teil 3/Y4a` stood
    /// in comments while the slash was on the list. A decision's number in
    /// parentheses (`(46-1)`) is one too; a range or a catalog code with
    /// three digits in front (`(128-44)`) is not.
    static func letterShorthands(in comment: String) -> [String] {
        (matches(of: #"(?<![A-Za-z0-9_.-])[A-Z]{1,3}-?[0-9]{1,3}[a-z]?(?:-[0-9]+)?(?![A-Za-z0-9_])"#, in: comment)
            + matches(of: #"(?<=\()[0-9]{1,2}-[0-9]{1,2}(?=\))"#, in: comment)
            // A digit and a small letter before the dash (`5b-4`, `8f-3`).
            + matches(of: #"(?<![A-Za-z0-9_.-])[0-9]{1,2}[a-z]-[0-9]{1,3}(?![A-Za-z0-9_])"#, in: comment)
            // A mark of the channel: `K-` and a word, with or without parts
            // (`K-W4902`, `K-TAB-100`, `K-START-HANGS`).
            + matches(of: #"(?<![A-Za-z0-9_.-])K-[A-Z0-9][A-Za-z0-9]*(?:-[A-Za-z0-9]+)*(?![A-Za-z0-9_])"#, in: comment))
            .filter { !outsideVocabulary.contains($0) }
    }

    /// The words that note who settled something instead of what the code
    /// does, in any case and form, also before a bracket or a full stop.
    nonisolated static let decisionStems = ["entscheid", "ausnahme", "auflage"]

    /// The English forms of the same note. A bare "decided" or "decision"
    /// mostly says what the code settles ("decided by its own rule"), so
    /// only the shapes of a settlement count: with its date, in brackets,
    /// the phrase of an agreement, an exception with a shorthand, a person
    /// behind "per".
    nonisolated static let decisionPatterns = [
        #"(?i)\b(decided|decision)\b[^.]{0,20}[0-9]{2}\.[0-9]{2}\."#,
        #"(?i)\b(decided|decision)\b[^.]{0,20}\b(?:[0-9]\.[0-9]{1,2}|[0-9]{2}\.[0-9])\.[0-9]{4}\b"#,
        #"(?i)\b(decided|decision)\b[^.]{0,20}\b[0-9]\.1[0-2]\."#,
        #"(?i)\b(decided|decision)\b[^.]{0,20}\b[0-9]{4}-[0-9]{2}-[0-9]{2}\b"#,
        #"(?i)\(\s*decision"#,
        #"(?i)\bas (agreed|decided)\b"#,
        #"\b[Ee]xceptions?\s+\(?[A-Z]{1,3}[0-9]+"#,
        #"(?i)\bper\s+(laurenz|momo|pie|takt|wache|fable|chonk|lechonk|kreide)\b"#,
    ]

    static func decisionWords(in line: String) -> [String] {
        let lowered = line.lowercased()
        return decisionStems.filter { lowered.contains($0) } + decisionPatterns.flatMap { matches(of: $0, in: line) }
    }

    /// The first string of a test's name or of a message, per line: right
    /// after the bracket of `@Test(`, `@Suite(`, `#expect(`, `#require(` and
    /// `Issue.record(`, or after the first comma when the part before holds
    /// no string. A message behind a condition that holds a string itself
    /// is not read.
    nonisolated static let labelPattern =
        #"(?:@Test|@Suite|#expect|#require|Issue\.record)\((?:[^"\n]*?,\s*)?"((?:[^"\\]|\\.)*)""#

    /// The names and messages of a file with their one-based line.
    static func labels(in text: String) -> [(line: Int, label: String)] {
        guard let regex = try? NSRegularExpression(pattern: Self.labelPattern) else {
            Issue.record("the label pattern does not compile")
            return []
        }
        var out: [(Int, String)] = []
        for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = String(line)
            for match in regex.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                if let range = Range(match.range(at: 1), in: line) { out.append((index + 1, String(line[range]))) }
            }
        }
        return out
    }

    private static func matches(of pattern: String, in line: String) -> [String] {
        guard let regex = SourceTree.expression(pattern) else {
            Issue.record("the pattern does not compile: \(pattern)")
            return []
        }
        let range = NSRange(line.startIndex..., in: line)
        return regex.matches(in: line, range: range).compactMap { Range($0.range, in: line).map { String(line[$0]) } }
    }

}
