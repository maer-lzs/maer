// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing

/// The functions of a Swift text, for a rule about what one function does.
enum SwiftFunctions {
    struct Function {
        let name: String
        /// From `func` to the opening brace.
        let head: String
        /// From the opening brace to its match.
        let body: String
    }

    static func all(in text: String) -> [Function] {
        var found: [Function] = []
        var rest = text[...]
        while let start = rest.firstRange(of: "func ") {
            let after = rest[start.upperBound...]
            guard let open = after.firstIndex(of: "{"), let end = closing(of: open, in: after) else { break }
            found.append(Function(name: String(after.prefix { $0.isLetter || $0.isNumber || $0 == "_" }),
                                  head: String(rest[start.lowerBound..<open]), body: String(after[open...end])))
            rest = after
        }
        return found
    }

    /// The brace that closes the one at `open`.
    private static func closing(of open: String.Index, in text: Substring) -> String.Index? {
        var depth = 0
        for index in text[open...].indices {
            if text[index] == "{" { depth += 1 }
            if text[index] == "}" {
                depth -= 1
                if depth == 0 { return index }
            }
        }
        return nil
    }
}

extension SourceFences {
    @Suite struct SwiftFunctionsTests {
        @Test("a function reads from its name to the brace that closes it, nested braces read through")
        func theReaderReadsFunctions() {
            let read = SwiftFunctions.all(in: "func a() { if x { y() } HTTP.data(r) }\nfunc b() { z() }")
            #expect(read.map(\.name) == ["a", "b"])
            #expect(read.first?.body == "{ if x { y() } HTTP.data(r) }")
            #expect(SwiftFunctions.all(in: "func c(x: Int) -> URL? { nil }").first?.head == "func c(x: Int) -> URL? ")
        }
    }
}
