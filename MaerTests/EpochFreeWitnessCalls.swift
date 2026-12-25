// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
@testable import Maer

// The six writers that take the owner epoch name it in the app, every
// caller says it, so a sender that forgets it does not turn the check off
// in silence. A witness writes without an account behind it; these forms
// of the test target alone hand `nil` on, and the app does not see them.

extension ListeningStore {
    static func store(_ itemId: String, entry: [Double], in defaults: UserDefaults = AppStorageKeys.store) {
        store(itemId, entry: entry, epoch: nil, in: defaults)
    }

    static func noteFlushed(_ itemId: String, position: Double, atMs: Double, in defaults: UserDefaults = AppStorageKeys.store) {
        noteFlushed(itemId, position: position, atMs: atMs, epoch: nil, in: defaults)
    }

    static func clearBackup(_ itemId: String, in defaults: UserDefaults = AppStorageKeys.store) {
        clearBackup(itemId, epoch: nil, in: defaults)
    }
}

extension PlaybackClaimSync {
    func claimIfDue(itemId: String, from writer: AnyObject? = nil,
                    position: Double? = nil, duration: Double? = nil, title: String? = nil,
                    playAt: Double? = nil, epoch: Int? = nil, forced: Bool) {
        claimIfDue(itemId: itemId, from: writer, position: position, duration: duration, title: title,
                   playAt: playAt, person: nil, epoch: epoch, forced: forced)
    }

    func release(itemId: String, position: Double? = nil, duration: Double? = nil, epoch: Int? = nil) {
        release(itemId: itemId, position: position, duration: duration, person: nil, epoch: epoch)
    }
}

extension PodcastCloudSync {
    func sendState(changedId id: String, deliberate: Bool, nowMs: Double = Date().timeIntervalSince1970 * 1000) {
        sendState(changedId: id, deliberate: deliberate, epoch: nil, nowMs: nowMs)
    }
}
#endif
