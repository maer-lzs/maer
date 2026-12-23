// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
import Foundation
import Testing

/// Whether this simulator plays a local audio file at all, measured once per
/// run. Measured on a gate simulator whose CoreAudio had no system object:
/// every item failed (-11800 under -12746), a tone from AVAudioFile and a WAV
/// written byte by byte alike, while the asset said it was playable. A
/// witness that plays a tone cannot ask its question there and is skipped
/// with that reason, not failed.
actor AudioHereProbe {
    static let shared = AudioHereProbe()
    private var answer: Bool?

    func plays() async -> Bool {
        if let answer { return answer }
        let measured = await Self.measure()
        answer = measured
        return measured
    }

    @MainActor private static func measure() async -> Bool {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("audio-here-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let rate = 22_050
        var samples = Data(capacity: rate * 2)
        for index in 0..<rate {
            let value = Int16(3000 * sin(Double(index) * 0.05))
            withUnsafeBytes(of: value.littleEndian) { samples.append(contentsOf: $0) }
        }
        var file = Data()
        func word(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { file.append(contentsOf: $0) } }
        func half(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { file.append(contentsOf: $0) } }
        file.append(contentsOf: Array("RIFF".utf8)); word(UInt32(36 + samples.count)); file.append(contentsOf: Array("WAVE".utf8))
        file.append(contentsOf: Array("fmt ".utf8)); word(16); half(1); half(1); word(UInt32(rate)); word(UInt32(rate * 2)); half(2); half(16)
        file.append(contentsOf: Array("data".utf8)); word(UInt32(samples.count)); file.append(samples)
        guard (try? file.write(to: url)) != nil else { return false }
        let item = AVPlayerItem(asset: AVURLAsset(url: url))
        let player = AVPlayer(playerItem: item)
        let deadline = Date().addingTimeInterval(5)
        while item.status == .unknown, Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        player.replaceCurrentItem(with: nil)
        return item.status == .readyToPlay
    }
}

extension Trait where Self == ConditionTrait {
    /// The witness plays a generated tone; skipped where the simulator plays
    /// no local audio file at all.
    static var needsAudio: Self {
        .enabled("this simulator plays no local audio file, the witness cannot ask its question here") {
            await AudioHereProbe.shared.plays()
        }
    }
}
#endif
