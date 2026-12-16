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
