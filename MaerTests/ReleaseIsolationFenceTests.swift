// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// An archive carries no warning that a nonisolated place reads the main
/// actor: the probe archive of 3.10 (69) had one, from a static property a
/// nonisolated function read. The Release build of every full run is the
/// archive's compile; it stops on such a warning, so the count is 0 before
/// any archive is made.
struct ReleaseIsolationFenceTests {
    /// This case runs outside the main actor and compiles without an `await`,
    /// so the function is nonisolated; the numbers are the rule itself. That
    /// the constant it reads is nonisolated too, only the warning of the
    /// Release build says, which stops the run.
    @Test("the side of a folder tile is read outside the main actor", arguments: [
        (width: 0, side: 0), (width: 44, side: 0), (width: 284, side: 100), (width: 620, side: 240), (width: 10_000, side: 240),
    ] as [(width: CGFloat, side: CGFloat)])
    func theSideOfAFolderTile(width: CGFloat, side: CGFloat) {
        #expect(PodcastFolderRow.side(forWidth: width) == side)
    }

}
#endif
