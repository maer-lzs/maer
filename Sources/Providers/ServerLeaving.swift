// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A server leaves the device: it signed out, or another address or
/// sign-in took its place. The one place for what it leaves behind: a
/// player on one of its titles ends first, with the mini bar (the standby
/// pointer stays), so it writes no snapshot of that title again; then its
/// titles leave the widget's rows, and the player's snapshot goes with its
/// cover when it is one of them; last, the purgeable covers of its kind go
/// (`Artwork.forgetServerCovers`), since the next server of the kind may
/// name another picture alike. `owns` is the family's namespace, `covers`
/// its kind of cover names; `allRows` takes every row, for a sign out the
/// home page computes nothing after; `replaced` says that another account
/// holds the source already, so the player writes no stand with its access.
enum ServerLeaving {
    static func forget(_ owns: (String) -> Bool, covers: ImageCache.ServerImageKind, allRows: Bool = false,
                       replaced: Bool = false, player: PlayerCoordinator? = nil, downloads: DownloadManager? = nil) async {
        (player ?? AppSession.shared.playerCoordinator).endPlayback(ownedBy: owns, replaced: replaced)
        await ContinueRowsWriter.forgetServer(owns, allRows: allRows)
        Artwork.forgetServerCovers(of: covers)
        (downloads ?? DownloadManager.shared).forgetHeld(ownedBy: owns)
    }
}
