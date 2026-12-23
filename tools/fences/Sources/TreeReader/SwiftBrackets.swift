// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Where a bracket of Swift source closes, read over strings, so a bracket
/// inside a text ends nothing.
public enum SwiftBrackets {
    /// The offset of the bracket that closes the one at `open` (`(`, `[` or
    /// `{`), nil when none does.
    public static func closing(_ bytes: [UInt8], from open: Int) -> Int? {
        guard open < bytes.count else { return nil }
        let opener = bytes[open]
        let closer: UInt8
        switch opener {
        case UInt8(ascii: "("): closer = UInt8(ascii: ")")
        case UInt8(ascii: "["): closer = UInt8(ascii: "]")
        case UInt8(ascii: "{"): closer = UInt8(ascii: "}")
        default: return nil
        }
        var depth = 0
        var inString = false
        var index = open
        while index < bytes.count {
            let byte = bytes[index]
            if inString, byte == UInt8(ascii: "\\") { index += 2; continue }
            if byte == UInt8(ascii: "\"") {
                inString.toggle()
            } else if !inString {
                if byte == opener { depth += 1 }
                if byte == closer {
                    depth -= 1
                    if depth == 0 { return index }
                }
            }
            index += 1
        }
        return nil
    }
}

extension TreeFile {
    /// A declaration from its head to its closing brace, comment lines out;
    /// nil when the head does not stand in the file.
    public func declaration(_ head: String) -> String? {
        let code = self.code
        guard let start = code.range(of: head),
              let open = code[start.lowerBound...].firstIndex(of: "{") else { return nil }
        let rest = Array(code[open...].utf8)
        guard let end = SwiftBrackets.closing(rest, from: 0) else { return nil }
        return String(code[start.lowerBound..<open]) + String(decoding: rest[...end], as: UTF8.self)
    }
}
