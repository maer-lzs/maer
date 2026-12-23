// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing

/// Loads fixture files from the test bundle. They live under
/// `MaerTests/Fixtures/<subdirectory>`, but the synced folder bundles them
/// flat, every fixture at the bundle's root, so the bundle is asked by name,
/// and the subdirectory says nothing there. The loader only delivers the
/// bytes. Whether the bundled file is the one under `Fixtures/`, and whether
/// a caller names the folder that holds it, is asked by `CorpusFixtureTests`,
/// which needs the tests folder and shows as skipped without it; asked here,
/// the comparison would fall away silently in a copy without that folder.
final class CorpusFixtureToken {}
enum CorpusFixture {
    nonisolated static func data(_ name: String, ext: String, subdirectory: String) throws -> Data {
        let bundle = Bundle(for: CorpusFixtureToken.self)
        let url = bundle.url(forResource: name, withExtension: ext, subdirectory: "Fixtures/\(subdirectory)")
            ?? bundle.url(forResource: name, withExtension: ext, subdirectory: subdirectory)
            ?? bundle.url(forResource: name, withExtension: ext)
        return try Data(contentsOf: try #require(url, "fixture \(name).\(ext) not in test bundle"))
    }
}
#endif
