// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The one door the services ask before the network, and its reach.
struct ReachabilityTests {
    @Test("the door follows the test's answer, not the host's network")
    func theDoorFollowsTheTestsAnswer() async {
        await Reachability.$assumed.withValue(false) {
            #expect(await Reachability.isConnected() == false)
        }
        await Reachability.$assumed.withValue(true) {
            #expect(await Reachability.isConnected() == true)
        }
    }

    @Test("without a network a service asks nothing, with a network it asks, independent of the host")
    func aServiceAsksOnlyWhenTheDoorSaysSo() async {
        let suite = "reachability-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let wire = RememberedNoneTests.Wire(["one": .files([(format: "VBR MP3", length: "600")])])
        let service = ArchiveRuntimeService(wire: wire.wire, suiteName: suite)
        await Reachability.$assumed.withValue(false) {
            #expect(await service.runtimeSeconds(identifier: "one") == nil)
        }
        #expect(wire.asks("one") == 0, "offline, the service asked the wire")
        await Reachability.$assumed.withValue(true) {
            #expect(await service.runtimeSeconds(identifier: "one") == 600)
        }
        #expect(wire.asks("one") == 1, "online, the service did not ask")
    }

    /// In the unit test host the door never asks the machine's network: a
    /// suite that sets nothing gets "there", whatever the host's network is.
    @Test("in the test host the door never asks the machine's network, without an answer from the test the network is there")
    func theTestHostNeverAsksTheMachine() async {
        #expect(TestProcess.isUnitTestHost, "the precondition: this process is the unit test host")
        #expect(Reachability.assumed == nil, "the precondition: the test set no answer")
        #expect(await Reachability.isConnected() == true)
    }

    /// Who names the monitor under `Sources/Networking` and
    /// `Sources/Providers`, each with its reason. The stock holds in both
    /// directions: a new file is a finding, and so is an entry that no
    /// longer names the monitor. Every other reader stands in
    /// `outsideStock`.
    nonisolated static let monitorStock: [String: String] = [
        "Reachability.swift": "the door itself",
        "MaerSyncCarriers.swift": "hands the monitor to the sync session as its path source, it reads nothing",
        "RoutinePlayback.swift": "a list page counts a routine's episodes synchronously; the start asks the door",
    ]

    /// Who reads the monitor outside those two folders, each with what the
    /// answer decides. Only two of them show it; the others decide before a
    /// load or a playback, synchronously, so they cannot ask the door
    /// (`async`). In the test host they follow the machine's network, and
    /// no fence keeps a witness from leaning on that; this stock only keeps
    /// the list true in both directions.
    nonisolated static let outsideStock: [String: String] = [
        "RootView.swift": "shows: the offline banner observes it",
        "PodcastHelpers.swift": "shows: the episode menu offers play and download by it",
        "FreeCatalogStore.swift": "decides: its four load gates start a catalog pass by it",
        "PlayerCoordinator.swift": "decides: opening refuses an undownloaded title offline, both next-item picks skip one, and a path change rebuilds a stopped load failure",
        "PlayerViewModel.swift": "decides: a missing track download restarts, and a failed local file is dropped for streaming",
        "PodcastAutoContinue.swift": "decides: offline the next episode is picked among the downloaded ones",
        "Lyrics.swift": "decides: offline LRCLIB is not asked and the round books a failure",
        "RadioArtwork.swift": "decides: a logo that does not serve is booked as a failure only online",
    ]

    /// The one answer to "does this process run under a test?": no other
    /// source reads the test host's environment key or asks the harness in
    /// its place.
    @Test("only TestProcess answers whether the process runs under a test", .needsTheSources)
    func oneAnswerToUnderTest() throws {
        let sources = SourceTree.root.appendingPathComponent("Sources")
        let files = SourceTree.files(under: sources).filter { $0.pathExtension == "swift" }
        var reading: [String] = []
        for file in files where file.lastPathComponent != "TestProcess.swift" {
            let code = SyncContractFenceTests.stripped(try SourceTree.text(file))
            if code.contains("XCTestConfigurationFilePath") { reading.append(file.lastPathComponent) }
        }
        #expect(!files.isEmpty, "the fence read the sources")
        #expect(reading.isEmpty, "the test host's key read outside TestProcess: \(reading)")
        #expect(TestProcess.isUnderTest, "the unit test host is under test")
    }
}
#endif
