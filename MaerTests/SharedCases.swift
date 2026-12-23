// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The form of every shared case file, so no file quietly takes a shape
/// that only one side reads.
struct SharedCasesFenceTests {
    static func files() throws -> [URL] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Shared")
        return SourceTree.files(under: root).filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }
    }

    @Test("Fence: the reader refuses decimals and reads whole numbers, null, lists and objects")
    func theReaderRefusesDecimals() throws {
        let whole = try JSONDecoder().decode(JSONValue.self, from: Data("{\"a\": [1, null, \"s\", true], \"b\": {\"c\": 2}}".utf8))
        #expect(whole["a"]?.array?.count == 4 && whole["b"]?["c"]?.int == 2)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(JSONValue.self, from: Data("{\"seconds\": 1.5}".utf8))
        }
    }
}
#endif
