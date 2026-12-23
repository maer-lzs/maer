// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// `musicProvider` answers „welche Musikquelle benutzt dieses Geraet",
/// and with two active servers Subsonic wins for now. That is the right
/// answer for a library list and the wrong one for a title that
/// carries its source in the identifier.
///
/// The album page is also reached from the FULL PLAYER (source page jump).
/// A running `jf:` album could therefore open it while the
/// configured answer was Subsonic, and every question about that identifier went
/// to a server that had never seen it: no titles, no star, no
/// album details.
@MainActor
struct MusicProviderForItemTests {
    @Test("The identifier decides, not the setting")
    func theIdDecidesNotTheSetting() {
        let session = AppSession.shared
        #expect(session.musicProvider(for: "jf:album:1") as AnyObject === JellyfinProvider.shared,
                "eine jf-Kennung muss zu Jellyfin, egal welche Quelle eingestellt ist")
        #expect(session.musicProvider(for: "sub:album:1") as AnyObject === SubsonicProvider.shared)
        #expect(session.musicProvider(for: "sub:song:7") as AnyObject === SubsonicProvider.shared)
    }

    /// Without a music namespace there is nothing to decide, and then the
    /// configured source is the only sensible answer. Without this case
    /// the door could point at a fixed server and the case above
    /// would still be green.
    @Test("Without a namespace the configured source answers")
    func withoutANamespaceTheConfiguredSourceAnswers() {
        let session = AppSession.shared
        #expect(session.musicProvider(for: "maer-playlist-42") as AnyObject
                === session.musicProvider as AnyObject)
        #expect(session.musicProvider(for: "") as AnyObject === session.musicProvider as AnyObject)
    }
}
#endif
