// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// A question that a titled button opens hangs on that button. Hung on
    /// the form, iOS shows it at the top of the page with its arrow on
    /// another row.
    @Suite struct QuestionOnItsButtonFenceTests {
        /// The flags a titled button sets whose question hangs elsewhere in
        /// the file. Between the button and its question only modifiers may
        /// stand. A flag that opens no confirmation dialog is none of these.
        static func strayQuestions(in file: TreeFile) -> [String] {
            let code = file.squeezed
            return code.matches(of: /Button\("[^"]*"[^{}]*\) \{ (\w+) = true \}/).compactMap { button in
                let flag = String(button.output.1)
                let opens = "isPresented: $\(flag),"
                let questions = code.components(separatedBy: ".confirmationDialog(").dropFirst()
                    .filter { ($0.components(separatedBy: "{").first ?? "").replacingOccurrences(of: ")", with: ",").contains(opens) }
                guard !questions.isEmpty else { return nil }
                let after = code[button.range.upperBound...]
                guard let chain = after.prefixMatch(of: /(?: \.\w+\([^(){}]*\))* \.confirmationDialog\([^{}]*/),
                      chain.output.replacingOccurrences(of: ")", with: ",").contains(opens) else {
                    return "the question of \(flag) does not hang on its button"
                }
                return nil
            }
        }

        @Test("a question a titled button opens hangs on that button")
        func theQuestionHangsOnItsButton() throws {
            let form = """
            Form {
                Button("Disconnect", role: .destructive) { asks = true }
                    .disabled(isBusy)
            }
            .confirmationDialog("Disconnect", isPresented: $asks, titleVisibility: .visible) { Button("Yes") {} }
            """
            let short = "Button(\"Go\") { asks = true }\nText(\"x\")\n.confirmationDialog(\"Go\", isPresented: $asks) {}"
            try Fence.eachFile(Tree.shared.files(in: ["Sources/Views"]),
                               offenders: [form, short].map { TreeFile(path: "Sources/Views/X.swift", text: $0) },
                               rule: Self.strayQuestions)
        }

        @Test("the reader passes a question on its button and a flag that opens a sheet")
        func theReader() {
            let hung = "Button(\"Go\") { asks = true }\n.disabled(b)\n.confirmationDialog(\"Go\", isPresented: $asks) {}"
            let sheet = "Button(\"Go\") { shows = true }\nText(\"x\").sheet(isPresented: $shows) {}"
            #expect(Self.strayQuestions(in: TreeFile(path: "Sources/Views/X.swift", text: hung)).isEmpty)
            #expect(Self.strayQuestions(in: TreeFile(path: "Sources/Views/X.swift", text: sheet)).isEmpty)
        }
    }
}
