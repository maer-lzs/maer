// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Combine
import OSLog

/// One lyrics line; `start` in SECONDS from song start (nil = unsynced).
nonisolated struct LyricsLine: Equatable, Identifiable, Codable {
    var start: Double?
    var text: String
    var id: Double { start ?? -1 }   // unsynced lines are identified by index in the view
}

/// Lyrics of one song. Synced (timestamps) or plain text.
/// `fromWeb` marks LRCLIB results so the opt-out can gate cached
/// entries too (off = neither load nor SHOW). Old disk entries decode with
/// nil → treated as server lyrics (they age out via the 60-day TTL).
nonisolated struct SongLyrics: Equatable, Codable {
    var synced: Bool
    var lines: [LyricsLine]
    var fromWeb: Bool? = nil
}

/// Pure lyrics helpers: LRC parsing (LRCLIB fallback) and the OpenSubsonic
/// structured-lyrics mapping. Extracted as pure functions for tests.
nonisolated enum LyricsParser {

    /// Parse an LRC document ("[mm:ss.xx] text" per line, multiple timestamps
    /// per line allowed). Lines without a timestamp are kept unsynced-in-order;
    /// a document without ANY timestamp yields unsynced lyrics. Garbage lines
    /// (metadata tags like [ar:...]) are skipped.
    static func parseLRC(_ raw: String) -> SongLyrics? {
        var timed: [(start: Double, text: String)] = []
        var plain: [String] = []
        for rawLine in raw.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let (stamps, text) = extractTimestamps(line)
            if stamps.isEmpty {
                // Metadata tags ([ar:..], [ti:..]) are not lyrics.
                if !(line.hasPrefix("[") && line.contains(":") && line.hasSuffix("]")) {
                    plain.append(line)
                }
            } else {
                for stamp in stamps where !text.isEmpty {
                    timed.append((stamp, text))
                }
            }
        }
        if !timed.isEmpty {
            let lines = timed.sorted { $0.start < $1.start }
                .map { LyricsLine(start: $0.start, text: $0.text) }
            return SongLyrics(synced: true, lines: lines)
        }
        guard !plain.isEmpty else { return nil }
        return SongLyrics(synced: false, lines: plain.map { LyricsLine(start: nil, text: $0) })
    }

    /// All leading "[mm:ss.xx]" stamps of a line (seconds) + the remaining text.
    private static func extractTimestamps(_ line: String) -> ([Double], String) {
        var stamps: [Double] = []
        var rest = Substring(line)
        while rest.hasPrefix("[") {
            guard let close = rest.firstIndex(of: "]") else { break }
            let inner = rest[rest.index(after: rest.startIndex)..<close]
            let parts = inner.split(separator: ":")
            guard parts.count == 2, let minutes = Double(parts[0]),
                  let seconds = Double(parts[1].replacingOccurrences(of: ",", with: ".")) else { break }
            stamps.append(minutes * 60 + seconds)
            rest = rest[rest.index(after: close)...]
        }
        return (stamps, rest.trimmingCharacters(in: .whitespaces))
    }

    /// LRCLIB result sanity check: their matching is by artist+title (+fuzzy
    /// duration). Reject only when both durations are known and clearly apart.
    static func lrclibDurationAcceptable(result: Double?, song: Double, tolerance: Double = 5) -> Bool {
        guard song > 0, let result, result > 0 else { return true }
        return abs(result - song) <= tolerance
    }
}

/// Fetches and caches lyrics per song: server-first (OpenSubsonic), LRCLIB as
/// an open fallback (no API key), disk-cached incl. negative hits, offline =
/// cache only. See the music settings toggle for the online lookup opt-out.
@MainActor
final class LyricsService: ObservableObject {
    static let shared = LyricsService()

    /// Asks the song's own server, by the item id and the server's song id.
    private let askServer: @MainActor (_ itemId: String, _ songId: String) async throws -> SongLyrics?
    private let isConnected: @MainActor () -> Bool
    /// The address of the server an item belongs to: a server's song ids are
    /// its own, and another one counts from the same numbers.
    private let serverOf: @MainActor (_ itemId: String) -> String?
    /// The folder of the kept answers; nil is the app's.
    private let folder: URL?

    init(askServer: @escaping @MainActor (_ itemId: String, _ songId: String) async throws -> SongLyrics? = { itemId, songId in
             try await AppSession.shared.musicProvider(for: itemId).lyrics(songId: songId)
         },
         isConnected: @escaping @MainActor () -> Bool = { NetworkMonitor.shared.isConnected },
         serverOf: @escaping @MainActor (_ itemId: String) -> String? = { itemId in
             MusicSourceRule.owner(itemId) == .jellyfin
                 ? ServerAddressSwitch.serverKey(of: AppStorageKeys.jellyfinServerURLValue)
                 : SubsonicProvider.configuredServerKey
         },
         folder: URL? = nil) {
        self.askServer = askServer
        self.serverOf = serverOf
        self.isConnected = isConnected
        self.folder = folder
    }

    private var memory: [String: CacheEntry] = [:]

    private nonisolated static var cacheDir: URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Lyrics", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            Logger.music.error("LYRICS cache folder not made: \(FailureReason.of(error), privacy: .public)")
        }
        return dir
    }

    private nonisolated struct CacheEntry: Codable {
        var fetchedAt: Double
        var lyrics: SongLyrics?   // nil = negative hit (remembered, no re-lookup)
        /// Whether the open service had its turn for this entry: it was
        /// asked, or the lookup was on and the song names nothing to ask with.
        /// A no written while the lookup was off answers a narrower
        /// question than the one asked after it is on. Old entries decode
        /// as nil and keep their meaning, see `LyricsCaching`.
        var webAsked: Bool? = nil

        /// Whether the entry answers the question of now.
        @MainActor var holds: Bool {
            Date().timeIntervalSince1970 - fetchedAt < LyricsService.ttl
                && !LyricsCaching.negativeIsOvertaken(hasLyrics: lyrics != nil, webAsked: webAsked,
                                                      lookupEnabled: AppStorageKeys.musicLyricsOnlineLookupValue)
        }
    }

    /// The answer kept on disk; none for a song not asked yet, and none for a
    /// file that cannot be read, which the next answer replaces.
    private nonisolated static func kept(at file: URL) -> CacheEntry? {
        do {
            return try JSONDecoder().decode(CacheEntry.self, from: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            // bearable, because a song not asked yet has no file
            return nil
        } catch {
            Logger.music.error("LYRICS cache entry not read: \(FailureReason.of(error), privacy: .public)")
            return nil
        }
    }

    /// Generous TTL. Lyrics don't change; negative hits retry after expiry.
    private nonisolated static let ttl: TimeInterval = 60 * 60 * 24 * 60

    /// Cached WEB lyrics never surface while the opt-out is off.
    /// One shared gate for memory AND disk hits.
    private nonisolated static func gated(_ lyrics: SongLyrics?) -> SongLyrics? {
        guard let lyrics else { return nil }
        if lyrics.fromWeb == true, !AppStorageKeys.musicLyricsOnlineLookupValue { return nil }
        return lyrics
    }

    /// `itemId` names the song's server: a bare server song id carries no
    /// namespace, and routed by itself it reached the device's first music
    /// server, never Jellyfin while Navidrome is set up too.
    func lyrics(songId: String, itemId: String, artist: String?, title: String?,
                duration: Double) async -> SongLyrics? {
        let key = PodcastIdentity.stableHash("lyrics:\(serverOf(itemId) ?? ""):\(songId)")
        if let hit = memory[key], hit.holds { return Self.gated(hit.lyrics) }

        // Disk cache (positive AND negative). Off-main decode.
        let folder = folder ?? Self.cacheDir
        let file = folder.appendingPathComponent("\(key).json")
        // Words kept under the song's number alone do not say which server
        // they are from. They answer only offline, where nobody can be asked,
        // and are not taken over.
        let unnamed = isConnected() ? nil
            : folder.appendingPathComponent("\(PodcastIdentity.stableHash("lyrics:\(songId)")).json")
        // detached because the cache read is disk work off the MainActor
        let kept = await Task.detached(priority: .userInitiated) {
            (own: Self.kept(at: file), unnamed: unnamed.flatMap { Self.kept(at: $0) })
        }.value
        if let entry = kept.own, entry.holds {
            memory[key] = entry
            return Self.gated(entry.lyrics)
        }
        if let entry = kept.unnamed, entry.lyrics != nil, entry.holds { return Self.gated(entry.lyrics) }

        // 1. The song's own server. Already mapped to SongLyrics at the
        // provider boundary. A server that did not answer throws, and says
        // nothing about the song.
        var result: SongLyrics?
        var outcomes: [LyricsCaching.Outcome] = []
        do {
            result = try await askServer(itemId, songId)
            outcomes.append(.answered)
        } catch {
            Logger.music.notice("LYRICS server did not answer: \(FailureReason.of(error), privacy: .public)")
            outcomes.append(.failed)
        }
        /// Did the open service have its turn in this round?
        var webAsked = false

        // 2. LRCLIB fallback. Only online, only when enabled (opt-out toggle).
        if result != nil {
            outcomes.append(.notAsked)
        } else if !isConnected() {
            // Nobody could be asked. A round without a question has no
            // answer to write down.
            outcomes.append(.failed)
        } else if AppStorageKeys.musicLyricsOnlineLookupValue, let artist, let title {
            let answer = await Self.fetchLRCLIB(artist: artist, title: title, duration: duration)
            outcomes.append(answer.outcome)
            result = answer.lyrics
            result?.fromWeb = true
            webAsked = true
        } else {
            // The person turned the lookup off, or the song has no artist
            // and title to ask with. A deliberate choice, not a failure.
            outcomes.append(.notAsked)
            // With the lookup on nothing is left to ask, so the server's no
            // is the whole answer; with it off the switch can still turn.
            webAsked = AppStorageKeys.musicLyricsOnlineLookupValue
        }

        // A negative is kept only when a source really answered, in memory
        // as on disk. Sixty days are too long a sentence for a refusal, and
        // a round offline kept in memory held the lyrics away until the app
        // started again.
        guard LyricsCaching.keeps(hasLyrics: result != nil, outcomes: outcomes) else { return result }
        let entry = CacheEntry(fetchedAt: Date().timeIntervalSince1970, lyrics: result, webAsked: webAsked)
        memory[key] = entry
        // detached because the cache write must finish once started
        Task.detached(priority: .utility) {
            do {
                try JSONEncoder().encode(entry).write(to: file, options: .atomic)
            } catch {
                Logger.music.error("LYRICS cache entry not written: \(FailureReason.of(error), privacy: .public)")
            }
        }
        return result
    }

    /// What LRCLIB said, and whether it said anything at all. The outcome
    /// travels beside the lyrics because a refusal (429 is the likely one
    /// here: the service throttles a series of questions) must not be
    /// written down as "this song has no lyrics" for sixty days.
    nonisolated struct FallbackAnswer {
        var lyrics: SongLyrics?
        var outcome: LyricsCaching.Outcome
    }

    /// The length of the song for the lyrics lookup, in whole seconds; none
    /// for a length that is not one (zero, or beyond what the device counts).
    nonisolated static func durationItem(_ duration: Double) -> URLQueryItem? {
        guard duration > 0, let seconds = WholeNumber.of(duration) else { return nil }
        return URLQueryItem(name: "duration", value: String(seconds))
    }

    /// What a status of LRCLIB other than 200 says about the song: a 404 is
    /// its "no such track", a clean no; every other one is a refusal.
    nonisolated static func outcome(status: Int?) -> LyricsCaching.Outcome {
        status == 404 ? .answered : .failed
    }

    private nonisolated static func fetchLRCLIB(artist: String, title: String, duration: Double) async -> FallbackAnswer {
        var comps = URLComponents(string: "https://lrclib.net/api/get")
        var items = [
            URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "track_name", value: title),
        ]
        if let item = durationItem(duration) { items.append(item) }
        comps?.setQuery(items)
        guard let url = comps?.url else { return .init(lyrics: nil, outcome: .failed) }
        let request = URLRequest(url: url)
        // No answer at all is a failure and says nothing about the song;
        // what a status says is `outcome(status:)`.
        do {
            let (data, http) = try await RequestRetryPolicy.fetch(request, still: ExternalSources.still(ExternalSources.lrclib))
            guard http?.statusCode == 200 else {
                Logger.music.notice("LYRICS lrclib refused status=\(http?.statusCode ?? -1)")
                return .init(lyrics: nil, outcome: outcome(status: http?.statusCode))
            }
            return answer(of: data, duration: duration)
        } catch {
            Logger.music.notice("LYRICS lrclib did not answer: \(FailureReason.of(error), privacy: .public)")
            return .init(lyrics: nil, outcome: .failed)
        }
    }

    private nonisolated struct LRCLIBResponse: Decodable {
        let syncedLyrics: String?
        let plainLyrics: String?
        let duration: Double?
        let instrumental: Bool?
    }

    /// What the body of a 200 holds for a song of this length. One that does
    /// not decode, such as the sign-in page of a public network, says nothing
    /// about the song.
    nonisolated static func answer(of data: Data, duration: Double) -> FallbackAnswer {
        let decoded: LRCLIBResponse
        do {
            decoded = try JSONDecoder().decode(LRCLIBResponse.self, from: data)
        } catch {
            Logger.music.notice("LYRICS lrclib answer not read: \(FailureReason.of(error), privacy: .public)")
            return .init(lyrics: nil, outcome: .failed)
        }
        guard decoded.instrumental != true,
              LyricsParser.lrclibDurationAcceptable(result: decoded.duration, song: duration) else {
            // It answered, and what lies there is not this song's lyrics.
            // A clean no, and bookable.
            return .init(lyrics: nil, outcome: .answered)
        }
        if let synced = decoded.syncedLyrics, !synced.isEmpty, let parsed = LyricsParser.parseLRC(synced) {
            return .init(lyrics: parsed, outcome: .answered)
        }
        if let plain = decoded.plainLyrics, !plain.isEmpty {
            let lines = plain.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .map { LyricsLine(start: nil, text: $0) }
            return .init(lyrics: lines.isEmpty ? nil : SongLyrics(synced: false, lines: lines), outcome: .answered)
        }
        return .init(lyrics: nil, outcome: .answered)
    }
}
