// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The name of today's export is one constant beside the folder of exports,
/// `LocalAddress.exportName`; the page of the source writes through it. The
/// name a build before the folder of exports wrote, `oldExportName`, stays a
/// literal of its own: the start clears that file by it, and it must not
/// move when today's name changes.
struct ExportNameFenceTests {
    static let literal = "\"maer-subscriptions.opml\""

    @Test("the page of the source writes the export through the constant", .needsTheSources)
    func thePageTakesTheConstant() throws {
        let page = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Views/PodcastSourceView.swift"))
        #expect(page.contains("LocalAddress.exportName"), "die Seite nimmt die Konstante nicht")
        #expect(!page.contains(Self.literal), "die Seite schreibt den Namen selbst")
    }

    @Test("the name stands as a literal only beside the folder of exports", .needsTheSources)
    func theLiteralStaysInLocalAddress() throws {
        var found: [String: Int] = [:]
        for file in ProjectFileIntegrityTests.sourceFiles() {
            let count = try SourceTree.text(file).components(separatedBy: Self.literal).count - 1
            if count > 0 { found[file.lastPathComponent, default: 0] += count }
        }
        #expect(found == ["LocalAddress.swift": 2], "der Name steht ausserhalb: \(found)")
    }

    @Test("today's name and the old one are each the file the app writes and clears")
    func theNames() {
        #expect(LocalAddress.exportName == "maer-subscriptions.opml")
        #expect(LocalAddress.oldExportName == "maer-subscriptions.opml")
    }

    @Test("the old name stays a literal of its own", .needsTheSources)
    func theOldNameIsFixed() throws {
        let text = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Views/LocalAddress.swift"))
        #expect(text.contains("static let oldExportName = \(Self.literal)"))
    }
}
#endif
