// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
@testable import Maer

/// The one row of album and playlist lists, and its mark for the song
/// that plays.
struct TrackRowTests {
    @Test("The row of an album or a server playlist plays when its entry is at the row's chapter")
    func aRowOfAnEntryPlaysAtItsChapter() {
        let row = TrackPlaying.Row(entryId: "sub:playlist:pl-1", start: 148, ownId: "sub:song:tr-2")
        #expect(TrackPlaying.isCurrent(row, playingId: "sub:playlist:pl-1", playingChapterStart: 148))
        #expect(TrackPlaying.isCurrent(row, playingId: "sub:playlist:pl-1", playingChapterStart: 148.2))
        #expect(!TrackPlaying.isCurrent(row, playingId: "sub:playlist:pl-1", playingChapterStart: 0),
                "another song of the same entry")
        #expect(!TrackPlaying.isCurrent(row, playingId: "sub:album:al-3", playingChapterStart: 148),
                "another entry at the same time")
        #expect(!TrackPlaying.isCurrent(row, playingId: nil, playingChapterStart: 148), "nothing plays")
        #expect(!TrackPlaying.isCurrent(row, playingId: "sub:playlist:pl-1", playingChapterStart: nil))
    }

    @Test("A song that plays on its own (shuffle, device playlist) marks its row")
    func aSongPlayedOnItsOwnMarksItsRow() {
        let inList = TrackPlaying.Row(entryId: "sub:playlist:pl-1", start: 148, ownId: "sub:song:tr-2")
        #expect(TrackPlaying.isCurrent(inList, playingId: "sub:song:tr-2", playingChapterStart: 0))
        let onDevice = TrackPlaying.Row(ownId: "sub:song:tr-2")
        #expect(TrackPlaying.isCurrent(onDevice, playingId: "sub:song:tr-2", playingChapterStart: nil))
        #expect(!TrackPlaying.isCurrent(onDevice, playingId: "sub:song:tr-9", playingChapterStart: nil))
    }

    @Test("An album row names the artist of the song only if it is not the artist of the album")
    func anAlbumRowNamesOnlyADifferentArtist() {
        #expect(TrackRowArtist.inAlbum(song: "Ayato", album: "Ayato") == nil, "an album of one artist")
        #expect(TrackRowArtist.inAlbum(song: "  björk ", album: "Bjork") == nil, "case, accents and spaces are no difference")
        #expect(TrackRowArtist.inAlbum(song: "Nina Simone", album: "Various Artists") == "Nina Simone", "a sampler")
        #expect(TrackRowArtist.inAlbum(song: "Ayato feat. Mio", album: "Ayato") == "Ayato feat. Mio")
        #expect(TrackRowArtist.inAlbum(song: "Ayato", album: nil) == "Ayato", "an album without an artist")
        #expect(TrackRowArtist.inAlbum(song: "Ayato", album: " ") == "Ayato")
        #expect(TrackRowArtist.inAlbum(song: nil, album: "Various Artists") == nil, "a song without an artist")
        #expect(TrackRowArtist.inAlbum(song: "", album: "Ayato") == nil)
    }

    @Test("The mark moves while playing and stands still in the pause")
    func theMarkMovesOnlyWhilePlaying() {
        let still = (0..<3).map { PlayingBars.share(bar: $0, at: 1, moving: false) }
        #expect(still == (0..<3).map { PlayingBars.share(bar: $0, at: 99, moving: false) }, "pause stands still")
        #expect(PlayingBars.share(bar: 0, at: 0.1, moving: true) != PlayingBars.share(bar: 0, at: 0.4, moving: true))
        for t in stride(from: 0.0, to: 3, by: 0.05) {
            let share = PlayingBars.share(bar: 1, at: t, moving: true)
            #expect(share >= 0.25 && share <= 1)
        }
    }

    /// The one row says what it is given: a playlist's leads with the cover
    /// and names the artist, an album's leads with the number.
    @Test("the one row draws the cover or the number, and the artist when it has one")
    @MainActor
    func everyListDrawsTheOneRow() async throws {
        let red = try await ViewPicture.cover(.red)
        let inPlaylist = TrackRowLabel(lead: .cover(red, placeholder: "music.note"), title: "Lied", artist: "Ayato")
        let inAlbum = TrackRowLabel(lead: .number(4), title: "Lied")
        #expect(height(of: inPlaylist) > height(of: inAlbum), "the row of a playlist draws neither cover nor artist")
        #expect(height(of: TrackRowLabel(lead: .number(4), title: "Lied", artist: "Ayato")) > height(of: inAlbum),
                "the row leaves out the artist")
        let isRed: (ViewPicture.Pixel) -> Bool = { $0.red > 200 && $0.green < 100 && $0.blue < 100 }
        let drawn = try ViewPicture(inPlaylist, width: 340), numbered = try ViewPicture(inAlbum, width: 340)
        let cover = try #require(drawn.box(where: isRed), "the row of a playlist draws no cover")
        #expect(cover.minX < 2 && cover.width >= 38, "the cover does not lead: \(cover)")
        #expect(numbered.box(where: isRed) == nil, "the precondition: only the cover is red")
    }

    /// The row as laid out at a phone's width and the given text size.
    @MainActor
    private func height(of label: some View, at size: DynamicTypeSize = .large) -> CGFloat {
        UIHostingController(rootView: label.environment(\.dynamicTypeSize, size))
            .sizeThatFits(in: CGSize(width: 340, height: CGFloat.greatestFiniteMagnitude)).height
    }

    /// A rule's reason is longer than a line: without a limit it stands
    /// whole and the row grows, at the default size beyond one line and at
    /// xxxL beyond two, where two lines cut it; a track keeps one line, and
    /// a short reason takes no more room without a limit.
    @Test("the reason of a rule stands whole in every text size; a song stays one line")
    @MainActor
    func aRulesReasonStandsWholeAtEverySize() {
        let reason = RoutineWords.answer(.showUnknown)
        let short = RoutineWords.rule(.newest)
        func row(_ lines: Int?, _ text: String) -> TrackRowLabel {
            TrackRowLabel(lead: .cover(nil, placeholder: "mic"), title: "Sendung", unavailable: text, secondLines: lines)
        }
        #expect(TrackRowLabel(lead: .number(1), title: "Lied").secondLines == 1, "a track keeps one line")
        #expect(height(of: row(nil, reason)) > height(of: row(1, reason)), "the reason is cut after one line")
        #expect(height(of: row(nil, reason), at: .xxxLarge) > height(of: row(2, reason), at: .xxxLarge),
                "at xxxL two lines cut the reason")
        #expect(height(of: row(nil, short)) == height(of: row(1, short)), "a short reason grows the row")
    }

    /// The row a list page draws for a rule, not only the label it is made
    /// of. That the lists of songs lift no limit is `EdgeFenceTests`.
    @Test("the row of a rule takes as many lines for the reason as it needs")
    @MainActor
    func onlyTheRuleLiftsTheLimit() throws {
        let rule = try #require(RoutineRule(kind: .newest, feedKey: "aaaa"))
        let drawn = RoutineRuleRow(line: RoutinePlayback.Line(rule: rule, show: nil, answer: .showUnknown), carried: nil, cover: nil)
        let cut = TrackRowLabel(lead: .cover(nil, placeholder: "mic"), title: "Sendung", unavailable: RoutineWords.answer(.showUnknown))
        #expect(height(of: drawn) > height(of: cut), "the row of a rule cuts its reason")
    }
}
#endif
