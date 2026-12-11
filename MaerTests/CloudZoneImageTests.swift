// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
@testable import Maer

/// The one rule for the image of a cloud carrier after a pull from the
/// start: what the pull brought, with what this device still has to send
/// laid over it.
struct CloudZoneImageTests {
    @Test("a queued value goes in, a queued removal goes out, everything else is the pull")
    func aQueuedValueAndRemovalOutlastAPullFromTheStart() {
        let whole = ["changed": "cloud", "removed": "cloud", "untouched": "cloud"]
        let image = CloudZoneImage.rebuilt(whole: whole, queued: ["changed": "device"], removed: ["removed"])
        #expect(image["changed"] == "device", "a queued value lost against the pull")
        #expect(image["removed"] == nil, "a queued removal came back with the pull")
        #expect(image["untouched"] == "cloud")
    }
}
#endif
