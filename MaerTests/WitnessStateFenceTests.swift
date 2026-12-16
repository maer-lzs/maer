// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A witness reads only state it set itself. The app's store outlives a
/// run, so a witness that reads it without setting it measures what an
/// earlier run left on the simulator.
@MainActor
struct WitnessStateFenceTests {
    /// Every test file with its lines, comment lines blanked so a site keeps
    /// its line number; this file and the rig file are left out, their
    /// strings name what the fences count.
    private static func testTexts() throws -> [(name: String, lines: [String])] {
        try SourceTree.files(under: SourceTree.root.appendingPathComponent("MaerTests"))
            .filter { $0.pathExtension == "swift" && !["WitnessStateFenceTests.swift", "WitnessState.swift"].contains($0.lastPathComponent) }
            .map { file in
                (file.lastPathComponent, try SourceTree.text(file).components(separatedBy: "\n").map {
                    $0.trimmingCharacters(in: .whitespaces).hasPrefix("//") ? "" : $0
                })
            }
    }

    @Test("the app's coordinator keeps the app's Up Next and context")
    func theAppKeepsItsQueue() {
        let coordinator = CoordinatorRig.theApps(provider: MockProvider())
        #expect(coordinator.orders === PlayQueue.shared && coordinator.context === PlaybackContext.shared)
    }

    /// The player of the app counts into the app's statistics, as before;
    /// a witness's own statistics take their place only where it hands them in.
    @Test("the player counts into the app's statistics unless a witness hands in its own")
    func thePlayerCountsIntoTheAppsStatistics() {
        let app = PlayerViewModel(provider: MockProvider(), localTracks: { _ in [:] }, isOnline: { true })
        #expect(app.statsStore === ListeningStatsStore.shared)
        let own = OwnStats.make()
        let witness = PlayerViewModel(provider: MockProvider(), localTracks: { _ in [:] }, isOnline: { true }, stats: own)
        #expect(witness.statsStore === own && witness.statsStore !== ListeningStatsStore.shared)
    }

    @Test("the coordinator of a witness holds an Up Next and a context of its own")
    func theRigHoldsItsOwn() {
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        #expect(coordinator.orders !== PlayQueue.shared && coordinator.context !== PlaybackContext.shared)
    }

    /// Counts the occurrences of `PlayerCoordinator(` in the tests, not its
    /// declaration: a witness builds a coordinator only through the rig.
    @Test("Fence: a witness builds a coordinator only through the rig", .needsTheSources)
    func coordinatorsComeFromTheRig() throws {
        var sites: [String] = []
        for (name, lines) in try Self.testTexts() {
            for (index, line) in lines.enumerated() where line.contains("PlayerCoordinator(") {
                sites.append("\(name):\(index + 1)")
            }
        }
        #expect(sites.isEmpty, "\(sites.count) coordinators built past the rig: \(sites.prefix(12))")
    }

    /// Counts occurrences, not declarations: a line of a test that requires
    /// stored state to be absent (`#require(` with `== nil`), where stored
    /// state is `UserDefaults.standard`, `MaerSyncAccess.stored()` or a read
    /// of the keychain (`KeychainStore.`). A witness clears what it needs
    /// absent and puts it back; it never asks an earlier run to have left
    /// nothing.
    @Test("Fence: no witness requires stored state to be absent", .needsTheSources)
    func noRequirementOnAbsentState() throws {
        let stored = ["UserDefaults.standard", "MaerSyncAccess.stored()", "KeychainStore."]
        var sites: [String] = []
        for (name, lines) in try Self.testTexts() {
            for (index, line) in lines.enumerated()
            where line.contains("#require(") && line.contains("== nil") && stored.contains(where: line.contains) {
                sites.append("\(name):\(index + 1)")
            }
        }
        #expect(sites.isEmpty, "\(sites)")
    }

    /// Each call of `name` in the lines of a test file, outside a string
    /// literal, with the line it starts on and the text of its arguments up
    /// to the matching parenthesis, over as many lines as the call takes.
    private static func calls(of name: String, in lines: [String]) -> [(line: Int, arguments: String)] {
        var found: [(line: Int, arguments: String)] = []
        for (index, line) in lines.enumerated() {
            var search = line.startIndex
            while let hit = line.range(of: name + "(", range: search..<line.endIndex) {
                search = hit.upperBound
                // A name inside a string literal is text, not a call.
                guard line[line.startIndex..<hit.lowerBound].filter({ $0 == "\"" }).count % 2 == 0 else { continue }
                // A longer name that only ends in this one is another function.
                if hit.lowerBound > line.startIndex,
                   let before = line[line.index(before: hit.lowerBound)].unicodeScalars.first,
                   CharacterSet.alphanumerics.contains(before) {
                    continue
                }
                var depth = 1
                var arguments = ""
                var row = index
                var current = line
                var cursor = hit.upperBound
                scan: while true {
                    while cursor < current.endIndex {
                        let character = current[cursor]
                        if character == "(" { depth += 1 }
                        if character == ")" {
                            depth -= 1
                            if depth == 0 { break scan }
                        }
                        arguments.append(character)
                        cursor = current.index(after: cursor)
                    }
                    row += 1
                    guard row < lines.count else { break scan }
                    current = lines[row]
                    cursor = current.startIndex
                    arguments.append("\n")
                }
                found.append((index + 1, arguments))
            }
        }
        return found
    }

    /// The calls of these names in the tests whose arguments lack `label`.
    private static func callsWithout(_ label: String, of names: [String]) throws -> [String] {
        var sites: [String] = []
        for (file, lines) in try testTexts() {
            for name in names {
                for call in calls(of: name, in: lines) where !call.arguments.contains(label) {
                    sites.append("\(file):\(call.line) \(name)")
                }
            }
        }
        return sites
    }

    /// The premium answer with no access of its own still asks the
    /// keychain (here through its seat for witnesses): the seam changes
    /// nothing for the app, which never hands one in.
    @Test("the premium answer without an access of its own still reads the keychain")
    func theDefaultAccessIsTheKeychain() throws {
        let name = "default-access-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let feed = "https://free-\(UUID().uuidString.lowercased()).example/feed.xml"
        let signedIn = FeedAccessUnknownTests.keychain(PodcastIdentity.feedKey(feed), .value("anna\ngeheim"))
        PodcastFeedAuth.$reading.withValue(signedIn) {
            #expect(PodcastSubscriptions.premiumAnswer(feed, defaults: defaults) == true)
            #expect(PodcastSubscriptions.isPremiumFeed(feed, defaults: defaults))
            #expect(PodcastSubscriptions.staysHome(feed, defaults: defaults, ownHosts: []))
        }
        PodcastFeedAuth.$reading.withValue(FeedAccessUnknownTests.keychain(PodcastIdentity.feedKey(feed), .missing)) {
            #expect(PodcastSubscriptions.premiumAnswer(feed, defaults: defaults) == false)
            #expect(!PodcastSubscriptions.staysHome(feed, defaults: defaults, ownHosts: []))
        }
    }

    /// Counts calls, not declarations: a witness that asks why a feed stays
    /// home, or whether it is premium, hands in the access it set itself;
    /// without it the keychain of the simulator answers.
    @Test("Fence: a witness asks the premium rule with an access of its own", .needsTheSources)
    func premiumQuestionsBringTheirAccess() throws {
        let sites = try Self.callsWithout("access:", of: ["staysHome", "homeReason", "premiumAnswer", "isPremiumFeed"])
        #expect(sites.isEmpty, "\(sites.count) calls read the keychain of the simulator: \(sites.prefix(12))")
    }

    /// Counts calls, not declarations: a witness that asks whether a feed
    /// stays home hands in the own servers it set itself; without them the
    /// servers set up on the simulator answer.
    @Test("Fence: a witness asks whether a feed stays home with own servers of its own", .needsTheSources)
    func homeQuestionsBringTheirOwnServers() throws {
        let sites = try Self.callsWithout("ownHosts:", of: ["staysHome", "homeReason", "historyAdditions"])
        #expect(sites.isEmpty, "\(sites.count) calls read the servers of the simulator: \(sites.prefix(12))")
    }

    /// Counts calls, not declarations: a player a witness builds counts the
    /// seconds it plays into statistics of the witness's own (`stats:`);
    /// without them they go into the person's listening time in the app's
    /// statistics, which outlive the run.
    @Test("Fence: a witness builds a player on statistics of its own", .needsTheSources)
    func playersBringTheirStatistics() throws {
        var counts: [String: Int] = [:]
        for file in try Self.callsWithout("stats:", of: ["PlayerViewModel"]) {
            counts[String(file.prefix { $0 != ":" }), default: 0] += 1
        }
        // This file is read too: its strings name no call of the player.
        let own = try SourceTree.text(SourceTree.root.appendingPathComponent("MaerTests/WitnessStateFenceTests.swift"))
            .components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces).hasPrefix("//") ? "" : $0 }
        let here = Self.calls(of: "PlayerViewModel", in: own).filter { !$0.arguments.contains("stats:") }.count
        if here > 0 { counts["WitnessStateFenceTests.swift"] = here }
        let drift = StockDrift.findings(counts: counts, stock: Self.appStatisticsStock.mapValues(\.count))
        #expect(drift.isEmpty, "players counting into the app's statistics past the stock, or a stock above the count: \(drift)")
    }

    /// The one player built on the app's statistics on purpose.
    nonisolated static let appStatisticsStock: [String: (count: Int, reason: String)] = [
        "WitnessStateFenceTests.swift": (1, "the guard `thePlayerCountsIntoTheAppsStatistics` builds the app's player without `stats:` to witness that it counts into the app's statistics; it plays nothing"),
    ]

    /// Counts calls, not declarations: a library model a witness builds
    /// keeps and reads its library in a database of the witness's own
    /// (`database:`); without it the model reads and writes the app's. A
    /// case that loads more than once makes one database and hands it to
    /// each load.
    @Test("Fence: a witness builds a library model on a database of its own", .needsTheSources)
    func libraryModelsBringTheirDatabase() throws {
        var sites: [String] = []
        for (file, lines) in try Self.testTexts() {
            for call in Self.calls(of: "LibraryViewModel", in: lines) where !call.arguments.contains("database:") {
                sites.append("\(file):\(call.line)")
            }
        }
        #expect(sites.isEmpty, "\(sites.count) library models on the app's database: \(sites.prefix(12))")
    }

    /// Counts occurrences: no witness reaches the runner of the stands that
    /// travel between devices of the app. Started, it reads and writes the
    /// app's listening store and the pot; a witness builds a runner of its
    /// own with a carrier of its own.
    @Test("Fence: no witness reaches the app's runner of the travelling stands", .needsTheSources)
    func noWitnessStartsTheAppsCloudSync() throws {
        var sites: [String] = []
        for (file, lines) in try Self.testTexts() {
            for (index, line) in lines.enumerated() where line.contains("PodcastCloudSync.shared") {
                let before = line.components(separatedBy: "PodcastCloudSync.shared")[0]
                guard before.filter({ $0 == "\"" }).count % 2 == 0 else { continue }
                sites.append("\(file):\(index + 1)")
            }
        }
        #expect(sites.isEmpty, "\(sites)")
    }

    /// The app asks whether a title of a music server plays with whether
    /// that server is set up here; the rule answers both, so a witness sets
    /// it itself instead of reading the simulator's sign-in.
    @Test("a music title plays from its id only where its server is set up; the session asks the rule with the server's state", .needsTheSources)
    func aMusicTitleAsksWhetherItsServerIsSetUp() throws {
        for id in ["sub:never-seen", "jf:never-seen"] {
            #expect(SyncCarried.resolve(itemId: id, carried: nil, known: nil, sourceConfigured: false).item == nil,
                    "\(id) plays without its server")
            #expect(SyncCarried.resolve(itemId: id, carried: nil, known: nil, sourceConfigured: true).item != nil,
                    "\(id) does not play with its server set up")
        }
        let session = FetchAnswerTests.squeezed(try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/AppSession.swift")))
        #expect(session.contains("sourceConfigured: provider(for: itemId).isAvailable)"),
                "the session asks the rule with another state than its server's")
    }

    @Test("Fence: the conflict witness resolves on a rest of its own, never the app's shelf", .needsTheSources)
    func theConflictWitnessHasItsOwnRest() throws {
        let text = SyncContractFenceTests.stripped(try SourceTree.text(
            SourceTree.root.appendingPathComponent("MaerTests/GPodderConflictResolutionTests.swift")))
        let calls = text.components(separatedBy: "applyConflictResolution(").dropFirst()
        #expect(!calls.isEmpty && calls.allSatisfy { $0.prefix(200).contains("rest:") },
                "a resolution in the witness reads the app's resting shelf")
    }
}
#endif
