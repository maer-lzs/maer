// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Combine
import AVFoundation
import MediaPlayer
import UIKit

/// Sleep timer (fixed minutes / until chapter end) incl. volume fade.
extension PlayerViewModel {

    // MARK: - Sleep timer

    /// Fades out in the last seconds; on timer end pause and reset the volume
    /// for the next playback.
    private func applySleepFade(remaining: Double) {
        guard let volume = Self.sleepFadeVolume(remaining: remaining, fade: sleepFadeDuration) else { return }
        player?.volume = volume
    }

    /// The volume of the sleep fade for what is left: inside the fade it
    /// follows what is left, outside it is full again. What is left can
    /// grow (a jump back in the modes until a chapter or track ends), and
    /// the volume then stayed as low as the fade had set it.
    nonisolated static func sleepFadeVolume(remaining: Double, fade: Double) -> Float? {
        guard remaining < fade else { return 1 }
        return Float(max(0, remaining / fade))
    }

    private func finishSleepTimer() {
        pause(byThePerson: false)
        player?.volume = 1
        sleepTimerRemaining = nil
        sleepUntilChapterEnd = false
        sleepUntilTrackEnd = false
    }

    func startSleepTimer(minutes: Double, remember: Bool = true) {
        // Remembered here for every choice of the person; a rest carried to
        // a new title and an extension are no choice of minutes and pass
        // `remember: false`, or the offer became 7.4 or 45 minutes.
        if remember { AppStorageKeys.rememberSleepTimer(minutes: minutes) }
        sleepTask?.cancel()
        player?.volume = 1
        sleepUntilChapterEnd = false
        sleepUntilTrackEnd = false
        sleepTimerRemaining = minutes * 60
        // Count only while actually LISTENING. Pausing freezes the timer (its
        // purpose is "stop after X minutes of listening", not wall-clock time).
        runSleepTicks { vm in
            guard let remaining = vm.sleepTimerRemaining else { return nil }
            return vm.isPlaying ? remaining - 1 : remaining
        }
    }

    /// The one tick loop of every sleep mode: once a second the mode says
    /// what is left (nil ends the loop), the loop shows it, fades and
    /// finishes. A value that did not move (paused) is neither written nor
    /// faded again.
    private func runSleepTicks(_ remainingNow: @escaping @MainActor (PlayerViewModel) -> Double?) {
        let pause = sleepTickPause
        sleepTask = Task { [weak self] in
            // The model is bound per pass, after the sleep.
            while !Task.isCancelled {
                await pause(1)
                guard let self, !Task.isCancelled else { break }
                guard let remaining = remainingNow(self) else { break }
                if self.sleepTimerRemaining != remaining {
                    self.sleepTimerRemaining = remaining
                    self.applySleepFade(remaining: remaining)
                }
                if remaining <= 0 {
                    self.finishSleepTimer()
                    break
                }
            }
        }
    }

    /// The app's wait between two counts. A cancel ends it early, and the
    /// loop asks for the cancel right after it.
    static func sleepTick(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    func cancelSleepTimer() {
        sleepTask?.cancel()
        player?.volume = 1
        sleepTimerRemaining = nil
        sleepUntilChapterEnd = false
        sleepUntilTrackEnd = false
    }

    /// Extends the running timer by the given minutes. End-of-chapter/track
    /// modes are converted into a fixed countdown (current remaining + extra).
    func extendSleepTimer(byMinutes minutes: Double) {
        guard let remaining = sleepTimerRemaining else { return }
        startSleepTimer(minutes: (remaining + minutes * 60) / 60, remember: false)
    }

    /// Sleep until the end of the CURRENT track (multi-file books). Same
    /// mechanics as the chapter-end mode, different boundary. Without a known
    /// end a running timer counts on.
    func startSleepTimerUntilTrackEnd() {
        guard let end = currentTrackEndTime() else { return }
        sleepTask?.cancel()
        sleepUntilChapterEnd = false
        sleepUntilTrackEnd = true
        player?.volume = 1
        sleepTimerRemaining = max(end - currentTime, 0)
        runSleepTicks { vm in max(end - vm.currentTime, 0) }
    }

    /// Sleep timer until the end of the current chapter. Instead of fixed
    /// minutes, playback runs to the chapter boundary and then pauses. Where
    /// no chapter runs a running timer counts on: the question comes before
    /// the cancel, which would freeze its rest and never pause the playback.
    func startSleepTimerUntilChapterEnd() {
        guard let chapter = currentChapter else { return }
        sleepTask?.cancel()
        sleepUntilChapterEnd = true
        sleepUntilTrackEnd = false
        player?.volume = 1
        let end = chapter.end
        sleepTimerRemaining = max(end - currentTime, 0)
        runSleepTicks { vm in max(end - vm.currentTime, 0) }
    }
}
