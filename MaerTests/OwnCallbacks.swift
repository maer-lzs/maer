// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
@testable import Maer

extension PlayerViewModel {
    /// The settings of the running case (`.ownStores`) also for what the
    /// player's clock and a reset of the media services do: the system calls
    /// both outside the case's task, where the app's settings would answer.
    func answerInOwnSettings() {
        let own = OwnSettings.store
        answering = { work in OwnSettings.$store.withValue(own, operation: work) }
    }
}
#endif
