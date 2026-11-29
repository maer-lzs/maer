// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A music work of Project Gutenberg plays as music: it starts in the form
/// of an album, and every tool of the player follows the one form question.
/// Its page stays the work's page, and the history keeps one row per work.
struct GutenbergMusicFormTests {
    static let music = "gut:9001"
    static let book = "gut:9002"
    static let now: Double = 1_760_000_000_000

    // MARK: - The form

    @Test("a work the stock knows as music starts as an album")
    func aKnownMusicWorkStartsAsAnAlbum() {
        #expect(GutenbergMusic.startedForm(itemId: Self.music, known: [Self.music]) == .album)
    }

    @Test("a Gutenberg work in the form of an album is music, not a member of the books tab")
    func theAlbumFormIsMusic() {
        #expect(MediaFamily.isMusicByForm(Self.music, markedForm: .album))
        #expect(!MediaFamily.booksTabMember(Self.music, markedForm: .album))
    }

    @Test("the form of the start puts the work in Listen Again and takes it out of Continue")
    func theStartMovesTheWorkToListenAgain() throws {
        let form = try #require(GutenbergMusic.startedForm(itemId: Self.music, known: [Self.music]),
                                "the start gave no form")
        let defaults: [String: Any] = [
            "localPosition.\(Self.music)": ProgressMark.entry(position: 90, duration: 0, nowMs: Self.now, form: form),
        ]
        #expect(ContinueSources.positionless(in: defaults, serverKnows: []).map(\.id) == [Self.music])
        #expect(ContinueSources.started(in: defaults, serverKnows: []).isEmpty)
    }

    @Test("the tools of the player follow the form: music skip, song commands, no speed in the car, music in the history")
    func theToolsFollowTheForm() {
        #expect(PlaybackSkip.content(forItemId: Self.music, markedForm: .album) == .music)
        #expect(RemoteCommandRule.kind(forItem: Self.music, markedForm: .album) == .songs)
        #expect(!CarPlayLayout.playerExtras(for: Self.music, markedForm: .album))
        #expect(ListenHistory.family(of: Self.music, markedForm: .album, onBookShelf: false) == .music)
    }

    @Test("Guard: the page of a Gutenberg music work is the work's page, never the album page of archive.org")
    func thePageStaysTheWork() {
        let target = PlayerSourceTargets.catalogPage(Self.music, markedForm: .album)
        if case .catalogBook(let id) = target {
            #expect(id == Self.music)
        } else {
            Issue.record("the page of a Gutenberg work is \(target)")
        }
    }

    @Test("the history keeps one row per Gutenberg work, never a song address")
    func theHistoryKeepsTheWork() {
        #expect(ListenHistory.catalogSongId(itemId: Self.music, trackIndex: 2, trackCount: 5) == Self.music)
    }

    @Test("Fence: the kind of a music work is no longer a book, and its form comes from one place", .needsTheSources)
    func theFormHasOnePlace() throws {
        let music = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Models/GutenbergMusic.swift"))
        #expect(!music.contains("stays a book"), "the comment still says a music work stays a book")
        let provider = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Providers/FreeCatalogProvider.swift"))
        #expect(provider.contains("GutenbergMusic.startedForm(itemId: itemId, known: GutenbergMusic.known)"),
                "the provider does not ask the one rule of the form")
    }

    @Test("a Gutenberg music work loads at 1.0 through the rule of all music; a remembered speed stays out")
    func aMusicWorkLoadsAtOne() {
        let music = MediaFamily.isMusicByForm(Self.music, markedForm: .album)
        #expect(PlaybackRateRule.atLoad(isMusic: music, remembered: 1.5, showRate: nil, fallback: 1.5) == 1.0)
    }

    // MARK: - What must keep working

    @Test("a Gutenberg book gets no form, stays in the books tab and opens its page")
    func aGutenbergBookStaysABook() {
        #expect(GutenbergMusic.startedForm(itemId: Self.book, known: [Self.music]) == nil)
        #expect(MediaFamily.booksTabMember(Self.book, markedForm: nil))
        if case .catalogBook = PlayerSourceTargets.catalogPage(Self.book, markedForm: nil) {} else {
            Issue.record("the page of a Gutenberg book moved")
        }
    }

    @Test("without a stock read a music work gets no form: never guessed")
    func withoutTheStockNothingIsGuessed() {
        #expect(GutenbergMusic.startedForm(itemId: Self.music, known: []) == nil)
        #expect(MediaFamily.booksTabMember(Self.music, markedForm: nil))
    }

    @Test("archive.org: an album keeps its album page, a work its book page, a song its release")
    func archiveKeepsItsForms() {
        if case .catalogAlbum(let id) = PlayerSourceTargets.catalogPage("lva:alb", markedForm: .album) {
            #expect(id == "lva:alb")
        } else { Issue.record("an archive album lost its page") }
        if case .catalogBook = PlayerSourceTargets.catalogPage("lva:wrk", markedForm: .work) {} else {
            Issue.record("an archive work lost its page")
        }
        if case .catalogAlbum(let id) = PlayerSourceTargets.catalogPage("lva:alb#2", markedForm: nil) {
            #expect(id == "lva:alb")
        } else { Issue.record("an archive song lost its release") }
        #expect(!MediaFamily.booksTabMember("lva:alb#2", markedForm: nil))
        #expect(MediaFamily.booksTabMember("lva:wrk", markedForm: .work))
    }

    @Test("Jamendo and Musopen are music by their id, LibriVox is a book")
    func theOtherCataloguesKeepTheirKind() {
        #expect(MediaFamily.isMusicByForm(FreeCatalog.jamendoPrefix + "1"))
        #expect(MediaFamily.isMusicByForm(MusopenCatalog.prefix + "1"))
        #expect(MediaFamily.booksTabMember(FreeCatalog.librivoxPrefix + "1", markedForm: nil))
    }

    @Test("the history of an archive album still writes the song address")
    func anArchiveAlbumKeepsItsSongs() {
        #expect(ListenHistory.catalogSongId(itemId: "lva:alb", trackIndex: 2, trackCount: 5) == "lva:alb#2")
    }
}
#endif
