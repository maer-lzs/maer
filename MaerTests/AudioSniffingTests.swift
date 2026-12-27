// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Tests for the magic-byte detection and extension repair of the downloads.
/// The code path behind the silent -12864 playback errors (the extension lies
/// about the real container, AVFoundation trusts the extension for local files).
struct AudioSniffingTests {

    // MARK: - Helpers

    /// Writes bytes to a unique temp file and returns its URL.
    private func tempFile(_ bytes: [UInt8], ext: String = "bin") throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("sniff-\(UUID().uuidString).\(ext)")
        try Data(bytes).write(to: url)
        return url
    }

    /// ID3v2 container: "ID3" + version/flags + syncsafe size, tag padding,
    /// then the first real frame header.
    private func id3(tagPayload: Int, frame: [UInt8]) -> [UInt8] {
        var bytes: [UInt8] = [0x49, 0x44, 0x33, 0x03, 0x00, 0x00]
        bytes += [
            UInt8((tagPayload >> 21) & 0x7F), UInt8((tagPayload >> 14) & 0x7F),
            UInt8((tagPayload >> 7) & 0x7F), UInt8(tagPayload & 0x7F)
        ]
        bytes += [UInt8](repeating: 0, count: tagPayload)
        bytes += frame
        return bytes
    }

    private func sniff(_ bytes: [UInt8]) throws -> String? {
        let url = try tempFile(bytes)
        defer { try? FileManager.default.removeItem(at: url) }
        return DownloadManager.sniffedAudioExtension(url)
    }

    // MARK: - Container detection

    @Test func detectsMP4Family() throws {
        // "ftyp" at offset 4. The box size before it varies.
        #expect(try sniff([0x00, 0x00, 0x00, 0x20, 0x66, 0x74, 0x79, 0x70, 0x4D, 0x34, 0x42, 0x20]) == "m4b")
    }

    @Test func detectsFlac() throws {
        #expect(try sniff([0x66, 0x4C, 0x61, 0x43, 0x00, 0x00, 0x00, 0x22]) == "flac")
    }

    @Test func detectsOgg() throws {
        #expect(try sniff([0x4F, 0x67, 0x67, 0x53, 0x00, 0x02, 0x00, 0x00]) == "ogg")
    }

    @Test func detectsWav() throws {
        #expect(try sniff([0x52, 0x49, 0x46, 0x46, 0x24, 0x08, 0x00, 0x00]) == "wav")
    }

    @Test func detectsAiff() throws {
        #expect(try sniff([0x46, 0x4F, 0x52, 0x4D, 0x00, 0x00, 0x00, 0x2E]) == "aiff")
    }

    @Test func detectsCaf() throws {
        #expect(try sniff([0x63, 0x61, 0x66, 0x66, 0x00, 0x01, 0x00, 0x00]) == "caf")
    }

    // MARK: - Raw frame syncs (without tag)

    @Test func detectsBareMP3() throws {
        // 0xFB: layer bits ≠ 00 → MPEG audio.
        #expect(try sniff([0xFF, 0xFB, 0x90, 0x00, 0x00, 0x00, 0x00, 0x00]) == "mp3")
    }

    @Test func detectsBareADTSAAC() throws {
        // 0xF1: layer bits 00 → ADTS/AAC.
        #expect(try sniff([0xFF, 0xF1, 0x50, 0x80, 0x00, 0x00, 0x00, 0x00]) == "aac")
    }

    // MARK: - An ID3 tag says nothing about the codec

    @Test func id3PrefixedMP3() throws {
        #expect(try sniff(id3(tagPayload: 64, frame: [0xFF, 0xFB])) == "mp3")
    }

    @Test func id3PrefixedADTSAAC() throws {
        #expect(try sniff(id3(tagPayload: 64, frame: [0xFF, 0xF1])) == "aac")
    }

    @Test("Syncsafe size: 7-bit bytes, tag > 127 bytes")
    func id3LargeSyncsafeTag() throws {
        // 300 = 0b100101100 → syncsafe [0, 0, 0x02, 0x2C].
        #expect(try sniff(id3(tagPayload: 300, frame: [0xFF, 0xFB])) == "mp3")
    }

    // MARK: - Garbage is rejected

    @Test func rejectsHTMLErrorPage() throws {
        #expect(try sniff([UInt8]("<html><body>error".utf8)) == nil)
    }

    @Test func rejectsJSONErrorPage() throws {
        #expect(try sniff([UInt8]("{\"error\":\"not found\"}".utf8)) == nil)
    }

    /// The mark at the start of a text of two bytes a letter, FF FE, has the bits of a
    /// frame header.
    @Test("a page of text in UTF-16 is no audio, in either order of its bytes", arguments: [String.Encoding.utf16LittleEndian, .utf16BigEndian])
    func rejectsTextInUTF16(_ encoding: String.Encoding) throws {
        let mark: [UInt8] = encoding == .utf16LittleEndian ? [0xFF, 0xFE] : [0xFE, 0xFF]
        for text in ["<html><body>error", "{\"error\":\"not found\"}", "Not found"] {
            let encoded = try #require(text.data(using: encoding))
            #expect(try sniff(mark + [UInt8](encoded)) == nil, "it counts as audio: \(text)")
        }
    }

    @Test func rejectsTooShortFile() throws {
        #expect(try sniff([0x49, 0x44]) == nil)
    }

    @Test func rejectsID3WithGarbageAfterTag() throws {
        #expect(try sniff(id3(tagPayload: 16, frame: [0x00, 0x00])) == nil)
    }

    // MARK: - Frame sync classification, direct

    @Test(arguments: [
        // (second byte, expected extension): all layer-bit combinations
        (UInt8(0xF1), "aac"), (UInt8(0xF9), "aac"),
        (UInt8(0xFB), "mp3"), (UInt8(0xFA), "mp3"), (UInt8(0xF3), "mp3"), (UInt8(0xE2), "mp3"),
        // The neighbours of FE, the mark of such a text.
        (UInt8(0xFC), "mp3"), (UInt8(0xFD), "mp3"), (UInt8(0xFF), "mp3")
    ])
    func classifiesSyncWords(second: UInt8, expected: String) {
        #expect(DownloadManager.classifyFrameSync([0xFF, second]) == expected)
    }

    @Test func rejectsMissingSyncWord() {
        #expect(DownloadManager.classifyFrameSync([0xFE, 0xFB]) == nil)
        #expect(DownloadManager.classifyFrameSync([0xFF, 0x1B]) == nil)
        #expect(DownloadManager.classifyFrameSync([0xFF]) == nil)
    }

    // MARK: - Extension repair

    @Test("MP3 bytes under an .m4b extension are renamed to .mp3")
    func repairsLyingExtension() throws {
        let url = try tempFile([0xFF, 0xFB, 0x90, 0x00, 0x00, 0x00, 0x00, 0x00], ext: "m4b")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: url.deletingPathExtension().appendingPathExtension("mp3"))
        }
        let repaired = DownloadManager.repairedAudioURL(url)
        #expect(repaired?.pathExtension == "mp3")
        #expect(FileManager.default.fileExists(atPath: repaired?.path ?? ""))
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("the mp4 family is interchangeable: .m4a with ftyp is left untouched")
    func keepsMP4FamilyExtension() throws {
        let url = try tempFile([0x00, 0x00, 0x00, 0x20, 0x66, 0x74, 0x79, 0x70], ext: "m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(DownloadManager.repairedAudioURL(url) == url)
    }

    @Test("Non-audio returns nil (the file stays for diagnosis)")
    func rejectsGarbageFile() throws {
        let url = try tempFile([UInt8]("<html>".utf8), ext: "mp3")
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(DownloadManager.repairedAudioURL(url) == nil)
    }

    /// A good track that cannot be read right now is no garbage: the
    /// folder's self-heal removes what the track map leaves out.
    @Test("a track that cannot be read remains a track and does not become waste")
    func anUnreadableTrackStays() throws {
        let url = try tempFile([0xFF, 0xFB, 0x90, 0x00, 0x00, 0x00, 0x00, 0x00], ext: "mp3")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
            try? FileManager.default.removeItem(at: url)
        }
        #expect(DownloadManager.sniffAudio(url) == .audio("mp3"), "the precondition: readable, it is audio")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        try #require(DownloadManager.sniffAudio(url) == .unreadable, "the file must not read for this case")
        #expect(DownloadManager.repairedAudioURL(url) == url, "an unreadable track keeps its place in the map")
        #expect(FileManager.default.fileExists(atPath: url.path))
        let missing = url.deletingLastPathComponent().appendingPathComponent("missing-\(UUID().uuidString).mp3")
        #expect(DownloadManager.sniffAudio(missing) == .unreadable)
        let short = try tempFile([0x00, 0x01], ext: "mp3")
        defer { try? FileManager.default.removeItem(at: short) }
        #expect(DownloadManager.sniffAudio(short) == .notAudio, "too short is no audio")
    }
}
#endif
