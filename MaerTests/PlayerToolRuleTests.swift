// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// One case per kind on the rule, and the whole table: the assignment is
/// positive, no kind inherits a tool for not being another.
struct PlayerToolRuleTests {
    private func input(_ content: PlayerToolRule.Content, bookmarks: Bool = false,
                       lyrics: Bool = false, transcript: Bool = false,
                       catalogue: Bool = false) -> PlayerToolRule.Input {
        .init(content: content, providerKeepsBookmarks: bookmarks,
              hasLyrics: lyrics, hasTranscript: transcript, isCatalogue: catalogue)
    }

    /// The rule with drive mode's gate open, the form these cases describe.
    private func open(_ input: PlayerToolRule.Input) -> Set<PlayerToolRule.Tool> {
        PlayerToolRule.tools(for: input, driveModeOpen: true)
    }

    @Test("with the gate closed, drive mode exists in no kind, and the gate is shut")
    func driveModeClosed() {
        #expect(!DriveModeGate.isOpen)
        for content in [PlayerToolRule.Content.spokenWord, .music, .liveStream] {
            #expect(!PlayerToolRule.tools(for: input(content)).contains(.driveMode))
        }
    }

    /// Every entry ends in `enter()` (`isActive` has a private setter), and
    /// the shortcut is not offered; the settings section and the phrases are
    /// held by `DriveModeGateFenceTests` in `tools/fences`.
    @Test("with the gate closed no entry reaches drive mode, and Shortcuts does not offer it")
    @MainActor
    func noEntryReachesDriveMode() {
        let controller = DriveModeController()
        defer { controller.exit() }
        controller.enter()
        #expect(!controller.isActive, "drive mode started past its gate")
        #expect(!DriveModeIntent.isDiscoverable, "Shortcuts offers drive mode")
    }

    @Test("an audiobook from the server shows queue, bookmarks, drive mode, heard, playlist")
    func serverBook() {
        let tools = open(input(.spokenWord, bookmarks: true))
        #expect(tools == [.queue, .bookmarks, .driveMode, .markFinished, .playlist])
    }

    @Test("a catalog audiobook has no bookmarks, but a source and the heard mark")
    func catalogueBook() {
        let tools = open(input(.spokenWord, catalogue: true))
        #expect(tools == [.queue, .driveMode, .markFinished, .playlist, .source])
    }

    @Test("an episode with a transcript shows it, without bookmarks")
    func episodeWithTranscript() {
        let tools = open(input(.spokenWord, transcript: true))
        #expect(tools == [.queue, .driveMode, .transcript, .markFinished, .playlist])
    }

    /// The decision: for music the heard mark is dropped.
    @Test("Music has no heard mark, but a playlist and found lyrics")
    func music() {
        let tools = open(input(.music, lyrics: true))
        #expect(!tools.contains(.markFinished))
        #expect(tools == [.queue, .driveMode, .lyrics, .playlist])
    }

    @Test("Catalog music carries the source, otherwise like music")
    func catalogueMusic() {
        let tools = open(input(.music, catalogue: true))
        #expect(tools == [.queue, .driveMode, .playlist, .source])
    }

    /// A stream is never heard and is in no playlist: only the
    /// two tools that belong to no title.
    @Test("Radio shows only queue and drive mode")
    func radio() {
        #expect(open(input(.liveStream)) == [.queue, .driveMode])
    }

    /// The rule assigns positively: each kind names its own tools. The
    /// `switch` has no `default`, so a new kind asks for its line here.
    private static func ofKind(_ content: PlayerToolRule.Content) -> Set<PlayerToolRule.Tool> {
        switch content {
        case .spokenWord: [.markFinished, .playlist]
        case .music: [.playlist]
        case .liveStream: []
        }
    }

    @Test("every kind with every source: its own tools, plus one tool for each thing the source knows",
          arguments: [PlayerToolRule.Content.spokenWord, .music, .liveStream])
    func theWholeTable(content: PlayerToolRule.Content) {
        for bits in 0..<16 {
            let (bookmarks, lyrics, transcript, catalogue) = (bits & 1 != 0, bits & 2 != 0, bits & 4 != 0, bits & 8 != 0)
            var expected = Self.ofKind(content).union([.queue, .driveMode])
            if bookmarks { expected.insert(.bookmarks) }
            if lyrics { expected.insert(.lyrics) }
            if transcript { expected.insert(.transcript) }
            if catalogue { expected.insert(.source) }
            #expect(open(input(content, bookmarks: bookmarks, lyrics: lyrics, transcript: transcript, catalogue: catalogue)) == expected,
                    "\(content) with bits \(bits)")
        }
    }
}
#endif
