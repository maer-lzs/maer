// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The name of today's export is one constant beside the folder of exports,
/// `LocalAddress.exportName`; the export is written through it. The
/// name a build before the folder of exports wrote, `oldExportName`, stays a
/// literal of its own: the start clears that file by it, and it must not
/// move when today's name changes.
struct ExportNameFenceTests {
    static let literal = "\"maer-subscriptions.opml\""

    @Test("an export stands under today's name in the folder of exports, whole, and an older one is replaced")
    func thePageTakesTheConstant() throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let folder = own.file("exports")
        #expect(LocalAddress.export("<opml>first</opml>", folder: folder).sentence == nil)
        let file = try #require(LocalAddress.export("<opml>second</opml>", folder: folder).file)
        #expect(file.lastPathComponent == LocalAddress.exportName)
        #expect(LocalAddress.exportedFile(file, folder: folder) == file, "the share does not take the file")
        #expect(try String(contentsOf: file, encoding: .utf8) == "<opml>second</opml>")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [LocalAddress.exportName])
    }

    @Test("today's name and the old one are each the file the app writes and clears")
    func theNames() {
        #expect(LocalAddress.exportName == "maer-subscriptions.opml")
        #expect(LocalAddress.oldExportName == "maer-subscriptions.opml")
    }
}
#endif
