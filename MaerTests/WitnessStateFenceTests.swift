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

    /// Whether a title of a music server plays depends on that server being
    /// set up here. The rule takes the answer as a parameter; the session
    /// gives it its server's, which without a sign-in is no. That it is the
    /// server's in the other case too, a fence of `tools/fences` holds.
    @Test("a music title plays from its id only where its server is set up", .ownStores, arguments: ["sub:never-seen", "jf:never-seen"])
    @MainActor
    func aMusicTitleAsksWhetherItsServerIsSetUp(_ id: String) {
        #expect(SyncCarried.resolve(itemId: id, carried: nil, known: nil, sourceConfigured: false).item == nil)
        #expect(SyncCarried.resolve(itemId: id, carried: nil, known: nil, sourceConfigured: true).item != nil)
        #expect(AppSession.shared.resolve(forId: id, carried: nil).item == nil, "the session plays it without a sign-in")
    }
}
#endif
