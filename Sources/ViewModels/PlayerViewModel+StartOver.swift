// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A title that starts over is told with its first heard second. Until then
/// it stays as it was: finished, or at its place, on the device, in the
/// queue, at the server and on the other devices. A tap by mistake that is
/// left again changes nothing, and neither does an end of the app.
extension PlayerViewModel {
    /// Whether the loaded title starts over and nothing of it was heard yet.
    var startsOverUnheard: Bool { startOverHeard != nil }

    /// The first second, less what the steps of the clock leave open.
    nonisolated static let startOverTold: Double = 0.9

    /// The title starts over: nothing of it is told before it is heard. What
    /// was heard before does not count towards the new beginning.
    func holdStartOver() {
        startOverHeard = 0
        startOverPlace = 0
        if isFinished { knewFinished = true }
    }

    /// The clock played on to `place`. With the first second the new stand
    /// lies on the device, which an end of the app then keeps, and goes to
    /// the server, or into the queue without an answer. While a jump is on
    /// its way the clock still names the old place, and nothing counts;
    /// while a mark of the person is on its way, that one decides first.
    func startOverSounds(to place: Double) {
        guard let heard = startOverHeard, isPlaying, jumpTarget == nil, marksUnderWay == 0,
              place.isFinite, let id = item?.id else { return }
        let sum = heard + max(0, place - startOverPlace)
        startOverPlace = place
        guard sum >= Self.startOverTold else {
            startOverHeard = sum
            return
        }
        concludeStartOver()
        saveLocalStand(id)
        refreshClaim(forced: true)
        // Starting over is meant: the lower place asks no question.
        suppressConflictForNextSync = true
        Task { await syncProgress(.restart) }
    }

    /// The start over is the title's stand from here on: whoever keeps a
    /// finished mark takes it back. The caller writes the stand.
    func concludeStartOver() {
        guard startsOverUnheard else { return }
        startOverHeard = nil
        // The person chose the beginning: no place missed before holds it back.
        missedPlace = nil
        if startSourceResolved { openStandMs = nil }
        if !isOfAnotherAccount { onStartOverHeard?() }
    }

    /// Whether a stand from elsewhere names the end of a title that starts
    /// over and was not heard yet: that is what the tap answered, and no
    /// place to go to.
    func endsTheStartOver(_ position: Double, markedDuration: Double?) -> Bool {
        startsOverUnheard && SyncRules.standsAtItsEnd(position: position, duration: knownDuration, markedDuration: markedDuration)
    }

    /// The title that starts over begins at a place the person chose with the
    /// open, a chapter of it: the wait goes on, and its second is one of that
    /// place.
    func startOver(at place: Double) async {
        await seek(to: place, userInitiated: false, saysRefusal: true)
        // A stop, or a jump of the person, came meanwhile and decides.
        guard !isStopped, startsOverUnheard else { return }
        // The place could not be built: the title stays where it was.
        guard abs(currentTime - landing(of: place)) <= 5 else { return }
        endsTheWayWithTheirWord()
        startOverHeard = 0
        ownStandMs = ownStampMs(item?.id)
        runningPlay?.chooses(currentTime, atMs: ownStandMs ?? 0)
        openStandMs = ownStandMs
        openStandKind = .chosen
    }

    /// The person starts the loaded title over; what plays it comes after.
    /// The place left counts as heard up to here. False when nothing may
    /// play it: the beginning cannot be loaded, which is said, or a stop came.
    @discardableResult
    func startOver() async -> Bool {
        guard await readyForAJump() else { return false }
        if isPlaying { recordHaltStand() }
        let wasHeld = startsOverUnheard
        // Before the place moves, or a tick meanwhile keeps the beginning.
        if !wasHeld { holdStartOver() }
        await seek(to: 0, userInitiated: false, saysRefusal: true)
        // A stop, or a jump of the person, came meanwhile and decides.
        guard !isStopped, startsOverUnheard else { return !isStopped }
        guard currentTime < 1 else {
            // The beginning could not be built: the title stays where it was.
            if !wasHeld { startOverHeard = nil }
            return false
        }
        endsTheWayWithTheirWord()
        isFinished = false
        eventSinceLoad = true
        ownStandMs = ownStampMs(item?.id)
        runningPlay?.chooses(currentTime, atMs: ownStandMs ?? 0)
        openStandMs = ownStandMs
        openStandKind = .chosen
        return true
    }
}
