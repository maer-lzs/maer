// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Every tile of a mixed row says its kind, from the one glyph table;
/// the storage lines carry the same glyphs.
struct MixedRowGlyphTests {
    @Test("kind and placeholder ask the same mapping")
    func kindAndPlaceholderAgree() {
        let ids = ["rss:feed#e1", "abspod:p1:e1", "sub:album:a1", "jf:album:a1", "jf:book:b1",
                   "radio:s1", "lv:123", "gut:9", "lva:work", "lva:work#2", "jam:7", "li-1", "zzz:x"]
        for id in ids {
            for form: ProgressMark.StartedForm? in [nil, .album] {
                #expect((MediaFamily.kind(for: id, markedForm: form)?.systemImage ?? "waveform")
                        == MediaFamily.placeholderSymbol(for: id, markedForm: form), "\(id) \(String(describing: form))")
            }
        }
        #expect(MediaFamily.kind(for: "zzz:x") == nil, "an id no family knows is marked with nothing")
        #expect(MediaFamily.kind(for: "lva:work", markedForm: .album) == .music)
    }

    static func count(_ needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }

    @Test("a tile of the music share shows a note until its work is started, then the form it was started in")
    func theClassicalPlaceholder() {
        let music = MediaType.music.systemImage
        #expect(BrowseMix.musicPlaceholder(for: "lva:work", started: nil) == music, "a classical work not started yet shows a book")
        #expect(BrowseMix.musicPlaceholder(for: "lva:work", started: .album) == music)
        #expect(MediaFamily.placeholderSymbol(for: "lva:work") != music, "without the form the work is a reading, so the case measures nothing")
    }
}
#endif
