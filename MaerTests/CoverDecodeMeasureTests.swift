// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import UIKit
@testable import Maer

/// How long a large fetched cover holds the main thread in the image cache:
/// the longest stall while `loadedImage` and `preload` take it from a local
/// host, and the decode of the whole picture on the main thread, as a view
/// draws it when the reduced copy is missing. The numbers go to the test
/// log (`COVERMESS`); the case holds only that the measure ran.
@MainActor
@Suite(.serialized)
struct CoverDecodeMeasureTests {
    /// A 4000 × 4000 JPEG with enough detail to weigh what a large scan weighs.
    static func largeCover() -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let side = 4000
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            for row in 0..<80 {
                for column in 0..<80 {
                    let hue = CGFloat((row * 31 + column * 17) % 360) / 360
                    UIColor(hue: hue, saturation: 0.7, brightness: 0.8, alpha: 1).setFill()
                    context.fill(CGRect(x: column * 50, y: row * 50, width: 50, height: 50))
                }
            }
        }
        return image.jpegData(compressionQuality: 0.9) ?? Data()
    }

    @Test("Measurement: the longest stall of the main thread while the image cache takes a 4000 px cover")
    func theLongestStallOfALargeCover() async throws {
        let data = Self.largeCover()
        let stand = try await BulkImportTests.Stand.start(.answer(status: 200, body: data))
        var loaded = 0.0, preloaded = 0.0
        var found = false
        for _ in 0..<3 {
            let first = URL(string: "http://127.0.0.1:\(stand.port)/cover-\(UUID().uuidString).jpg")!
            loaded = max(loaded, await CarPlayRebuildMeasureTests.stall {
                found = await ImageCache.shared.loadedImage(for: first, maxPixelSize: 300) != nil || found
            })
            let second = URL(string: "http://127.0.0.1:\(stand.port)/cover-\(UUID().uuidString).jpg")!
            preloaded = max(preloaded, await CarPlayRebuildMeasureTests.stall {
                await ImageCache.shared.preload(second)
            })
        }
        // The whole picture drawn on the main thread: what a view pays when
        // the cache hands it the full image.
        var drawn = 0.0
        for _ in 0..<3 {
            drawn = max(drawn, await CarPlayRebuildMeasureTests.stall {
                _ = UIImage(data: data)?.preparingForDisplay()
            })
        }
        // The line itself: the picture made from the bytes and its size read.
        var made = 0.0
        for _ in 0..<3 {
            made = max(made, await CarPlayRebuildMeasureTests.stall {
                _ = UIImage(data: data)?.size
            })
        }
        // The fetch alone, from the same host.
        var fetched = 0.0
        for _ in 0..<3 {
            let url = URL(string: "http://127.0.0.1:\(stand.port)/cover-\(UUID().uuidString).jpg")!
            fetched = max(fetched, await CarPlayRebuildMeasureTests.stall {
                _ = try? await Artwork.bytes(from: url)
            })
        }
        print(String(format: "COVERMESS bytes=%d loaded_ms=%.1f preload_ms=%.1f made_ms=%.1f fetch_ms=%.1f full_draw_ms=%.1f found=%d",
                     data.count, loaded, preloaded, made, fetched, drawn, found ? 1 : 0))
        #expect(data.count > 0)
    }
}

/// A fetched cover is made into a picture only off the main thread, and a
/// cover ImageIO cannot reduce is still shown, whole.
struct CoverOffMainTests {
    /// A small JPEG, 600 px on its longer side.
    static func cover() -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 600, height: 400), format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
        }.jpegData(compressionQuality: 0.9) ?? Data()
    }

    @Test("a cover that cannot be reduced is shown whole, never as an empty place")
    func aCoverThatCannotBeReducedIsShownWhole() throws {
        let result = try #require(ImageCache.downsampled(Self.cover(), maxPixelSize: 300, reduces: false),
                                  "a cover ImageIO could not reduce left the place empty")
        #expect(result.0.size.width * result.0.scale == 600)
    }

    /// The functions of the image cache that make a picture from bytes, per
    /// line of `UIImage(data:`, named by the function around it.
    static func makers() throws -> [String] {
        let lines = try String(contentsOf: SourceTree.root.appendingPathComponent("Sources/Networking/ImageCache.swift"),
                               encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var current = ""
        var out: [String] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("//") { continue }
            if let range = trimmed.range(of: "func ") {
                current = String(trimmed[range.upperBound...].prefix { $0.isLetter || $0.isNumber })
            }
            if trimmed.contains("UIImage(data:") { out.append(current) }
        }
        return out
    }

    @Test("Fence: the image cache makes a picture from bytes only in the functions that run off the main thread", .needsTheSources)
    func picturesAreMadeOffMain() throws {
        let offMain: Set<String> = ["downsampled", "diskImage"]
        for maker in try Self.makers() where !offMain.contains(maker) {
            Issue.record("\(maker) makes a picture from bytes on the main thread")
        }
    }

    @Test("Fence: a cover ImageIO cannot reduce is decoded where it is made, off the main thread", .needsTheSources)
    func theWholeCoverIsDecodedOffMain() throws {
        let code = try String(contentsOf: SourceTree.root.appendingPathComponent("Sources/Networking/ImageCache.swift"),
                              encoding: .utf8)
        let start = try #require(code.range(of: "nonisolated static func downsampled("))
        let body = code[start.upperBound...].prefix(2200)
        let made = body.components(separatedBy: "UIImage(data: data)").count - 1
        let decoded = body.components(separatedBy: "UIImage(data: data)?.preparingForDisplay()").count - 1
        #expect(made > 0 && made == decoded, "a whole cover goes to the view undecoded: \(made - decoded) of \(made)")
    }
}
#endif
