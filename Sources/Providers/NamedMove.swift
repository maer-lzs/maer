// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The person entered the address the app named for their music server
/// (`NamedAddress`): it is the same server and nothing of it leaves this
/// device. Its access goes as at every new address, since it belongs to the
/// host it was handed out at.
enum NamedMove {
    /// Before the new address is stored. False for every other address and for
    /// another user: that is another account.
    static func begins(_ service: AccountStamp.Service, to new: String, user: String, id: String = "") -> Bool {
        guard let account = AccountStamp.now(service),
              AddressMoves.isNamed(new, user: user, for: account.server, of: account.user ?? "") else { return false }
        AddressMoves(defaults: AppStorageKeys.store).noteNamed(account, to: new, id: id)
        CleartextConsent.forgetLeft(account.server, for: new)
        if service == .subsonic { SubsonicKeyMove.follow(from: account.server, to: new) }
        Logger.music.notice("MUSICMOVE the server goes on at the address it named: its titles stay")
        return true
    }

    /// Once the new address is stored, and at every start, for an app that
    /// ended in between: the rows written under the address before are of now.
    /// `plays` is the name of the service in the list of the held plays.
    static func follow(_ service: AccountStamp.Service, address: String, user: String, plays: String, in list: HeldPlays = .app) {
        let moves = AddressMoves(defaults: AppStorageKeys.store)
        let before = moves.namedBefore(service)
        guard !before.isEmpty else { return }
        let account = ServerAddressSwitch.accountName(address: address, user: user)
        list.follow(to: HeldPlayRule.account(service: plays, server: address, user: user)) { held in
            held.hasPrefix(plays + "|") && moves.isGoneOn(from: String(held.dropFirst(plays.count + 1)), to: account)
        }
        guard service == .subsonic else { return }
        for old in before { MusicServerStampBook.move(from: old, to: address) }
        SongCoverArtMemo.follow(to: "\(address)|\(user)") { kept in
            guard let bar = kept.lastIndex(of: "|") else { return false }
            return moves.isGoneOn(from: ServerAddressSwitch.accountName(address: String(kept[..<bar]), user: String(kept[kept.index(after: bar)...])),
                                  to: account)
        }
    }
}
