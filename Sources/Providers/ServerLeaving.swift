// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A server leaves the device: it signed out, or another address or
/// sign-in took its place. The one place for what it leaves behind: the
/// purgeable covers of its kind go (`Artwork.forgetServerCovers`), since the
/// next server of the kind may name another picture alike, and its held
/// downloads end; a player on one of its titles ends, with the mini bar (the
/// standby pointer stays at a sign out and rests with its user where another
/// one signs in, `HeldStands.takeLastTitles`), so it writes no snapshot of that title again;
/// last, its titles leave the widget's rows, and the player's snapshot goes
/// with its cover when it is one of them. Only the widget's files wait.
/// `owns` is the family's namespace, `covers`
/// its kind of cover names; `allRows` takes every row, for a sign out the
/// home page computes nothing after; `replaced` says that another account
/// holds the source already, so the player writes no stand with its access.
enum ServerLeaving {
    /// The first step alone, at once: asked before the next account's
    /// access is stored, so no tick between the storing and the rest of the
    /// leaving writes the stand of the account before with it.
    static func endPlayer(_ owns: (String) -> Bool, replaced: Bool, player: PlayerCoordinator?) {
        (player ?? AppSession.shared.playerCoordinator).endPlayback(ownedBy: owns, replaced: replaced)
    }

    static func forget(_ owns: (String) -> Bool, covers: ImageCache.ServerImageKind, allRows: Bool = false,
                       replaced: Bool = false, player: PlayerCoordinator? = nil, downloads: DownloadManager? = nil) async {
        // Before the first wait: the next account may ask for a cover or go
        // on with a held download in it.
        Artwork.forgetServerCovers(of: covers)
        (downloads ?? DownloadManager.shared).forgetHeld(ownedBy: owns)
        (player ?? AppSession.shared.playerCoordinator).endPlayback(ownedBy: owns, replaced: replaced)
        await ContinueRowsWriter.forgetServer(owns, allRows: allRows)
    }

    /// The consent to send to a server's plain public address goes when it
    /// is signed out of. A feed that still has its login at that origin
    /// keeps the consent of the origin, also where the server's was the only
    /// one: the person agreed to send there in the open.
    static func forgetConsent(_ address: String) {
        guard PodcastSubscriptions.holdsLogin(atOriginOf: address) else { return CleartextConsent.forget(address) }
        CleartextConsent.forgetAllButOrigin(address)
    }

    /// A source that leaves its server for another one forgets the consent
    /// to the address it left, by the same rule. The same address under
    /// another user keeps it: the question before that sign-in has just
    /// given it.
    static func forgetConsent(_ former: String, for new: String) {
        guard CleartextConsent.key(of: former) != CleartextConsent.key(of: new) else { return }
        forgetConsent(former)
    }
}
