// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
@testable import Maer

/// A folder of a test's own for files and databases, gone with `remove`:
///
///     let own = try OwnFolder()
///     defer { own.remove() }
nonisolated struct OwnFolder {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("own-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func file(_ name: String) -> URL { url.appendingPathComponent(name) }

    /// A file with these bytes, its folders made as needed.
    @discardableResult
    func write(_ data: Data, to name: String) throws -> URL {
        let target = file(name)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: target)
        return target
    }

    /// A database here; the same name opens the same file again, as after a
    /// restart.
    @MainActor
    func database(_ name: String = "maer.sqlite") -> MaerDatabase { MaerDatabase(path: file(name).path) }

    /// The cleanup of the temporary folder is the system's as well.
    func remove() { try? FileManager.default.removeItem(at: url) }
}
#endif
