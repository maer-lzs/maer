// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The sentence of a failure and the number behind it come from one
    /// place (`ErrorSentence`).
    @Suite struct FailureSentenceFenceTests {
        /// Whether a line with an app text sets a number in brackets or
        /// behind "HTTP" itself, a fixed one such as "(401)" or a status in
        /// the middle of the sentence. A counter ("Show All (3)") is no code.
        static func setsACodeByHand(_ line: String) -> Bool {
            let byHand = ["HTTP \\(", "(\\(code))", "(\\(c))", "(\\(status))", "(\\(door))", "error \\(code)"]
            return byHand.contains(where: { line.contains($0) })
                || line.contains(#/\(-?\d{3,}\)/#)
                || line.contains(#/\\\((status|code|httpStatus|statusCode)\b/#)
        }

        @Test("no sentence sets a code by hand")
        func noSentenceSetsACodeByHand() throws {
            Fence.eachFile(try Tree.shared.sources(), offenders: [
                #"String(localized: "The server rejected the login (401).")"#,
                #"String(localized: "server answered \(status ?? 0)")"#,
                #"String(localized: "server answered HTTP \(answer)")"#,
            ].map { TreeFile(path: "Sources/X.swift", text: $0) }) { file in
                file.lines.filter { $0.contains("String(localized:") && Self.setsACodeByHand($0) }
            }
        }

        @Test("a counter in brackets and a number of a name are no codes")
        func aCounterIsNoCode() {
            #expect(!Self.setsACodeByHand(#"String(localized: "Show All (\(count))")"#))
            #expect(!Self.setsACodeByHand(#"String(localized: "Top 100")"#))
        }

        @Test("sentence and code are put together in one place")
        func onePlacePutsThemTogether() throws {
            let builder = #""\(sentence) (\("#
            try Fence.wholeSet(try Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/X.swift", text: #"let line = "\(sentence) (\(number))""#),
                try Tree.shared.file("Sources/Models/ErrorSentence.swift").appending(#"let line = "\(sentence) (\(number))""#),
            ]) { files in
                let places = files.flatMap { file in
                    Array(repeating: file.path, count: file.code.components(separatedBy: builder).count - 1)
                }
                return places == ["Sources/Models/ErrorSentence.swift"] ? [] : places.isEmpty ? ["nowhere"] : places
            }
        }

        /// The files that may read the system's text, each with its reason.
        static let readsTheSystemsText: [String: String] = [
            "Sources/Networking/APIClient.swift": "the reason inside `APIError.decoding`, which has its own sentence around it",
        ]

        /// The question is which text reaches a person, not which folder
        /// builds it: a download phase or a sync history entry is built far
        /// from the page that shows it.
        @Test("no text takes the system's `localizedDescription`")
        func noTextIsTheSystems() throws {
            try Fence.wholeSet(try Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/X.swift", text: "Text(error.localizedDescription)"),
                try Tree.shared.file("Sources/Networking/APIClient.swift").replacing(".localizedDescription", with: ".reason"),
            ]) { files in
                let readers = Set(files.filter { $0.code.contains(".localizedDescription") }.map(\.path))
                let named = Set(Self.readsTheSystemsText.keys)
                return readers.subtracting(named).map { "\($0) reads the system's text" }
                    + named.subtracting(readers).map { "\($0) no longer needs its exception" }
            }
        }

        /// A number no server and no system reported is made up.
        @Test("no error of the system is made by hand")
        func noMadeUpStatusCodes() throws {
            Fence.eachFile(try Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/X.swift", text: #"throw NSError(domain: "RSSProvider", code: 404)"#),
            ]) { file in
                Array(repeating: "makes an NSError", count: file.code.components(separatedBy: "NSError(domain:").count - 1)
            }
        }
    }
}
