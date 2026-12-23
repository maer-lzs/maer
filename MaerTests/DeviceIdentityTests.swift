// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The name the other devices see for this one.
struct DeviceIdentityTests {
    @Test("on the Mac the device is called Mac, not iPad; iPhone and iPad keep the name of the system")
    func theMacIsNotAnIPad() {
        #expect(DeviceIdentity.name(system: "iPad", onMac: true) == "Mac")
        #expect(DeviceIdentity.name(system: "iPad", onMac: false) == "iPad")
        #expect(DeviceIdentity.name(system: "iPhone", onMac: false) == "iPhone")
    }

    @Test("a gpodder server hears the name the other devices see")
    @MainActor
    func gpodderHearsTheSameName() {
        #expect(GPodderSync.deviceCaption() == DeviceIdentity.name)
    }
}
#endif
