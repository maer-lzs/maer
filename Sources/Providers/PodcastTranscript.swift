// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// `podcast:transcript` parsing. SRT, WebVTT and the Podcasting-2.0
/// JSON shape, sniffed by CONTENT (the tag's `type` attribute is community
/// data and lies). Everything maps onto the SAME `SongLyrics` shape the
/// lyrics panel renders. One synced-text surface, no second
/// panel idiom). Pure + tested; an unparseable document yields nil and the
/// player entry simply stays away (no false affordance).
nonisolated enum PodcastTranscript {
    /// Whether a transcript address from a feed is fetched at all: only
    /// over https with a host. Pure.
    static func fetchable(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && !(url.host ?? "").isEmpty
    }

    /// Whether the tag names a form `parse` reads: SRT, WebVTT or JSON, by
    /// its type, or by the ending of the address where the type says
    /// nothing. An order among the addresses of one episode, never a gate:
    /// what is read is decided by the content. Pure.
    static func namesReadableForm(type: String?, url: String) -> Bool {
        let type = type?.lowercased() ?? ""
        if ["vtt", "srt", "subrip", "json"].contains(where: type.contains) { return true }
        guard !type.contains("html"), !type.contains("plain") else { return false }
        return ["vtt", "srt", "json"].contains((URL(string: url)?.pathExtension ?? "").lowercased())
    }

    /// The largest transcript read: a long episode's VTT is a few hundred
    /// kilobytes; ten megabytes leaves room and stops a file of any size.
    static let maxBytes = 10_000_000

    /// Whether an answer is refused before its body is read: its stated
    /// length lies beyond the limit. Pure.
    static func refusesBefore(contentLength: Int64?) -> Bool {
        guard let contentLength else { return false }
        return contentLength > Int64(exactly: maxBytes) ?? .max
    }

    /// Whether the reading stops: what arrived so far lies beyond the
    /// limit, also when the answer stated no length or a false one. Pure.
    static func stopsReading(received: Int) -> Bool {
        received > maxBytes
    }

    /// Whether an answer may stand for the rest of the session: a document
    /// the server sent (2xx, even one that does not parse) and a clean
    /// "there is none" (`StatusMeaning.isAbsence`). A transport failure, a
    /// pause, a refusal or a server error says nothing about the
    /// transcript, so the next look asks again. `status` is nil without an
    /// HTTP answer.
    static func remembers(status: Int?) -> Bool {
        guard let status else { return false }
        return (200...299).contains(status) || StatusMeaning.from(status: status).isAbsence
    }

    static func parse(_ data: Data) -> SongLyrics? {
        guard let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lines: [LyricsLine]
        if trimmed.hasPrefix("WEBVTT") {
            lines = parseCues(trimmed, header: true)
        } else if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            lines = parseJSON(data)
        } else if trimmed.range(of: "-->") != nil {
            lines = parseCues(trimmed, header: false)   // SRT
        } else {
            return nil
        }
        guard !lines.isEmpty else { return nil }
        return SongLyrics(synced: lines.contains { $0.start != nil }, lines: lines)
    }

    /// SRT and VTT share the cue structure: optional index line, a
    /// "start --> end" line, then text lines until a blank line.
    static func parseCues(_ text: String, header: Bool) -> [LyricsLine] {
        var out: [LyricsLine] = []
        var currentStart: Double?
        var currentText: [String] = []
        func flush() {
            let body = currentText.joined(separator: " ")
                .trimmingCharacters(in: .whitespaces)
            if let start = currentStart, !body.isEmpty {
                out.append(LyricsLine(start: start, text: body))
            }
            currentStart = nil
            currentText = []
        }
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { flush(); continue }
            // The header and a comment stand between cues; inside one the
            // same words are spoken.
            if header, currentStart == nil, line.hasPrefix("WEBVTT") || line.hasPrefix("NOTE") { continue }
            if let range = line.range(of: "-->") {
                flush()
                currentStart = timestamp(String(line[..<range.lowerBound]).trimmingCharacters(in: .whitespaces))
                continue
            }
            // A pure cue-index line (SRT) opens a cue. Skip it.
            if currentStart == nil, Int(line) != nil { continue }
            if currentStart != nil {
                // Strip inline VTT voice/markup tags (<v Speaker>, <i>, …).
                currentText.append(stripTags(line))
            }
        }
        flush()
        return out
    }

    /// Podcasting-2.0 JSON: {"segments":[{"startTime": 1.2, "body": "…"}]}.
    static func parseJSON(_ data: Data) -> [LyricsLine] {
        struct Segment: Decodable {
            let startTime: Double?
            let body: String?
        }
        struct Doc: Decodable { let segments: [Segment]? }
        guard let doc = try? JSONDecoder().decode(Doc.self, from: data) else { return [] }
        return (doc.segments ?? []).compactMap { segment in
            guard let body = segment.body?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !body.isEmpty else { return nil }
            return LyricsLine(start: segment.startTime, text: body)
        }
    }

    /// "HH:MM:SS.mmm" / "MM:SS.mmm" / SRT's comma variant → seconds.
    static func timestamp(_ raw: String) -> Double? {
        let cleaned = raw.replacingOccurrences(of: ",", with: ".")
        let parts = cleaned.split(separator: ":").map(String.init)
        guard !parts.isEmpty, parts.count <= 3,
              let seconds = Double(parts.last ?? "") else { return nil }
        var total = seconds
        if parts.count >= 2, let minutes = Double(parts[parts.count - 2]) { total += minutes * 60 }
        if parts.count == 3, let hours = Double(parts[0]) { total += hours * 3600 }
        // A mark that is endless or no number is none; before, it became a
        // line's start.
        return total.isFinite ? total : nil
    }

    static func stripTags(_ line: String) -> String {
        var out = ""
        var inTag = false
        for ch in line {
            if ch == "<" { inTag = true; continue }
            if ch == ">" { inTag = false; continue }
            if !inTag { out.append(ch) }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }
}

/// A file a feed names beside an episode: its transcript, its chapters. The
/// feed is anybody's, so the size is bounded before and during the read.
@MainActor
enum FeedSideFile {
    /// The answer's head and its body in chunks as they arrive, so the limit
    /// holds before and during the download. A seam for the witness.
    typealias Read = @MainActor (URLRequest) async throws -> (HTTPURLResponse?, AsyncThrowingStream<Data, Error>)
    static let overTheNetwork: Read = { try await HTTP.chunks(for: $0, lane: .api) }

    /// The whole body; nil, with its line, when it lies beyond the limit or
    /// the read failed. `status` is nil for a read that failed or broke.
    static func body(of url: URL, what: String, read: Read) async -> (data: Data?, status: Int?) {
        do {
            let (response, chunks) = try await read(URLRequest(url: url))
            // The limit holds before the body is read (its stated length)
            // and while it is read (what arrived): a file beyond it is
            // neither downloaded whole nor parsed.
            let stated = response.map(\.expectedContentLength).flatMap { $0 >= 0 ? $0 : nil }
            if PodcastTranscript.refusesBefore(contentLength: stated) {
                Logger.rss.notice("\(what, privacy: .public) at \(url.host ?? "?", privacy: .public) states \(stated ?? -1) bytes, beyond the limit, not read")
                return (nil, response?.statusCode)
            }
            var data = Data()
            var stopped = false
            for try await chunk in chunks {
                data.append(chunk)
                if PodcastTranscript.stopsReading(received: data.count) {
                    stopped = true
                    break   // ends the stream, which cancels the download
                }
            }
            if stopped {
                Logger.rss.notice("\(what, privacy: .public) at \(url.host ?? "?", privacy: .public) passed the limit while read, stopped at bytes=\(data.count)")
                return (nil, response?.statusCode)
            }
            return (data, response?.statusCode)
        } catch {
            Logger.rss.notice("\(what, privacy: .public) fetch failed: \(FailureReason.of(error), privacy: .public)")
            return (nil, nil)
        }
    }
}

/// Fetch + session-cache for episode transcripts (URL → parsed panel
/// data). Network fetch is best-effort; a failure logs and the panel entry
/// stays away (the tag promised something the server didn't deliver).
/// Only an answer about the transcript is kept (`remembers`): a failed
/// fetch is asked again at the next look.
@MainActor
final class PodcastTranscriptService {
    static let shared = PodcastTranscriptService()
    private var cache: [String: SongLyrics?] = [:]
    /// The read: the answer's head and its body in chunks as they arrive, so
    /// the limit holds before and during the download. A seam for the witness.
    var read: FeedSideFile.Read = FeedSideFile.overTheNetwork

    func transcript(for url: String) async -> SongLyrics? {
        if let hit = cache[url] { return hit }
        // Only an https address is fetched: a feed may name a file of the
        // device or a cleartext address. Before, any address was fetched.
        guard let remote = URL(string: url), PodcastTranscript.fetchable(remote) else {
            cache[url] = SongLyrics?.none
            return nil
        }
        let answer = await FeedSideFile.body(of: remote, what: "transcript", read: read)
        let parsed = answer.data.flatMap(PodcastTranscript.parse)
        if parsed == nil {
            Logger.rss.notice("transcript at \(remote.host ?? "?", privacy: .public) gave none status=\(answer.status ?? -1) (no document, or SRT/VTT/JSON sniff failed)")
        }
        if PodcastTranscript.remembers(status: answer.status) { cache[url] = parsed }
        return parsed
    }
}
