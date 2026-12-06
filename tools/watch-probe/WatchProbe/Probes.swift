// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import AVFoundation
import CryptoKit
import Foundation
import OSLog

/// The four checks of the measuring app: whether the watch reaches a server
/// on its own and with the phone, and whether it plays a radio stream and a
/// feed episode. Each answers in one line a tester can read off and send.
enum Probes {
    static let log = Logger(subsystem: "fm.maer.probe", category: "probe")

    /// A public station and a public feed, editable on the watch.
    static let defaultStream = "https://st01.sslstream.dlf.de/dlf/01/128/mp3/stream.mp3"
    static let defaultFeed = "https://www.tagesschau.de/multimedia/sendung/tagesschau_in_100_sekunden/podcast-ts100-audio-100~podcast.xml"

    /// The host as a short hash, for the log: no address in clear text.
    static func hashed(_ url: URL?) -> String {
        let host = url?.host ?? "-"
        return SHA256.hash(data: Data(host.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
    }

    /// Asks `<address>/ping` and says how long it took and over what path.
    static func reachServer(_ address: String) async -> String {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let base = URL(string: withScheme), base.host != nil else { return "address does not read" }
        let url = base.appendingPathComponent("ping")
        let started = Date()
        let collector = PathCollector()
        let session = URLSession(configuration: .ephemeral, delegate: collector, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (_, response) = try await session.data(from: url)
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let line = "reached, status \(status), \(ms) ms, path \(collector.path)"
            log.notice("PROBE server host=\(hashed(url), privacy: .public) \(line, privacy: .public)")
            return line
        } catch {
            let line = "not reached: \((error as NSError).domain) \((error as NSError).code)"
            log.notice("PROBE server host=\(hashed(url), privacy: .public) \(line, privacy: .public)")
            return line
        }
    }

    /// Plays a stream until it reports playing, at most 15 s.
    static func play(_ address: String, what: String) async -> String {
        guard let url = URL(string: address) else { return "address does not read" }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio)
            try await AVAudioSession.sharedInstance().activate()
        } catch {
            return "audio session refused: \((error as NSError).code)"
        }
        let player = AVPlayer(url: url)
        let started = Date()
        player.play()
        defer { player.pause() }
        while Date().timeIntervalSince(started) < 15 {
            if player.timeControlStatus == .playing {
                let line = "plays after \(String(format: "%.1f", Date().timeIntervalSince(started))) s"
                log.notice("PROBE \(what, privacy: .public) host=\(hashed(url), privacy: .public) \(line, privacy: .public)")
                return line
            }
            if let error = player.currentItem?.error as NSError? {
                return "does not play: \(error.domain) \(error.code)"
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        return "no sound within 15 s"
    }

    /// The first enclosure of a feed, then plays it.
    static func playFeed(_ address: String) async -> String {
        guard let url = URL(string: address) else { return "address does not read" }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            guard let enclosure = FirstEnclosure.of(data) else { return "feed read, no episode found" }
            return await play(enclosure, what: "episode")
        } catch {
            return "feed not reached: \((error as NSError).domain) \((error as NSError).code)"
        }
    }
}

/// The path a request took, from its metrics.
/// unchecked because the session writes `path` once, on its own queue, when
/// the metrics of the one task are collected, and the probe reads it once
/// after that task's answer; a read before the write says "unknown", which
/// a measuring tool may say.
final class PathCollector: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private(set) var path = "unknown"

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        guard let last = metrics.transactionMetrics.last else { return }
        var parts: [String] = []
        if last.isCellular { parts.append("cellular") }
        if last.isExpensive { parts.append("expensive") }
        if last.isConstrained { parts.append("constrained") }
        path = parts.isEmpty ? "wifi or phone" : parts.joined(separator: ", ")
    }
}

/// The url of the first `<enclosure url="…">` of a feed.
enum FirstEnclosure {
    static func of(_ data: Data) -> String? {
        guard let text = String(data: data, encoding: .utf8),
              let tag = text.range(of: "<enclosure"),
              let urlStart = text.range(of: "url=\"", range: tag.upperBound..<text.endIndex),
              let urlEnd = text.range(of: "\"", range: urlStart.upperBound..<text.endIndex) else { return nil }
        return String(text[urlStart.upperBound..<urlEnd.lowerBound]).replacingOccurrences(of: "&amp;", with: "&")
    }
}
