// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Before the first unlock the lasting device id is unknown, and a fresh
/// claim from an earlier process of this device stands under it. The
/// runner cannot tell that claim from another device's then: it gives no
/// verdict, foreign or own, until the lasting id arrives, and judges again
/// under it.
@MainActor
struct ClaimUnknownIdTests {
    final class Box { var id: String? }

    private static let now = 1_000_000_000.0

    private static func claim(_ device: String, _ item: String, ageMs: Double = 5_000) -> PlaybackClaim {
        PlaybackClaim(deviceId: device, itemId: item, t: now - ageMs, position: 30, deviceName: device)
    }

    /// A runner over a carrier that holds `claims`, the lasting id in `box`,
    /// and every foreign verdict it fires.
    private static func runner(_ claims: [PlaybackClaim], _ box: Box)
        -> (PlaybackClaimSync, ClaimCarrierTests.RecordingCarrier, () -> [PlaybackClaim]) {
        let carrier = ClaimCarrierTests.RecordingCarrier()
        carrier.held = claims
        let sync = PlaybackClaimSync(carrier: carrier, deviceId: { box.id }, deviceName: { "iPhone" }, now: { now })
        var fired: [PlaybackClaim] = []
        sync.onForeignClaim = { fired.append($0) }
        return (sync, carrier, { fired })
    }

    @Test("id unknown, a fresh claim under the lasting id from before: no foreign verdict, no hint")
    func ownClaimFromBeforeIsNoVerdict() {
        let restoreSwitch = SyncSwitchProbe.armOn()
        defer { restoreSwitch() }
        let box = Box()
        let (sync, _, fired) = Self.runner([Self.claim("lasting", "rss:unknown:own")], box)
        sync.poll()
        #expect(fired().isEmpty, "the own claim from before counted as another device's")
        #expect(sync.hint == nil, "this device was shown as playing elsewhere")
    }

    @Test("id unknown, a fresh claim of another device: no verdict either, the two cannot be told apart")
    func foreignClaimWaitsForTheId() {
        let restoreSwitch = SyncSwitchProbe.armOn()
        defer { restoreSwitch() }
        let box = Box()
        let (sync, _, fired) = Self.runner([Self.claim("other", "rss:unknown:foreign")], box)
        sync.poll()
        #expect(fired().isEmpty, "a verdict without the lasting id")
        #expect(sync.hint == nil, "a hint without the lasting id")
    }

    @Test("before, at and after the id arrives: the own claim from before never counts as foreign")
    func ownClaimAcrossTheArrival() {
        let restoreSwitch = SyncSwitchProbe.armOn()
        defer { restoreSwitch() }
        let box = Box()
        let (sync, _, fired) = Self.runner([Self.claim("lasting", "rss:unknown:own-switch")], box)
        sync.poll()
        #expect(fired().isEmpty, "before the id arrived")
        box.id = "lasting"
        sync.poll()
        #expect(fired().isEmpty, "at or after the id arrived")
        #expect(sync.hint == nil)
    }

    @Test("before, at and after the id arrives: another device's claim is judged once, when the id is there")
    func foreignClaimJudgedOnArrival() {
        let restoreSwitch = SyncSwitchProbe.armOn()
        defer { restoreSwitch() }
        let box = Box()
        let other = Self.claim("other", "rss:unknown:foreign-switch")
        let (sync, _, fired) = Self.runner([other], box)
        sync.poll()
        #expect(fired().isEmpty, "before the id arrived")
        box.id = "lasting"
        sync.poll()
        #expect(fired() == [other], "judged once under the lasting id")
    }

    @Test("id unknown: a claim read is no seen foreign stamp, the own stamp does not climb over it")
    func unknownIdNotesNothingSeen() {
        let restoreSwitch = SyncSwitchProbe.armOn()
        defer { restoreSwitch() }
        let box = Box()
        let item = "rss:unknown:seen-\(UUID().uuidString)"
        let (sync, _, _) = Self.runner([Self.claim("lasting", item)], box)
        sync.poll()
        #expect(sync.seenStampMs(item) == nil, "the own claim from before was noted as seen elsewhere")
    }

    @Test("id known: a fresh claim of another device is judged foreign")
    func knownIdJudgesForeign() {
        let restoreSwitch = SyncSwitchProbe.armOn()
        defer { restoreSwitch() }
        let box = Box()
        box.id = "lasting"
        let other = Self.claim("other", "rss:known:foreign")
        let (sync, _, fired) = Self.runner([other], box)
        sync.poll()
        #expect(fired() == [other])
        #expect(sync.current == other)
    }

    @Test("id known: the own claim is not foreign")
    func knownIdKeepsOwn() {
        let restoreSwitch = SyncSwitchProbe.armOn()
        defer { restoreSwitch() }
        let box = Box()
        box.id = "lasting"
        let (sync, _, fired) = Self.runner([Self.claim("lasting", "rss:known:own")], box)
        sync.poll()
        #expect(fired().isEmpty)
        #expect(sync.hint == nil)
    }

    @Test("an orphan of another device goes with the id known, and stays while it is unknown")
    func orphansOnlyWithTheId() {
        let restoreSwitch = SyncSwitchProbe.armOn()
        defer { restoreSwitch() }
        let old = PlaybackClaimSync.orphanSeconds * 1000 + 60_000
        let box = Box()
        let (sync, carrier, _) = Self.runner([Self.claim("gone", "rss:orphan:a", ageMs: old)], box)
        sync.poll()
        #expect(carrier.removed.isEmpty, "removed without the lasting id")
        box.id = "lasting"
        sync.poll()
        #expect(carrier.removed == ["gone"])
    }

    @Test("the verdict waits at one place in the poll, and says each state once", .needsTheSources)
    func theWaitStandsInThePoll() throws {
        let code = try FetchAnswerTests.squeezedSource("Sources/Networking/PlaybackClaimSync.swift")
        let poll = try #require(code.range(of: "func poll() {"))
        let body = String(code[poll.upperBound...].prefix(1_600))
        let wait = body.range(of: "guard let own = deviceId() else {")
        let verdict = body.range(of: "dominantForeign(")
        #expect(wait.map { w in verdict.map { w.upperBound < $0.lowerBound } ?? false } ?? false,
                "the poll judges without waiting for the lasting id")
        #expect(code.components(separatedBy: "\"CLAIM verdict held: no lasting device id\"").count - 1 == 1,
                "the held state is said at one place")
        #expect(code.components(separatedBy: "\"CLAIM verdict under the lasting id\"").count - 1 == 1,
                "the arrival is said at one place")
    }
}
#endif
