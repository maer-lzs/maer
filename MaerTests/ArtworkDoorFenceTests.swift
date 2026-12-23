// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Pictures pass the one door `Artwork`. The homes are the door itself,
/// the cache behind it (`ImageCache`) and the byte probe (`ImageProbe`);
/// every other file asks the door. Counted per file, comment lines
/// excluded: `UIImage(data:` (decoding bytes), `lane: .cover` (the cover
/// lane of the HTTP door), `CGImageSource` and `import ImageIO` (the
/// downsampler). Measured the day the door was built (06.09.2026): eleven
/// files carried a marker; the stock is the count, both ways. The widget extension is its own target with
/// the app group as the hand-over place, outside `Sources` and outside
/// this fence by design. And `ImageCache.shared` is the door's own
/// business: only the door and the cache itself name it.
struct ArtworkDoorFenceTests {

    @Test("A server cover never travels, a public one may")
    func serverCoversStayHome() {
        #expect(!SyncCarried.coverMayTravel("sub:al-42"))
        #expect(!SyncCarried.coverMayTravel("jf:0123456789abcdef"))
        #expect(!SyncCarried.coverMayTravel("f1a2b3c4-d5e6-7890-abcd-ef1234567890"))
        #expect(SyncCarried.coverMayTravel("\(FreeCatalog.librivoxPrefix)1234"))
        #expect(SyncCarried.coverMayTravel("radio:station-1"))
        #expect(SyncCarried.coverMayTravel("rss:feed-hash:episode-guid"))
        let server = SyncCarried.snapshot(forId: "sub:al-42", known: nil, coverURL: URL(string: "https://music.example/rest/getCoverArt?u=me&t=token"))
        #expect(server == nil)
    }
}
#endif
