// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The widgets build each of their parts once: the bar, the button, the
/// reading of a file of the app group, the covers, the cover field and the
/// empty face.
struct WidgetOnePlaceTests {
    @Test("a file of the app group that does not read says so, apart from no file")
    func anUnreadableFileIsNoMissingFile() {
        let read = AppGroupFile.read(WidgetSnapshot.self, data: Data("no snapshot".utf8))
        if case .unreadable = read {} else { Issue.record("an unreadable file reads as no file: \(read)") }
    }
}

struct WidgetOnePlaceFenceTests {
    private static func text(_ path: String) throws -> String {
        SyncContractFenceTests.stripped(try SourceTree.text(SourceTree.root.appendingPathComponent(path)))
    }
    private static func count(_ needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }

}
#endif
