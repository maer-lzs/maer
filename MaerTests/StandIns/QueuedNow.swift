// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
@testable import Maer

extension SyncQueue {
    /// Queues a stand of the account signed in now, for a witness whose
    /// stand comes from no write that failed. The app itself takes the
    /// account before its first wait and hands it in.
    func enqueue(itemId: String, currentTime: Double, duration: Double, isFinished: Bool, atMs: Double? = nil) async {
        await enqueue(itemId: itemId, currentTime: currentTime, duration: duration, isFinished: isFinished,
                      account: stamp(of: itemId), atMs: atMs)
    }
}
#endif
