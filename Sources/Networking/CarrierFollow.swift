// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The one change of carrier the five runners make when the access of the
/// moment asks for another way than the held one (`CarrierWay.mustChange`):
/// the held carrier stops and leaves the register of refreshers, the next
/// one takes its place, and the generation moves on, so whatever the old
/// one still delivers lands in an old generation. Each runner spelled it
/// out itself before; what it does after the change (a reconcile, a poll)
/// stays its own. Fence `RestCostTwinsTests.theTwinsAreOne`.
@MainActor
enum CarrierFollow {
    /// Whether the carrier changed; the runner starts the new one then.
    static func change<Carrier>(_ carrier: inout Carrier, to next: () -> Carrier, name: String, stop: () -> Void,
                                generation: inout CarrierGeneration, signedIn: Bool, identityChanged: Bool) -> Bool {
        guard CarrierWay.mustChange(holdsService: CarrierWay.isService(carrierName: name),
                                    signedIn: signedIn, identityChanged: identityChanged) else { return false }
        stop()
        CarrierRefreshers.unregister(carrier as AnyObject)
        carrier = next()
        generation.advance()
        return true
    }
}
