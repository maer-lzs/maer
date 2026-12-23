// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Pictures pass the one door `Artwork`. The homes are the door, the cache
    /// behind it (`ImageCache`) and the byte probe (`ImageProbe`). The widget
    /// extension has the app group as its place of handing over and stands
    /// outside this fence. `ImageCache.shared` is the business of the door and of
    /// the cache alone.
    @Suite struct ArtworkDoorFenceTests {
        static let markers = ["UIImage(data:", "lane: .cover", "CGImageSource", "import ImageIO"]

        // STOCK WITHOUT SINGLE REASONS: the three entries have the same reason, they ARE the
        // homes of the door. One sentence per line would be the same sentence three times.
        static let stock: [String: Int] = [
            "ImageCache.swift": 15,
            "ImageProbe.swift": 5,
            "Artwork.swift": 3,
        ]

        @Test("the bytes of a picture are decoded only behind the door")
        func markersLiveBehindTheDoor() throws {
            try Fence.stock(Tree.shared.sources(), Self.stock, offenders: Self.markers.map { TreeFile.planted("x = \($0)") }) { file in
                Self.markers.reduce(0) { $0 + file.count(of: $1) }
            }
        }

        @Test("only the door and the cache name ImageCache.shared")
        func cacheIsTheDoorsBusiness() throws {
            let files = try Tree.shared.sources().filter { !["Artwork.swift", "ImageCache.swift"].contains($0.name) }
            Fence.eachFile(files, offenders: [.planted("ImageCache.shared.set(image, for: url)")]) { file in
                let sites = file.count(of: "ImageCache.shared")
                return sites > 0 ? ["\(sites) sites"] : []
            }
        }

        @Test("a comment names no marker, and the door's own question is none")
        func whatIsNoMarker() {
            let text = "// UIImage(data:) is for the door\nlet image = await Artwork.image(for: url)?.image"
            #expect(Self.markers.allSatisfy { TreeFile.planted(text).count(of: $0) == 0 })
        }
    }
}
