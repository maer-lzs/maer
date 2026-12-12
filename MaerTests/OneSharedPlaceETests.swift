// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The sync carriers' door and change reason, and the gpodder retries, each
/// in one place.
struct OneSharedPlaceETests {
    private static func count(_ needle: String, where keep: (URL) -> Bool) -> Int {
        ProjectFileIntegrityTests.sourceFiles()
            .filter(keep)
            .compactMap { try? SourceTree.text($0) }
            .reduce(0) { $0 + $1.components(separatedBy: needle).count - 1 }
    }

    @Test("the carriers ask the one door to the shared store and read the change reason once", .needsTheSources)
    func oneCarrierDoor() {
        #expect(Self.count("MAER_LIVE_KVS") { $0.path.contains("/Sources/Networking/") && $0.lastPathComponent.hasSuffix("Carrier.swift") } == 0)
        #expect(Self.count("NSUbiquitousKeyValueStoreChangeReasonKey") { $0.path.contains("/Sources/") } == 1)
    }

    @Test("the reason of a change of the shared store")
    func theChangeReason() {
        let with = Notification(name: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: nil,
                                userInfo: [NSUbiquitousKeyValueStoreChangeReasonKey: 2])
        #expect(CloudQuotaWatch.reason(of: with) == 2)
        let without = Notification(name: NSUbiquitousKeyValueStore.didChangeExternallyNotification)
        #expect(CloudQuotaWatch.reason(of: without) == nil)
    }

    @Test("gpodder retries by the shared policy", .needsTheSources)
    func oneRetryPolicy() throws {
        let text = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/GPodderClient.swift"))
        #expect(!text.contains("isTransientURLError"))
        #expect(!text.contains("0.4 * pow(2"))
    }
}
#endif
