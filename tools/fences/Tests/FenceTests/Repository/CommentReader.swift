// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import TreeReader

/// The comments of a source file and what a comment must not carry: the
/// history of a change, a shorthand of a list only its writers know, a note
/// of who settled something, another language.
enum CommentReader {
    struct Comment: Sendable {
        /// The line, counted from 1.
        let line: Int
        let text: String
    }

    /// Neighbouring comment lines as one passage.
    struct Block: Sendable {
        let line: Int
        var lines: [String]
        var prose: String
    }

    private static let read = FileMemo<[Comment]> { comments(in: $0.lines) }
    static func comments(of file: TreeFile) -> [Comment] { read.value(of: file) }
    static func comments(in text: String) -> [Comment] { comments(in: text.components(separatedBy: "\n")) }

    /// Lines inside a multi-line string are content. The string opens on a
    /// line ending in three quotes and closes on a line starting with them;
    /// that line may carry a comment behind them.
    static func comments(in lines: [String]) -> [Comment] {
        var out: [Comment] = []
        var insideString = false
        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if insideString {
                if trimmed.hasPrefix("\"\"\"") {
                    insideString = false
                    if let comment = commentPart(of: String(trimmed.dropFirst(3))) { out.append(Comment(line: index + 1, text: comment)) }
                }
                continue
            }
            if trimmed.hasSuffix("\"\"\""), !trimmed.hasPrefix("//") { insideString = true }
            if let comment = commentPart(of: line) { out.append(Comment(line: index + 1, text: comment)) }
        }
        return out
    }

    /// The comment of a line: what follows the first `//` outside a string,
    /// and the inside of a `/* … */` on the line. A raw string ends only at a
    /// quote followed by its own hashes.
    static func commentPart(of line: String) -> String? {
        // Most lines carry no slash at all.
        guard line.utf8.contains(UInt8(ascii: "/")) else { return nil }
        var parts: [String] = []
        var inString = false
        var index = line.startIndex
        while index < line.endIndex {
            let character = line[index]
            if !inString, character == "#" {
                let hashes = line[index...].prefix { $0 == "#" }
                let behind = hashes.endIndex
                if behind < line.endIndex, line[behind] == "\"" {
                    guard let end = line[line.index(after: behind)...].range(of: "\"" + String(hashes)) else { return parts.isEmpty ? nil : parts.joined(separator: " ") }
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
            } else if character == "/" {
                let rest = line[index...]
                if rest.hasPrefix("//") {
                    parts.append(String(rest))
                    break
                }
                if rest.hasPrefix("/*") {
                    let inside = rest.dropFirst(2)
                    guard let close = inside.range(of: "*/") else {
                        parts.append(String(inside))
                        break
                    }
                    parts.append(String(inside[..<close.lowerBound]))
                    index = close.upperBound
                    continue
                }
            }
            index = line.index(after: index)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    // MARK: Passages over several lines

    static func blocks(in lines: [String], comments: [Comment]) -> [Block] {
        var blocks: [Block] = []
        var last = -1
        for comment in comments {
            let prose = comment.text.replacingOccurrences(of: #"^/[/*]+!?\s*"#, with: "", options: .regularExpression)
            if comment.line == last + 1, !blocks.isEmpty {
                blocks[blocks.count - 1].lines.append(comment.text)
                blocks[blocks.count - 1].prose += " " + prose
            } else {
                blocks.append(Block(line: comment.line, lines: [comment.text], prose: prose))
            }
            last = comment.line
        }
        return blocks + starBlocks(in: lines)
    }

    /// A `/* … */` over several lines: the lines between the markers carry
    /// no slashes, so the reader of the lines does not see them.
    static func starBlocks(in lines: [String]) -> [Block] {
        var blocks: [Block] = []
        var open: Block?
        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if var current = open {
                current.lines.append(line)
                open = current
                if trimmed.contains("*/") {
                    current.prose = current.lines
                        .map { $0.replacingOccurrences(of: #"^\s*(/\*+|\*+/?)?\s*|\s*\*/.*$"#, with: "", options: .regularExpression) }
                        .joined(separator: " ")
                    blocks.append(current)
                    open = nil
                }
            } else if trimmed.hasPrefix("/*"), !trimmed.contains("*/") {
                open = Block(line: index + 1, lines: [line], prose: "")
            }
        }
        return blocks
    }

    // MARK: Shorthands

    static func withoutCodeSpans(_ comment: String) -> String {
        comment.contains("`") ? comment.replacingOccurrences(of: #"`[^`]*`"#, with: "``", options: .regularExpression) : comment
    }

    /// Names of the outside world that share the shape of a shorthand.
    static let outsideVocabulary: Set<String> = [
        "P18", "P31", "P154", "P463", "ISO8601", "UTF8", "UTF16", "SHA256", "SHA1", "MD5", "H264", "MP3",
        "HTTP2", "HTTP1", "IPV4", "IPV6", "A12", "A13", "AAC", "C0", "X25519", "HLS", "OPML2", "ID3", "S3",
        "M3U8", "GPL-3", "FNV-1a", "AX1", "AX2", "AX3", "AX4", "AX5", "UTF-8", "SHA-256", "ISO-639-3",
        "SWR1", "SWR3", "SWR4", "WDR-2", "SRF-1", "MP4", "RFC822",
    ]

    /// Letters and a number (`E83`, `TF-9`, `F5b-4`), a number in brackets
    /// (`(46-1)`), a digit and a letter before a dash (`5b-4`) and a mark of
    /// the channel (`K-TAB-100`).
    static func letterShorthands(in comment: String) -> [String] {
        [#"(?<![A-Za-z0-9_.-])[A-Z]{1,3}-?[0-9]{1,3}[a-z]?(?:-[0-9]+)?(?![A-Za-z0-9_])"#,
         #"(?<=\()[0-9]{1,2}-[0-9]{1,2}(?=\))"#,
         #"(?<![A-Za-z0-9_.-])[0-9]{1,2}[a-z]-[0-9]{1,3}(?![A-Za-z0-9_])"#,
         #"(?<![A-Za-z0-9_.-])K-[A-Z0-9][A-Za-z0-9]*(?:-[A-Za-z0-9]+)*(?![A-Za-z0-9_])"#]
            .flatMap { CodeReader.matches($0, in: comment) }
            .filter { !outsideVocabulary.contains($0) }
    }

    private static let wikidataProperties: Set<String> = ["P18", "P31", "P154", "P463"]

    static func orderShorthands(in line: String) -> [String] {
        var hits = CodeReader.matches(#"(?<![\p{L}\p{N}_-])[RP]\p{N}+(?![\p{L}\p{N}_-])"#, in: line).filter { !wikidataProperties.contains($0) }
        if line.contains("Auftrag ") { hits.append("Auftrag") }
        hits += workPackageNumbers(in: line)
        hits += decisionWords(in: line)
        // A number with a digit or a comma beside it is a range, no finding.
        hits += CodeReader.matches(#"Build [0-9]+"#, in: line)
        hits += CodeReader.matches(#"(?<![0-9A-Za-z,.])[0-9]{2}-[0-9](?![0-9,.])"#, in: line)
        return hits
    }

    /// `Teil 2` outside quotes and backticks; a quoted one is a marker the
    /// code reads in a title.
    static func workPackageNumbers(in line: String) -> [String] {
        guard line.contains("Teil ") else { return [] }
        let unquoted = withoutCodeSpans(line).replacingOccurrences(of: #""[^"]*"|„[^“"]*[“"]"#, with: " ", options: .regularExpression)
        return CodeReader.matches(#"\bTeil [0-9]+"#, in: unquoted)
    }

    static let decisionStems = ["entscheid", "ausnahme", "auflage"]

    /// The English shapes of a note about who settled something: with its
    /// date, in brackets, an agreement, an exception with a shorthand, a
    /// person behind "per", whoever owns the app. A bare "decided" says what
    /// the code settles.
    static let decisionPatterns = [
        #"(?i)\b(decided|decision)\b[^.]{0,20}[0-9]{2}\.[0-9]{2}\."#,
        #"(?i)\b(decided|decision)\b[^.]{0,20}\b(?:[0-9]\.[0-9]{1,2}|[0-9]{2}\.[0-9])\.[0-9]{4}\b"#,
        #"(?i)\b(decided|decision)\b[^.]{0,20}\b[0-9]\.1[0-2]\."#,
        #"(?i)\b(decided|decision)\b[^.]{0,20}\b[0-9]{4}-[0-9]{2}-[0-9]{2}\b"#,
        #"(?i)\(\s*decision"#,
        #"(?i)\bas (agreed|decided)\b"#,
        #"\b[Ee]xceptions?\s+\(?[A-Z]{1,3}[0-9]+"#,
        #"(?i)\bper\s+(laurenz|momo|pie|takt|wache|fable|chonk|lechonk|kreide)\b"#,
        #"(?i)\bowner of the app\b"#,
    ]

    static func decisionWords(in line: String) -> [String] {
        let lowered = line.lowercased()
        return decisionStems.filter { lowered.contains($0) } + settlements(in: line)
    }

    private static func settlements(in prose: String) -> [String] {
        let lowered = prose.lowercased()
        guard ["deci", "agreed", "exception", "per", "owner"].contains(where: lowered.contains) else { return [] }
        return decisionPatterns.flatMap { CodeReader.matches($0, in: prose) }
    }

    /// The notes a passage carries over a line break; one that stands whole
    /// on a line is found there.
    static func decisionNotesAcrossLines(in lines: [String], comments: [Comment]) -> [(line: Int, hit: String)] {
        blocks(in: lines, comments: comments).flatMap { block in
            settlements(in: block.prose)
                .filter { hit in !block.lines.contains { $0.contains(hit) } }
                .map { (block.line, $0) }
        }
    }

    static func decisionNotesAcrossLines(in text: String) -> [(line: Int, hit: String)] {
        decisionNotesAcrossLines(in: text.components(separatedBy: "\n"), comments: comments(in: text))
    }

    static func decisionNotesAcrossLines(of file: TreeFile) -> [(line: Int, hit: String)] {
        decisionNotesAcrossLines(in: file.lines, comments: comments(of: file))
    }

    /// A step of a plan (`3b`); a hyphen in front makes a name (`FNV-1a`).
    static func planSteps(in line: String) -> [String] {
        CodeReader.matches(#"(?<![0-9A-Za-z_-])[0-9]{1,2}[a-f](?![0-9A-Za-z_])"#, in: line)
    }

    /// A numbered pass, a way or a gate of a plan, a round of tests, a
    /// settled mark.
    static func historyShorthands(in line: String) -> [String] {
        [#"X²·[0-9]*"#, #"\bWelle [0-9]+"#, #"\bTeil [0-9]+"#, #"\bWeg [A-Z](?![A-Za-zÄÖÜäöü])"#,
         #"\bGT[- ]?[0-9]+(?:\.[0-9]+)?"#, #"\bGate [0-9]+"#, #"\(decided\)"#].flatMap { CodeReader.matches($0, in: line) }
    }

    // MARK: Language and form

    /// Words English never writes in this form.
    static let germanFunctionWords: Set<String> = [
        "und", "nicht", "weil", "fuer", "für", "wird", "sonst", "ist", "dem", "eine", "einen",
        "auf", "mit", "noch", "auch", "oder", "wenn", "bleibt", "steht", "kein", "keine",
        "ueber", "über", "sich", "der", "den", "des", "das", "nie", "ein", "zu", "von", "im",
        "wie", "dass", "sind", "kann", "muss", "bei", "nach", "aus", "ohne", "immer", "schon",
        "hier", "dort", "wir", "ich", "zum", "zur", "vom",
        "zurueck", "zurück", "spaet", "spät", "jetzt", "nur", "aber", "dann",
        "ignoriert", "Explizite", "Helfer",
    ]

    /// The German words of a text outside quotes and code spans.
    static func germanWords(in comment: String) -> [String] {
        func words(_ text: String) -> [String] {
            text.split { !$0.isLetter }.map(String.init).filter { germanFunctionWords.contains($0) }
        }
        // The quotes are only taken out where a word is there to be judged.
        guard !words(comment).isEmpty else { return [] }
        return words(withoutCodeSpans(comment).replacingOccurrences(of: #""[^"]*"|„[^“"]*[“"]|'[^' ]*'"#, with: " ", options: .regularExpression))
    }

    /// The descriptions (`///`) that end at a heading instead of the
    /// declaration they describe, by their last line. A reader takes them for
    /// the first declaration below the heading.
    static func descriptionsOverAHeading(in lines: [String]) -> [Int] {
        lines.indices.dropLast().filter { index in
            lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("///")
                && lines[index + 1].trimmingCharacters(in: .whitespaces).hasPrefix("// MARK:")
        }.map { $0 + 1 }
    }

    /// Whether a long dash holds two statements together, outside quotes and
    /// code spans.
    static func carriesProseDash(_ line: String) -> Bool {
        guard line.contains("\u{2014}") else { return false }
        var insideQuotes = false, insideSpan = false
        for character in line {
            if character == "\"" { insideQuotes.toggle() }
            if character == "`" { insideSpan.toggle() }
            if character == "\u{2014}", !insideQuotes, !insideSpan { return true }
        }
        return false
    }
}
