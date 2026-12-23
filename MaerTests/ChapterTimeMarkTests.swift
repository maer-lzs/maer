// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A jump mark names its start ("from 15:00"); the chapter row says the time
/// once, not twice.
struct ChapterTimeMarkTests {
    @Test("a jump mark of a partly chaptered file names its start")
    func jumpMarksNameTheirStart() {
        let real = ABSChapter(id: 0, start: 0, end: 600, title: "Prolog")
        let resolved = ChapterModel.withTimeMarks([real], duration: 3600)
        #expect(resolved.count > 1)
        #expect(!ChapterModel.namesItsStart(resolved[0]))
        for mark in resolved.dropFirst() {
            #expect(ChapterModel.namesItsStart(mark), "\(mark.title)")
        }
    }

    @Test("a real chapter called like a time keeps its time line unless it is its own start")
    func onlyTheOwnStartCounts() {
        let other = ABSChapter(id: 1, start: 900, end: 1800, title: ChapterModel.markTitle(600))
        #expect(!ChapterModel.namesItsStart(other))
    }

    @Test("the time under a chapter's title: its start, and none under a jump mark that names it already")
    func theTimeLine() {
        #expect(ChapterModel.timeLine(ABSChapter(id: 0, start: 900, end: 1800, title: "The Storm")) == ClockText.position(900))
        #expect(ChapterModel.timeLine(ABSChapter(id: 1, start: 900, end: 1800, title: ChapterModel.markTitle(900))) == nil,
                "the row says the start twice")
        #expect(ChapterModel.timeLine(ABSChapter(id: 2, start: 900, end: 1800, title: ChapterModel.markTitle(600))) != nil,
                "a chapter called like another time lost its own")
    }
}
#endif
