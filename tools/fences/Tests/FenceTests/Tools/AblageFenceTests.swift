// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Documents go through the seam (`Ablage`) or the rows (`Sources/Storage`).
    /// Elsewhere every line that reads or writes a file by itself is a counted
    /// site with its reason in the stock. The app and the widget are read: a
    /// widget reads and writes the app group as much as the app does.
    @Suite struct AblageFenceTests {
        /// The homes of the seam, each with its reason.
        static let homes: [(place: String, reason: String)] = [
            ("Sources/Storage/", "the layer of the rows, which writes the files the seam hangs on"),
            ("/Ablage.swift", "the seam itself"),
            ("/CorruptStore.swift", "lays an unreadable file aside instead of replacing it by nothing"),
        ]

        /// Every way a line reads or writes a file by itself.
        static let spellings = ["Data(contentsOf:", ".write(to:", "FileHandle(for", "createFile(atPath:",
                                "contents(atPath:", "copyItem(at:", "replaceItemAt"]

        /// Bytes that are no document of the app.
        static let stock: [String: (count: Int, reason: String)] = [
            "ImageCache.swift": (14, "cover bytes in the image cache, not a document; six of them are test seams that place or read a picture in a tier, three replace a kept cover with the fresh one in one step"),
            "WidgetShared.swift": (6, "the one reader of the files of the app group (`AppGroupFile.readFile`) and the queue's cover thumbnails, outside the app's own container; and the heading variant of the view of the type colours, one line of text"),
            "WidgetParts.swift": (1, "the one reading of the cover thumbnails both widgets show, left by the app in the app group"),
            "PlayerViewModel+Widget.swift": (1, "artwork bytes for the widget in the app group"),
            "Lyrics.swift": (2, "lyrics cache, bytes keyed by song"),
            "UITestSeed.swift": (1, "the silent fixture the harness plays"),
            "PodcastSubscriptions.swift": (1, "the wipe-refused tombstone note"),
            "LocalAddress.swift": (1, "the OPML export handed to the share sheet"),
            "PodcastImport.swift": (1, "a foreign OPML file the person picked"),
            "LocalLibrary.swift": (2, "the cover extracted from a local audio file, and the audio files of a local import copied into its folder"),
            "APIClient.swift": (3, "a file mapped for a multipart upload, and the body file of that upload made and written through a handle"),
            "ContinueListeningWidget.swift": (1, "the widget reads the title's cover bytes the app left in the app group; the rows' covers go through `WidgetCovers`"),
            "DownloadManager.swift": (3, "the head of a downloaded file read through a handle to tell audio from an error page; the write of the item id into a download folder's .item-id, raw text beside the tracks: it moves and goes with the folder, and the seam writes JSON by name in one directory and lays an unreadable file aside, which would leave a second file in the folder; the read goes through a file handle with a length limit"),
        ]

        @Test("files outside the store and the rows: only the stock, each with a reason")
        func filesOnlyThroughTheSeam() throws {
            let files = try Tree.shared.files(in: ["Sources", "LiveActivityWidget"])
                .filter { file in !Self.homes.contains { file.path.contains($0.place) } }
            #expect(Self.stock.values.allSatisfy { !$0.reason.isEmpty } && Self.homes.allSatisfy { !$0.reason.isEmpty })
            Fence.stock(files, Self.stock.mapValues(\.count),
                        offenders: Self.spellings.map { TreeFile.planted("let x = try \($0) a)") }
                            + [TreeFile.planted("try data.write(to: url)", at: "LiveActivityWidget/Planted.swift")]) {
                $0.lineCount(ofAny: Self.spellings)
            }
        }

        /// Writes that a kill can leave half done, or whose failure nobody
        /// hears, by file: bytes past the rename, or a dropped answer.
        static let loose: [String: (count: Int, reason: String)] = [
            "HeldNotes.swift": (1, "the bytes of the file beside it, which one rename puts in its place"),
            "PodcastSubscriptions.swift": (1, "a note for a person who looks into the folder, read by nobody"),
            "ImageCache.swift": (3, "test seams of one expression, whose answer is what they return"),
            "APIClient.swift": (1, "the empty body of an upload; opening it for writing throws when it is missing"),
        ]

        private static let dropped = Pattern(#"^\s*(?:_ = )?[A-Za-z.]+\.createFile\(atPath:"#)

        static func looseWrites(in file: TreeFile) -> Int {
            let code = file.squeezed
            let past = code.ranges(of: ".write(to: ").count { range in
                let rest = Array(code[range.lowerBound...].utf8)
                guard let open = rest.firstIndex(of: UInt8(ascii: "(")), let end = SwiftBrackets.closing(rest, from: open) else { return true }
                let call = String(decoding: rest[...end], as: UTF8.self)
                return !call.contains("options: .atomic") && !call.contains("atomically: true")
            }
            guard code.contains("createFile(atPath:") else { return past }
            return past + file.codeLines.count { dropped.isFound(in: String($0)) }
        }

        @Test("a file is written in one step that says whether it held, in the layer of the rows too")
        func everyWriteIsWhole() throws {
            let shelf = try Tree.shared.file("Sources/Storage/RestingShelf.swift")
            Fence.stock(try Tree.shared.shipped(), Self.loose.mapValues(\.count), offenders: [
                shelf.appending("\nFileManager.default.createFile(atPath: url.path, contents: data)"),
                shelf.replacing(".write(to: url, options: .atomic)", with: ".write(to: url)"),
                .planted("try text.write(to: url,\n    atomically: false, encoding: .utf8)"), .planted("    _ = manager.createFile(atPath: path, contents: nil)"),
            ], sites: Self.looseWrites)
            for whole in ["guard manager.createFile(atPath: a, contents: nil) else { return }", "try data.write(to: folder.appendingPathComponent(name),\n    options: .atomic)"] {
                #expect(Self.looseWrites(in: .planted(whole)) == 0, "\(whole)")
            }
        }

        @Test("a comment is no site, and a line with two spellings is one")
        func whatIsOneSite() {
            #expect(TreeFile.planted("// Data(contentsOf: in a comment\n    // copyItem(at:").lineCount(ofAny: Self.spellings) == 0)
            #expect(TreeFile.planted("try Data(contentsOf: a).write(to: b)").lineCount(ofAny: Self.spellings) == 1)
        }
    }
}
