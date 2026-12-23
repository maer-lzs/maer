// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The import into the person's own server takes audio files alone: an
/// error page is no chapter, and a book with a hole is not uploaded.
@MainActor
struct LibriVoxImportFilesTests {
    private typealias Host = DownloadSilenceTests.Host

    nonisolated private static func answer(_ status: String, _ type: String, _ body: String) -> Host.Reply {
        .whole(head: "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n",
               body: Data(body.utf8))
    }

    /// Loads the sections of a book whose files are named by `paths` (nil:
    /// the catalog names no address) from a host that knows `1.mp3` and
    /// `2.mp3`, has a login page at `page.mp3`, and nothing else.
    private func load(_ paths: [String?]) async throws -> (names: [String], bodies: [String], left: [String]) {
        let host = try Host { head in
            let target = head.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
            switch target {
            case "/1.mp3", "/2.mp3": return Self.answer("200 OK", "audio/mpeg", "sound of \(target)")
            case "/page.mp3": return Self.answer("200 OK", "text/html; charset=utf-8", "<html>please sign in</html>")
            default: return Self.answer("404 Not Found", "text/html", "<html>gone</html>")
            }
        }
        try await host.start()
        defer { host.stop() }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("librivox-files-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sections = paths.map { path in
            LibriVoxBook.Section(title: path, listen_url: path.map { "http://127.0.0.1:\(host.port)/\($0)" }, playtime: nil)
        }
        let files = try await LibriVoxImporter.loadSections(sections, into: folder) { _ in }
        return (files.map(\.filename), try files.map { try String(contentsOf: $0.url, encoding: .utf8) },
                try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted())
    }

    @Test("an error answer is no chapter: the load ends with its status instead of handing the page on")
    func anErrorPageIsNoChapter() async {
        await #expect(throws: DownloadStatusError(status: 404)) { _ = try await load(["1.mp3", "gone.mp3"]) }
    }

    @Test("a page with a good status is no chapter either")
    func aPageIsNoChapter() async {
        await #expect(throws: LibriVoxImporter.MissingSection(section: 2)) { _ = try await load(["1.mp3", "page.mp3"]) }
    }

    @Test("a section the catalog names no address for stops the import before anything is loaded")
    func aSectionWithoutAnAddress() async {
        for hole in [nil, ""] as [String?] {
            let sections = [LibriVoxBook.Section(title: "1", listen_url: DeadTrack.address("1.mp3"), playtime: nil),
                            LibriVoxBook.Section(title: "2", listen_url: hole, playtime: nil)]
            var begun: [Int] = []
            await #expect(throws: LibriVoxImporter.MissingSection(section: 2)) {
                _ = try await LibriVoxImporter.loadSections(sections, into: FileManager.default.temporaryDirectory) { begun.append($0) }
            }
            #expect(begun.isEmpty, "sections were loaded for a book with a hole: \(begun)")
        }
    }

    @Test("a whole book is loaded in its order, each file with its sound")
    func aWholeBook() async throws {
        let loaded = try await load(["2.mp3", "1.mp3"])
        #expect(loaded.names == ["001-2.mp3", "002-1.mp3"])
        #expect(loaded.bodies == ["sound of /2.mp3", "sound of /1.mp3"])
        #expect(loaded.left == loaded.names)
    }

    @Test("a missing chapter is said as one, a lost connection as one")
    func theSentences() {
        let lost = LibriVoxImporter.failureSentence(URLError(.timedOut))
        let missing = LibriVoxImporter.failureSentence(LibriVoxImporter.MissingSection(section: 2))
        #expect(missing != lost)
        #expect(LibriVoxImporter.failureSentence(DownloadStatusError(status: 404)) == missing)
    }

    @Test("the import uploads only what the load of all sections gave", .needsTheSources)
    func theImportLoadsAllOrNothing() throws {
        let importer = try FetchAnswerTests.squeezedSource("Sources/Providers/LibriVoxImporter.swift")
        #expect(importer.contains("files = try await Self.loadSections(sections, into: tempDir)"))
        #expect(importer.contains("phase = .failed(Self.failureSentence(error)) return"))
        #expect(importer.contains("let sections = book.sections ?? []"), "sections without an address fall out before the load")
        #expect(importer.components(separatedBy: "HTTP.download(").count == 2, "a second way loads a section")
    }
}
#endif
