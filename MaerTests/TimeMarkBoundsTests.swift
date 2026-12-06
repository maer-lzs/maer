// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The jump marks of a title ran in steps of 15 minutes up to its duration,
/// and the duration comes from the server unchecked: an infinite one never
/// ended, 1e12 seconds built about a billion marks. A finite duration keeps
/// its navigation with at most 2000 marks, the step growing past 500 hours;
/// only an infinite or no number gives none.
struct TimeMarkBoundsTests {
    @Test("the rule: 15 minutes up to 2000 marks, a wider step beyond, nothing for infinity or no number")
    func theRule() {
        #expect(ChapterModel.markStep(from: 0, duration: 3_600) == 900)
        #expect(ChapterModel.markStep(from: 600, duration: 3_600) == 900)
        #expect(ChapterModel.markStep(from: 0, duration: 900 * 2_000) == 900)
        #expect(ChapterModel.markStep(from: 0, duration: 1e12) == 1e12 / 2_000)
        #expect(ChapterModel.markStep(from: 0, duration: .infinity) == nil)
        #expect(ChapterModel.markStep(from: 0, duration: .nan) == nil)
    }

    @Test("an hour without chapters gets the marks of today")
    func anHourAsToday() {
        let marks = ChapterModel.withTimeMarks([], duration: 3_600)
        #expect(marks.map(\.start) == [0, 900, 1_800, 2_700])
        #expect(marks.last?.end == 3_600)
    }

    @Test("after a real chapter the marks start at its end, as today")
    func afterARealChapter() {
        let real = ABSChapter(id: 0, start: 0, end: 600, title: "One")
        let marks = ChapterModel.withTimeMarks([real], duration: 3_600)
        #expect(marks.map(\.start) == [0, 600, 1_500, 2_400, 3_300])
    }

    @Test("1e12 seconds keep their navigation with at most 2000 marks")
    func aHugeDurationKeepsMarks() {
        let marks = ChapterModel.withTimeMarks([], duration: 1e12)
        #expect(marks.count >= 1_999 && marks.count <= ChapterModel.markLimit, "\(marks.count) marks")
        #expect(marks.last?.end == 1e12)
    }

    @Test("an infinite duration returns at once with the real chapters only")
    func infinityReturnsAtOnce() {
        let real = ABSChapter(id: 0, start: 0, end: 600, title: "One")
        #expect(ChapterModel.withTimeMarks([real], duration: .infinity) == [real])
        #expect(ChapterModel.withTimeMarks([real], duration: .nan) == [real])
    }
}
#endif
