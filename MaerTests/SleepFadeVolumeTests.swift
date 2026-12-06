// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// In the modes until the end of a chapter or track, what is left can grow
/// again (a jump back). Inside the fade the volume fell; once what is left
/// was longer than the fade again, the volume stayed low.
struct SleepFadeVolumeTests {
    @Test("inside the fade the volume follows what is left, outside it is full")
    func theTable() {
        #expect(PlayerViewModel.sleepFadeVolume(remaining: 5, fade: 10) == 0.5)
        #expect(PlayerViewModel.sleepFadeVolume(remaining: 0, fade: 10) == 0)
        #expect(PlayerViewModel.sleepFadeVolume(remaining: 10, fade: 10) == 1, "back over the fade the volume stays low")
        #expect(PlayerViewModel.sleepFadeVolume(remaining: 300, fade: 10) == 1)
    }
}
#endif
