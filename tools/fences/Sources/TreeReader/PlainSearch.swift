// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The plain search of the fences. The library's own compares character by
/// character, and several hundred cases each search the whole tree. A
/// passage of ASCII signs is the same bytes wherever it stands, so it is
/// searched as bytes; any other passage goes to the library, which knows
/// that a letter can be written in two ways.
///
/// The three searches carry the names of the library and answer the same: a
/// fence that says `text.contains("a")` finds this one, because it takes a
/// `String` and nothing more general.
enum PlainSearch {
    static func isPlain(_ needle: String) -> Bool { !needle.isEmpty && needle.utf8.allSatisfy { $0 < 128 } }

    /// Where the needle stands, as distances in bytes, none overlapping.
    static func offsets(of needle: String, in text: Substring, first: Bool = false) -> [Int] {
        var needle = needle, text = text
        return needle.withUTF8 { needle in
            text.withUTF8 { text in
                guard let start = text.baseAddress, let sought = needle.baseAddress else { return [] }
                var found: [Int] = []
                var at = 0
                while let hit = memmem(start + at, text.count - at, sought, needle.count) {
                    let offset = UnsafeRawPointer(start).distance(to: hit)
                    found.append(offset)
                    if first { break }
                    at = offset + needle.count
                }
                return found
            }
        }
    }
}

extension String {
    public func contains(_ other: String) -> Bool {
        guard PlainSearch.isPlain(other) else { return other.isEmpty || range(of: other, options: .literal) != nil || range(of: other) != nil }
        return !PlainSearch.offsets(of: other, in: self[...], first: true).isEmpty
    }

    public func ranges(of other: String) -> [Range<String.Index>] {
        guard PlainSearch.isPlain(other) else { return ranges(of: Substring(other)) }
        return PlainSearch.offsets(of: other, in: self[...]).map { offset in
            let start = utf8.index(utf8.startIndex, offsetBy: offset)
            return start..<utf8.index(start, offsetBy: other.utf8.count)
        }
    }

    public func components(separatedBy other: String) -> [String] {
        guard PlainSearch.isPlain(other) else { return components(separatedBy: Substring(other)) }
        var parts: [String] = []
        var start = startIndex
        for range in ranges(of: other) {
            parts.append(String(self[start..<range.lowerBound]))
            start = range.upperBound
        }
        parts.append(String(self[start...]))
        return parts
    }
}

extension Substring {
    public func contains(_ other: String) -> Bool {
        PlainSearch.isPlain(other) ? !PlainSearch.offsets(of: other, in: self, first: true).isEmpty : String(self).contains(other)
    }
}
