// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What takes a person's state on every device runs only out of a
    /// confirmation.
    @Suite struct ConfirmFenceTests {
        static let calls = ["markAllEpisodes(played: false)", ".delete(playlistId:"]
        static let questions = [".confirmationDialog(", ".asksBeforeDeletingPlaylist("]

        /// The code without the closures of the questions.
        static func outsideTheQuestions(_ code: String) -> String {
            // A card is handed what its own question runs.
            var rest = code.replacingOccurrences(of: "delete: { store.delete(playlistId:", with: "delete: {")
            for question in questions {
                while let start = rest.range(of: question) {
                    var index = start.upperBound
                    /// Past the bracket that closes what is open here.
                    func close(_ open: Character, _ end: Character) {
                        var depth = 1
                        while index < rest.endIndex, depth > 0 {
                            if rest[index] == open { depth += 1 }
                            if rest[index] == end { depth -= 1 }
                            index = rest.index(after: index)
                        }
                    }
                    close("(", ")")
                    if rest[index...].hasPrefix(" {") {
                        index = rest.index(index, offsetBy: 2)
                        close("{", "}")
                    }
                    rest.removeSubrange(start.lowerBound..<index)
                }
            }
            return rest
        }

        @Test("unplaying a whole show and deleting a playlist happen only behind their question")
        func whatTakesStateAsksFirst() throws {
            let files = try Tree.shared.sources().filter { file in
                file.path.hasPrefix("Sources/Views/") && Self.calls.contains { file.squeezed.contains($0) }
            }
            #expect(files.count >= 3, "the fence found only \(files.map(\.path))")
            let offenders = ["Button(\"All\") { markAllEpisodes(played: false) }",
                             ".confirmationDialog(\"Sure?\", isPresented: $asks) { Button(\"Yes\") {} } Button { store.delete(playlistId: id) }"]
                .map { TreeFile(path: "Sources/Views/X.swift", text: $0) }
            Fence.eachFile(files, offenders: offenders) { file in
                let open = Self.outsideTheQuestions(file.squeezed)
                return Self.calls.filter { open.contains($0) }.map { "\($0) runs without its question" }
            }
        }
    }
}
