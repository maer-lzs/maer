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
    private static let continueWidget = "LiveActivityWidget/ContinueListeningWidget.swift"
    private static let upNextWidget = "LiveActivityWidget/PodcastUpNextWidget.swift"

    private static func count(_ needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }

    @Test("Fence: the bar and the button of the Continue widget stand once each", .needsTheSources)
    func oneBarOneButton() throws {
        let widget = try Self.text(Self.continueWidget)
        #expect(Self.count("ProgressView(value:", in: widget) == 1, "the bar is built more than once")
        #expect(Self.count("Button(intent: ResumeListeningIntent", in: widget) == 1, "the button is built more than once")
    }

    @Test("Fence: every file of the app group is decoded at one place", .needsTheSources)
    func oneDecoding() throws {
        #expect(Self.count("JSONDecoder().decode(", in: try Self.text("Sources/Models/WidgetShared.swift")) == 1,
                "a widget file is decoded at more than one place, each with its own handling of a fault")
    }

    @Test("Fence: both widgets read their covers, draw a cover field and their empty face through one part each", .needsTheSources)
    func sharedParts() throws {
        let both = [try Self.text(Self.continueWidget), try Self.text(Self.upNextWidget)]
        #expect(both.allSatisfy { $0.contains("WidgetCovers.images(") && !$0.contains("url(named:") },
                "a widget reads its covers itself")
        #expect(both.allSatisfy { $0.contains("WidgetCoverTile(") }, "a widget draws its own cover field")
        #expect(both.allSatisfy { $0.contains("WidgetEmptyFace(") }, "a widget draws its own empty face")
    }
}
#endif
