// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Audiobookshelf drops the place that comes with "not finished" over a
    /// finished entry. `AudiobookshelfStand` pairs the two, so nobody else
    /// writes the field.
    @Suite struct AudiobookshelfStandFenceTests {
        @Test("only AudiobookshelfStand names the finished field of a write")
        func oneTypeNamesTheField() throws {
            let files = try Tree.shared.sources().filter { $0.name != "AudiobookshelfStand.swift" }
            #expect(files.count > 100, "the sources did not read")
            let offenders = ["let body: [String: Any] = [\"currentTime\": at, \"isFinished\": false]", "body[\"isFinished\"] = done"]
                .map { TreeFile(path: "Sources/Networking/X.swift", text: $0) }
            Fence.eachFile(files, offenders: offenders) { file in
                file.text.matches(of: /"isFinished"\s*(?::|\]\s*=)/).map { "the finished field is written here: \($0.output)" }
            }
        }
    }
}
