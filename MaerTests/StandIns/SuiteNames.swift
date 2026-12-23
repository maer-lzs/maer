// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

// The names under which the cases reach the shared stand-ins through a
// suite. Each only hands through: the stand-in itself lies beside this file.
// A suite named here keeps its name as long as another file asks through it;
// new cases name the stand-in itself. A name goes with its last caller.

// MARK: - Readers of the sources (`SourceText`)

extension SyncContractFenceTests {
    nonisolated static func stripped(_ raw: String) -> String { SourceText.stripped(raw) }
}

extension FetchAnswerTests {
    nonisolated static func squeezed(_ raw: String) -> String { SourceText.squeezed(raw) }
    nonisolated static func squeezedSource(_ relative: String) throws -> String { try SourceText.squeezedSource(relative) }
}

extension StockDriftTests {
    nonisolated static func squeezed(_ line: some StringProtocol) -> String { SourceText.withoutWhitespace(line) }
}

extension IdQuestionDoorFenceTests {
    nonisolated static func withoutComment(_ line: Substring) -> Substring { SourceText.withoutComment(line) }
    nonisolated static func aliases(in text: String) -> [String] { SourceText.sessionAliases(in: text) }
}

extension ABSPodcastRefreshTests {
    nonisolated static func body(of signature: String, in code: String) -> String? {
        SourceText.declaration(of: signature, in: code)
    }
}

extension ProjectFileIntegrityTests {
    static func sourceFiles(sourceLocation: SourceLocation = #_sourceLocation) -> [URL] {
        SourceText.sourceFiles(sourceLocation: sourceLocation)
    }

    static func sourceTexts(in folders: [String] = ["Sources", "MaerWidgets", "LiveActivityWidget"]) -> [(name: String, text: String)] {
        SourceText.sourceTexts(in: folders)
    }
}

// MARK: - Sources of titles

extension HaltStandTests {
    typealias Server = CutOffServer
}

extension FailedLoadTests {
    typealias DeadAddressProvider = UnreachableProvider
    typealias MixedProvider = FileOrUnreachableProvider
}

extension TrackFileSizeTests {
    typealias SizedProvider = StatedSizeProvider
    typealias FixedAnswerHost = OneAnswerHost
    static func audioBytes(_ count: Int) -> Data { TrackSample.audioBytes(count) }
    static func withLength(_ length: Int) -> String { TrackSample.withLength(length) }
    static func book(_ id: String, path: String, size: Int64, seconds: Double = 1) -> LibraryItemDetail {
        TrackSample.book(id, path: path, size: size, seconds: seconds)
    }
}

// MARK: - Hosts on the loopback, and what a server's headers need

extension HeaderRedirectMeasureTests {
    typealias RecordingHost = HeadRecordingHost
    static func tone() throws -> Data { try ShortSound.tone() }
}

extension ServerHeadersWayTests {
    typealias HostBoundProvider = OneHostSignInProvider
    typealias MemoryKeys = MemoryHeaderKeys
    nonisolated static var name: String { GateHeader.name }
    nonisolated static var value: String { GateHeader.value }
    nonisolated static var needle: String { GateHeader.needle }
    static func carried(_ head: String) -> Int { GateHeader.carried(head) }
    static func until(_ condition: () -> Bool, seconds: Double = 10) async {
        await GateHeader.until(condition, seconds: seconds)
    }
    func headers(port: Int) -> MemoryHeaderKeys { GateHeader.headers(port: port) }
}

extension BulkImportTests {
    typealias Stand = FeedHost
    static func show(_ url: URL, title: String, episodes: Int = 2) -> PodcastShow {
        OwnSubscriptions.show(url, title: title, episodes: episodes)
    }
    static func store() async throws -> (PodcastSubscriptions, () -> Void) { try await OwnSubscriptions.store() }
    static func storeAndDefaults() async throws -> (PodcastSubscriptions, UserDefaults, () -> Void) {
        try await OwnSubscriptions.storeAndDefaults()
    }
}

// MARK: - Planted holdings and samples

extension NavidromeDoorTests {
    nonisolated static var old: String { NavidromeIds.old }
    nonisolated static var new: String { NavidromeIds.new }
}

extension NavidromeRekeyTests {
    nonisolated static var old: String { NavidromeIds.old }
    nonisolated static var new: String { NavidromeIds.new }
    static func detail(_ id: String, songs: [String]) -> LibraryItemDetail { PlantedStores.detail(id, songs: songs) }
    static func plant(_ items: [(id: String, songs: [String])], in directory: URL) async throws {
        try await PlantedStores.plant(items, in: directory)
    }
    static func unreadableDatabase(_ tables: [String], at path: String) async throws -> MaerDatabase {
        try await PlantedStores.unreadableDatabase(tables, at: path)
    }
    static func temporaryDirectory(_ name: String) throws -> URL { try PlantedStores.temporaryDirectory(name) }
}

extension OutwardItemRefTests {
    nonisolated static var saltA: Data { OutwardSamples.saltA }
    nonisolated static var saltB: Data { OutwardSamples.saltB }
    nonisolated static var serverA: String { OutwardSamples.serverA }
    nonisolated static var serverB: String { OutwardSamples.serverB }
    static func owners(_ pairs: [String: String]) -> ItemOwners { OutwardSamples.owners(pairs) }
}
#endif
