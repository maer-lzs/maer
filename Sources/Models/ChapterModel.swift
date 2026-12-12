// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Pure, tested validation + lookup for chapter metadata. Some server
/// items ship BROKEN chapters (overlapping, out-of-range, zero-length). The
/// player must not derive a "current chapter" / "X min left in chapter" from
/// those and show nonsense that counts down to a non-existent end. Both the
/// player AND the chapter selector work off the SAME validated list, so what
/// the selector lists and what the player shows can never disagree.
nonisolated enum ChapterModel {
    /// Keep only trustworthy chapters: positive span (end > start), non-negative
    /// start, within the book duration (when known), and not overlapping a
    /// previously kept chapter. Result is ascending and non-overlapping.
    static func validated(_ raw: [ABSChapter], duration: Double) -> [ABSChapter] {
        // A duration that is no finite number checks nothing, like none.
        let hasDuration = duration.isFinite && duration > 0
        var result: [ABSChapter] = []
        for ch in raw.sorted(by: { $0.start < $1.start }) {
            // A chapter that does not end (or start) is never kept: with no
            // finite duration nothing else would hold it.
            guard ch.start.isFinite, ch.end.isFinite, ch.end > ch.start, ch.start >= 0 else { continue }
            if hasDuration, ch.start >= duration || ch.end > duration + 1 { continue }
            if let last = result.last, ch.start < last.end { continue }   // overlaps previous
            result.append(ch)
        }
        return result
    }

    /// The chapter CONTAINING `time` in a validated list. Nil when `time` falls
    /// in a gap or past the last chapter's end, so the caller omits the chapter
    /// display instead of showing a wrong one.
    static func current(at time: Double, in validated: [ABSChapter]) -> ABSChapter? {
        validated.last { time >= $0.start && time < $0.end }
    }

    // MARK: - Coverage validation + track fallback

    /// Do the validated chapters actually cover the book? ABS ships items whose
    /// chapters stop early (coverage 7–83% seen) while the tracks + total
    /// duration are correct. Unreliable when empty, or the last chapter ENDS
    /// before 90% of the book.
    /// NOTE: uses the last chapter's END (= actual coverage), not its START as
    /// first sketched. START misclassifies legit books with few long chapters
    /// (e.g. 2 chapters of 50% each cover the whole book but start at 50%).
    static func coversBook(_ validated: [ABSChapter], duration: Double) -> Bool {
        guard duration > 0, let last = validated.last else { return false }
        return last.end / duration >= 0.9
    }

    /// The chapter list to actually USE for navigation + display, and whether it
    /// is a track/rest fallback (→ the selector shows a discreet hint):
    /// - reliable chapters → use them.
    /// - multi-track otherwise → one chapter per track (track offsets are correct).
    /// - single file otherwise → the valid chapters + a "remaining" marker.
    /// - Parameter isPodcast: podcast episodes legitimately ship PARTIAL chapter
    ///   coverage (segment markers). The < 90 % coverage heuristic must NOT
    ///   apply. Show the valid chapters as-is: no rest marker, no track fallback;
    ///   past the last chapter the player simply shows no chapter line. The
    ///   coverage fallback stays audiobook-only.
    static func resolved(chapters raw: [ABSChapter], tracks: [ABSAudioTrack], duration: Double,
                         isPodcast: Bool = false, isMusic: Bool = false)
        -> (chapters: [ABSChapter], isFallback: Bool) {
        let valid = validated(raw, duration: duration)
        // Music: a song IS the navigation unit and its chapters (one per song)
        // legitimately mirror the tracks. They must keep the song titles, never
        // become "Part N". Podcasts keep partial coverage as-is. Neither takes the
        // audiobook track/rest fallback.
        if isPodcast || isMusic { return (valid, false) }
        // A multi-file book navigates by FILE. When its chapter list merely
        // MIRRORS the file structure (one per track, aligned to track starts) it
        // is file navigation: the selector reads "Parts". Each part keeps the
        // name the server gives it ("02 - The Shadow"); a part without a name,
        // or named by its file only, reads "Part N of M".
        if tracks.count > 1, chaptersMirrorTracks(valid, tracks: tracks, duration: duration) {
            return (namedParts(trackChapters(tracks, duration: duration), names: valid.map(\.title)), true)
        }
        if coversBook(valid, duration: duration) { return (valid, false) }
        if tracks.count > 1 { return (trackChapters(tracks, duration: duration), true) }
        return (withTimeMarks(valid, duration: duration), true)
    }

    /// A detail's tracks in play order: by the server's index, else by their
    /// place. Stable, because download naming and playback order must agree.
    static func ordered(_ tracks: [ABSAudioTrack]) -> [ABSAudioTrack] {
        tracks.enumerated().sorted { l, r in
            let li = l.element.index ?? l.offset
            let ri = r.element.index ?? r.offset
            return li == ri ? l.offset < r.offset : li < ri
        }.map(\.element)
    }

    /// A detail's duration: the first that is one, finite and above 0. The
    /// one it names, else the sum of its tracks, else 0 (none known, and
    /// `validated` then checks nothing). A named 0 or a value that is no
    /// number hid the tracks' length, and a chapter past the end stayed.
    static func duration(of media: LibraryItemMedia, ordered tracks: [ABSAudioTrack]) -> Double {
        let summed = tracks.reduce(0) { $0 + ($1.duration ?? 0) }
        return [media.duration, summed].lazy.compactMap { $0 }.first { $0.isFinite && $0 > 0 } ?? 0
    }

    /// The chapters the player uses for a detail, read the same way wherever
    /// a detail is at hand.
    static func resolved(detail: LibraryItemDetail) -> (chapters: [ABSChapter], isFallback: Bool) {
        let tracks = ordered(detail.media.tracks ?? [])
        return resolved(chapters: detail.media.chapters ?? [], tracks: tracks,
                        duration: duration(of: detail.media, ordered: tracks),
                        isPodcast: ItemNamespace.isPodcastEpisode(detail.id),
                        isMusic: MusicSourceRule.isServerMusic(detail.id))
    }

    /// ONE label for every chapter-selector surface (player list button,
    /// selector sheet title, detail-page selector row). Media-type aware:
    /// music navigates tracks, a fallback book navigates parts ("Teile"), only
    /// real chapters read "Chapters". Keeps the selector wording in lockstep
    /// with the chapter names themselves.
    static func selectorLabel(isMusic: Bool, isFallback: Bool) -> String {
        if isMusic { return String(localized: "Tracks") }
        if isFallback { return String(localized: "Parts") }
        return String(localized: "Chapters")
    }

    /// Do the chapters merely mirror the file/track structure. One chapter
    /// per track, each starting at a track boundary (within tolerance)? Then they
    /// are file navigation ("parts"), not real embedded chapters.
    static func chaptersMirrorTracks(_ chapters: [ABSChapter], tracks: [ABSAudioTrack], duration: Double) -> Bool {
        guard tracks.count > 1, chapters.count == tracks.count else { return false }
        let tolerance = 2.0
        return tracks.indices.allSatisfy { i in
            abs(chapters[i].start - TrackMath.trackStart(index: i, tracks: tracks, bookDuration: duration)) <= tolerance
        }
    }

    /// The parts of a book whose chapters follow its files, under the names
    /// the server gives them, in their order; an empty name or a file's name
    /// leaves the part's own ("Part N of M").
    static func namedParts(_ parts: [ABSChapter], names: [String]) -> [ABSChapter] {
        parts.enumerated().map { i, part in
            let name = i < names.count ? names[i].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            guard !name.isEmpty, !ChapterCounting.isFileName(name) else { return part }
            return ABSChapter(id: part.id, start: part.start, end: part.end, title: name)
        }
    }

    /// One chapter per track, using the correct per-track offsets (TrackMath).
    /// Real coverage is often only a fraction (measured: Schattensaat 24 %,
    /// Kriegswirren 36 %), so these are NOT chapters. Name them "Part N of M"
    /// so they don't masquerade as a book's real chapters. Music names an
    /// unnamed song "Track N" instead (`isMusic`): a song is not a part of
    /// anything, and a single one read "Part 1 of 1".
    static func trackChapters(_ tracks: [ABSAudioTrack], duration: Double, isMusic: Bool = false) -> [ABSChapter] {
        let count = tracks.count
        return tracks.indices.map { i in
            let start = TrackMath.trackStart(index: i, tracks: tracks, bookDuration: duration)
            let end = i + 1 < tracks.count
                ? TrackMath.trackStart(index: i + 1, tracks: tracks, bookDuration: duration)
                : duration
            // A track that states its own name (a catalogue release names
            // its songs) keeps it; a book's parts have none.
            let named = tracks[i].metadata?.title.flatMap { $0.isEmpty ? nil : $0 }
            let fallback = isMusic ? String(localized: "Track \(i + 1)") : String(localized: "Part \(i + 1) of \(count)")
            return ABSChapter(id: i, start: start, end: max(end, start + 1), title: named ?? fallback)
        }
    }

    /// Step width of the jump marks. 15 minutes.
    static let step = 900.0

    /// At most this many jump marks: 500 hours at the usual step. Chosen,
    /// not measured against a stock.
    static let markLimit = 2000

    /// The width of the jump marks from `start` to `duration`: the usual
    /// 15 minutes, wider where that would make more than `markLimit` marks,
    /// so a very long title keeps its navigation. Nil for a duration that is
    /// no finite number: the server's duration comes unchecked, and an
    /// infinite one never ended the loop.
    static func markStep(from start: Double, duration: Double) -> Double? {
        guard start.isFinite, duration.isFinite else { return nil }
        let span = max(duration - start, 0)
        return max(step, span / Double(markLimit))
    }

    /// Single-file m4b with partial chapters: keep the real chapters, then cover
    /// the un-chaptered tail with jump marks every 15 minutes, named by their
    /// start time ("from 3:15", "from 3:30" …). Better than one "remaining"
    /// lump of 5 to 6 h when coverage stops early. A title without chapters
    /// gets marks only when it is longer than two steps.
    static func withTimeMarks(_ valid: [ABSChapter], duration: Double) -> [ABSChapter] {
        // Without chapters, a title of at most two steps gets no marks:
        // inventing one mark for a whole single-file item produced the
        // catalogue defect: a track kept the start wording and looked
        // frozen, because that ONE invented chapter spans the entire piece
        // and is named after second zero. Without a
        // chapter the subtitle falls back to the running clock, which is what
        // a track needs. Marks below the step width would be the same lie in
        // small: a single mark that covers everything is not navigation.
        guard !valid.isEmpty || duration > step * 2 else { return [] }
        let lastEnd = valid.last?.end ?? 0
        guard duration > lastEnd + 1 else { return valid }
        guard let width = markStep(from: lastEnd, duration: duration) else { return valid }
        var marks: [ABSChapter] = []
        var start = lastEnd
        var id = (valid.last?.id ?? -1) + 1
        while start < duration - 1 {
            let end = min(start + width, duration)
            marks.append(ABSChapter(id: id, start: start, end: end, title: markTitle(start)))
            start = end
            id += 1
        }
        return valid + marks
    }

    /// The title of a jump mark, named by its start ("from 3:15").
    static func markTitle(_ start: Double) -> String {
        String(localized: "from \(timeLabel(start))")
    }

    /// Whether a chapter's title already names its start (a jump mark): a
    /// chapter row then does not repeat the time under it.
    static func namesItsStart(_ chapter: ABSChapter) -> Bool {
        chapter.title == markTitle(chapter.start)
    }

    /// Compact h:mm:ss / m:ss label for a position in seconds.
    static func timeLabel(_ seconds: Double) -> String {
        // A time the device cannot count shows as the start.
        let t = WholeNumber.of(max(0, seconds)) ?? 0; let h = t / 3600; let m = (t % 3600) / 60; let s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
