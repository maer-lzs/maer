// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Synchronization
import os
@testable import Maer

/// A torn slice of the Gutenberg dump keeps its bytes: every piece of a 206
/// that starts at the byte held goes onto the file at once, and the next
/// question asks from there. Nothing of another status or another version
/// is added, and the file is taken only at the size its total names.
@Suite(.serialized)
struct GutenbergDumpTearTests {
    static let works = ["gut:3002", "gut:5884"]

    /// The questions of a run: the byte each one started at.
    nonisolated final class Log: Sendable {
        private let held = Mutex<[Int]>([])
        func note(_ start: Int) { held.withLock { $0.append(start) } }
        var starts: [Int] { held.withLock { $0 } }
    }

    nonisolated struct Torn: Error {}

    nonisolated static func start(of request: URLRequest) -> Int {
        let range = request.value(forHTTPHeaderField: "Range") ?? "bytes=0-"
        return Int(range.dropFirst("bytes=".count).split(separator: "-").first ?? "0") ?? 0
    }

    /// An answer of `status` carrying `bytes` in pieces of a hundred, torn
    /// at the end when `tears`.
    nonisolated static func answer(_ request: URLRequest, status: Int = 206, bytes: Data, tears: Bool,
                       contentRange: String?, etag: String? = nil) -> CatalogStockFetch.DumpAnswer {
        var headers: [String: String] = [:]
        if let contentRange { headers["Content-Range"] = contentRange }
        if let etag { headers["ETag"] = etag }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)
        let chunks = AsyncThrowingStream<Data, Error> { continuation in
            var index = 0
            while index < bytes.count {
                continuation.yield(bytes.subdata(in: index..<min(index + 100, bytes.count)))
                index += 100
            }
            continuation.finish(throwing: tears ? Torn() : nil)
        }
        return CatalogStockFetch.DumpAnswer(response: response, chunks: chunks)
    }

    /// A 206 from the asked byte that tears after `cut` bytes unless the end comes first.
    nonisolated static func tearing(_ file: Data, _ request: URLRequest, cut: Int, etag: String? = "v1") -> CatalogStockFetch.DumpAnswer {
        let start = start(of: request)
        let end = min(start + cut, file.count)
        return answer(request, bytes: file.subdata(in: start..<end), tears: end < file.count,
                      contentRange: "bytes \(start)-\(file.count - 1)/\(file.count)", etag: etag)
    }

    private func partial() throws -> (CatalogStockFetch.DumpPartial, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gutenberg-tear-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (CatalogStockFetch.DumpPartial(surface: "gutenberg", directory: folder), folder)
    }

    @Test("a torn slice keeps its bytes: the next question asks from there, and the file comes in over the tears")
    func aTornSliceKeepsItsBytes() async throws {
        let file = try GutenbergDumpTests.excerpt()
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = Log()
        let works = try? await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
            log.note(Self.start(of: request))
            return Self.tearing(file, request, cut: 1000)
        })
        #expect(works?.map(\.id) == Self.works)
        #expect(log.starts == [0, 1000, 2000, 3000, 4000], "\(log.starts)")
        #expect(partial.load().body == file)
    }

    @Test("many tears that bring bytes do not end the run; four without a byte do, and nothing is held")
    func tearsWithBytesKeepTheBudget() async throws {
        let file = try GutenbergDumpTests.excerpt()
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = Log()
        let works = try? await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
            log.note(Self.start(of: request))
            return Self.tearing(file, request, cut: 500)
        })
        #expect(works?.map(\.id) == Self.works, "nine tears with bytes ended the run")
        #expect(log.starts.count == 10, "\(log.starts)")

        let (empty, emptyFolder) = try self.partial()
        defer { try? FileManager.default.removeItem(at: emptyFolder) }
        let asked = Log()
        await #expect(throws: (any Error).self) {
            _ = try await CatalogStockFetch.gutenbergStock(partial: empty, open: { request in
                asked.note(Self.start(of: request))
                return Self.answer(request, bytes: Data(), tears: true,
                                   contentRange: "bytes 0-\(file.count - 1)/\(file.count)")
            })
        }
        #expect(asked.starts == [0, 0, 0, 0], "\(asked.starts)")
        #expect(empty.load().body.isEmpty)
    }

    @Test("another ETag between two tears adds nothing and starts over")
    func anotherVersionBetweenTearsStartsOver() async throws {
        let file = try GutenbergDumpTests.excerpt()
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = Log()
        let works = try? await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
            log.note(Self.start(of: request))
            switch log.starts.count {
            case 1: return Self.tearing(file, request, cut: 1000, etag: "v1")
            case 2: return Self.answer(request, bytes: Data(repeating: 0x58, count: 1000), tears: true,
                                       contentRange: "bytes 1000-\(file.count - 1)/\(file.count)", etag: "v2")
            default: return Self.tearing(file, request, cut: file.count, etag: "v2")
            }
        })
        #expect(log.starts == [0, 1000, 0], "\(log.starts)")
        #expect(works?.map(\.id) == Self.works)
        #expect(partial.load().body == file, "bytes of two versions were spliced")
    }

    /// A tag is the server's mark, not the file's: www and pglaf name their
    /// own for the same bytes. Across the two the total carries.
    @Test("slices from www and pglaf in turn, each with its own tag and the same total: every byte stays and the file is taken")
    func theTagsOfTwoHostsDoNotStartOver() async throws {
        let file = try GutenbergDumpTests.excerpt()
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let hosts = [GutenbergRoute.mainHost, GutenbergRoute.mirrorHost]
        let log = Log()
        let works = try? await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
            log.note(Self.start(of: request))
            // A run that starts over at every change of host never ends;
            // the witness stops it after a dozen questions.
            guard log.starts.count <= 12 else { throw Torn() }
            let host = hosts[(log.starts.count - 1) % hosts.count]
            var asked = request
            asked.url = URL(string: "https://\(host)/cache/epub/feeds/pg_catalog.csv")
            return Self.tearing(file, asked, cut: 1600, etag: host == GutenbergRoute.mainHost ? "\"www-1\"" : "\"pglaf-1\"")
        })
        #expect(log.starts == [0, 1600, 3200], "\(log.starts)")
        #expect(works?.map(\.id) == Self.works)
        #expect(partial.load().body == file)
    }

    @Test("another total between two tears adds nothing and starts over")
    func anotherTotalBetweenTearsStartsOver() async throws {
        let file = try GutenbergDumpTests.excerpt()
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = Log()
        let works = try? await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
            log.note(Self.start(of: request))
            switch log.starts.count {
            case 1: return Self.tearing(file, request, cut: 1000)
            case 2: return Self.answer(request, bytes: Data(repeating: 0x58, count: 1000), tears: true,
                                       contentRange: "bytes 1000-\(file.count + 9)/\(file.count + 10)", etag: "v1")
            default: return Self.tearing(file, request, cut: file.count)
            }
        })
        #expect(log.starts == [0, 1000, 0], "\(log.starts)")
        #expect(works?.map(\.id) == Self.works)
    }

    @Test("a run after a restart that meets another ETag starts over instead of splicing")
    func anotherVersionAfterARestartStartsOver() async throws {
        let file = try GutenbergDumpTests.excerpt()
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = Log()
        _ = try? await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
            first.note(Self.start(of: request))
            // One slice with bytes, then four without: the run ends.
            return first.starts.count == 1 ? Self.tearing(file, request, cut: 1000, etag: "v1")
                : Self.answer(request, bytes: Data(), tears: true,
                              contentRange: "bytes 1000-\(file.count - 1)/\(file.count)", etag: "v1")
        })
        #expect(partial.load().body.count == 1000, "the first run kept \(partial.load().body.count) bytes")
        let second = Log()
        let works = try? await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
            second.note(Self.start(of: request))
            return second.starts.count == 1
                ? Self.answer(request, bytes: Data(repeating: 0x58, count: 500), tears: true,
                              contentRange: "bytes 1000-\(file.count - 1)/\(file.count)", etag: "v2")
                : Self.tearing(file, request, cut: file.count, etag: "v2")
        })
        #expect(second.starts == [1000, 0], "\(second.starts)")
        #expect(works?.map(\.id) == Self.works)
    }

    @Test("the lever takes the version beside an unfinished dump")
    func theLeverTakesTheVersion() throws {
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        try partial.append(Data("head".utf8), after: 0, total: 4586, tags: [GutenbergRoute.mirrorHost: "v1"])
        #expect(partial.loadTags() == [GutenbergRoute.mirrorHost: "v1"])
        CatalogStockStore.shared.clear(in: folder)
        let after = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(after.isEmpty, "left after the lever: \(after)")
    }

    @Test("a torn 200 keeps nothing")
    func aTornWholeAnswerKeepsNothing() async throws {
        let file = try GutenbergDumpTests.excerpt()
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = Log()
        let works = try? await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
            log.note(Self.start(of: request))
            return log.starts.count == 1
                ? Self.answer(request, status: 200, bytes: file.subdata(in: 0..<1000), tears: true, contentRange: nil)
                : Self.tearing(file, request, cut: file.count)
        })
        #expect(log.starts == [0, 0], "\(log.starts)")
        #expect(works?.map(\.id) == Self.works)
    }

    @Test("a server error with a body adds nothing, the bytes held stay, and the run goes on")
    func aServerErrorAddsNothing() async throws {
        let file = try GutenbergDumpTests.excerpt()
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = Log()
        let works = try? await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
            log.note(Self.start(of: request))
            switch log.starts.count {
            case 1: return Self.tearing(file, request, cut: 1000)
            case 2: return Self.answer(request, status: 503, bytes: Data("busy".utf8), tears: false, contentRange: nil)
            default: return Self.tearing(file, request, cut: file.count)
            }
        }, pause: { _ in })
        #expect(log.starts == [0, 1000, 1000], "\(log.starts)")
        #expect(works?.map(\.id) == Self.works)
        #expect(partial.load().body == file, "the body of the server error was added")
    }

    @Test("a 206 that does not start at the byte held adds nothing and is asked again")
    func aSliceFromAnotherByteAddsNothing() async throws {
        let file = try GutenbergDumpTests.excerpt()
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = Log()
        let works = try? await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
            log.note(Self.start(of: request))
            return log.starts.count == 1
                ? Self.answer(request, bytes: file.subdata(in: 50..<1050), tears: false,
                              contentRange: "bytes 50-1049/\(file.count)")
                : Self.tearing(file, request, cut: file.count)
        })
        #expect(log.starts == [0, 0], "\(log.starts)")
        #expect(works?.map(\.id) == Self.works)
    }

    @Test("a clean answer shorter than the total is not taken; the next question asks the rest")
    func aShortCleanAnswerIsNotTaken() async throws {
        let file = try GutenbergDumpTests.excerpt()
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = Log()
        let works = try? await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
            let start = Self.start(of: request)
            log.note(start)
            let end = min(start + 1000, file.count)
            return Self.answer(request, bytes: file.subdata(in: start..<end), tears: false,
                               contentRange: "bytes \(start)-\(file.count - 1)/\(file.count)")
        })
        #expect(log.starts == [0, 1000, 2000, 3000, 4000], "\(log.starts)")
        #expect(works?.map(\.id) == Self.works)
    }

    @Test("more bytes than the total name are not taken; the run starts over")
    func moreThanTheTotalIsNotTaken() async throws {
        let file = try GutenbergDumpTests.excerpt()
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = Log()
        let works = try? await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
            log.note(Self.start(of: request))
            return log.starts.count == 1
                ? Self.answer(request, bytes: file + Data(repeating: 0x0A, count: 10), tears: false,
                              contentRange: "bytes 0-\(file.count - 1)/\(file.count)")
                : Self.tearing(file, request, cut: file.count)
        })
        #expect(log.starts == [0, 0], "\(log.starts)")
        #expect(works?.map(\.id) == Self.works)
        #expect(partial.load().body == file)
    }

    @Test("the rule: only a 206 that starts at the byte held adds its pieces",
          arguments: [
              (206, "bytes 0-9/10", 0, true),
              (206, "bytes 400-999/1000", 400, true),
              (206, "bytes 5-9/10", 0, false),
              (206, nil, 0, false),
              (200, nil, 0, false),
              (416, "bytes */10", 0, false),
              (503, nil, 0, false),
          ] as [(Int, String?, Int, Bool)])
    func theRule(status: Int, contentRange: String?, held: Int, appends: Bool) {
        #expect(CatalogStockFetch.DumpSliceAppend.appends(status: status, contentRange: contentRange, held: held) == appends)
    }

    @MainActor
    @Test("a stream asks the mirror after a server error of www, and straight while www rests")
    func theStreamTakesTheMirror() async throws {
        let www = GutenbergDumpTearTests.dumpOnWww
        var hosts: [String] = []
        let status = try await GutenbergMirror.open(URLRequest(url: www), rests: { _ in false },
                                                    status: { (code: Int) in code }) { request in
            hosts.append(request.url?.host() ?? "-")
            return request.url?.host() == GutenbergRoute.mainHost ? 503 : 206
        }
        #expect(hosts == [GutenbergRoute.mainHost, GutenbergRoute.mirrorHost], "\(hosts)")
        #expect(status == 206)
        hosts = []
        _ = try await GutenbergMirror.open(URLRequest(url: www), rests: { _ in true },
                                           status: { (code: Int) in code }) { request in
            hosts.append(request.url?.host() ?? "-")
            return 206
        }
        #expect(hosts == [GutenbergRoute.mirrorHost], "\(hosts)")
    }

    static let dumpOnWww = URL(string: "https://www.gutenberg.org/cache/epub/feeds/pg_catalog.csv")!

    @Test("through the door at a host that tears: the bytes before the tear stay, the next question asks from there")
    func theDoorKeepsTheBytesBeforeATear() async throws {
        let file = try GutenbergDumpTests.excerpt()
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let host = try DownloadSilenceTests.Host { head in
            let range = head.split(separator: "\r\n").first { $0.lowercased().hasPrefix("range:") } ?? ""
            let start = range.contains("bytes=2000-") ? 2000 : 0
            let rest = file.count - start
            let answerHead = "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes \(start)-\(file.count - 1)/\(file.count)\r\n"
                + "Content-Length: \(rest)\r\nETag: \"v1\"\r\n\r\n"
            // From the start the host sends 2000 bytes and closes: a tear.
            return .whole(head: answerHead, body: start == 0 ? file.subdata(in: 0..<2000) : file.subdata(in: 2000..<file.count))
        }
        try await host.start()
        defer { host.stop() }
        let works = try? await CatalogStockFetch.gutenbergStock(partial: partial, url: host.url("pg_catalog.csv"))
        let ranges = host.ranges.withLock { $0 }
        #expect(works?.map(\.id) == Self.works)
        #expect(ranges.count == 2 && ranges[0].contains("bytes=0-") && ranges[1].contains("bytes=2000-"), "\(ranges)")
    }

    @Test("only the rule adds pieces to the file, and the app reads the dump through the door in pieces", .needsTheSources)
    func theRuleIsTheOneWayOntoTheFile() throws {
        let text = try FetchAnswerTests.squeezedSource("Sources/Networking/CatalogStockFetch.swift")
        #expect(text.components(separatedBy: "DumpSliceAppend.appends(").count == 2, "the rule is asked in one place")
        #expect(text.contains("HTTP.chunks(for: request, lane: .mass)"), "the app does not read the dump in chunks")
    }
}
#endif
