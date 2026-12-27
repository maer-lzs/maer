// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The login of a feed: where it is read, where it goes, and where it is
    /// taken away. Every stock is per file and equal to the count.
    @Suite struct FeedLoginFenceTests {
        static let auth = "Sources/Networking/PodcastFeedAuth.swift"

        /// The code lines of a file that hold one of the forms.
        static func lines(_ file: TreeFile, with forms: [String]) -> [String] {
            guard forms.contains(where: { file.code.contains($0) }) else { return [] }
            return file.codeLines.filter { line in forms.contains { line.contains($0) } }.map(String.init)
        }

        /// How often the forms stand in each file against the stock.
        static func drift(_ files: [TreeFile], _ forms: [String], stock: [String: Int]) -> [String] {
            var counts: [String: Int] = [:]
            for file in files {
                let count = lines(file, with: forms).count
                if count > 0 { counts[file.path] = count }
            }
            return StockDrift.findings(counts: counts, stock: stock)
        }

        // MARK: Reading

        @Test("the login of a feed is read in one place, through the seam, and no other file can name its item")
        func everyReaderGoesThroughTheOnePlace() throws {
            let store = try Tree.shared.file(Self.auth)
            try Fence.wholeSet(Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/Views/Planted.swift", text: "let raw = KeychainStore.load(forKey: \"feedAuth.\\(key)\")"),
                store.appending("\nstatic func past(_ feedKey: String) -> Secret? { KeychainStore.load(forKey: key(feedKey)) }\n"),
                TreeFile(path: Self.auth, text: ""),
            ]) { files in
                Self.drift(files, ["\"feedAuth."], stock: [Self.auth: 1])
                    + Self.drift(files, ["SharedKeychain.read(key(", "KeychainStore.read(forKey: key(", "KeychainStore.load(forKey: key("], stock: [Self.auth: 1])
            }
        }

        /// The files that answer the headers per title.
        /// STOCK WITHOUT SINGLE REASONS: a number is a count of lines; what
        /// the lines of a file are for stands above its entry.
        static let headerAnswerers: [String: Int] = [
            // The requirement per title and per address, each with its
            // default: the source's own headers, always known.
            "Sources/Providers/AudioProvider.swift": 4,
            // Forwards both forms to the title's own source.
            "Sources/Providers/MusicUnion.swift": 2,
            // Per address: the token only to the server's own host.
            "Sources/Providers/ABSProvider.swift": 1,
            "Sources/Providers/JellyfinProvider.swift": 1,
            // Per address: forwards to the server's client.
            "Sources/Providers/ABSPodcastProvider.swift": 1,
            // Per title only whether the login can be read; per address the
            // feed's own.
            "Sources/Providers/RSSProvider.swift": 2,
            // The same two answers for a station entered by hand.
            "Sources/Providers/RadioProvider.swift": 2,
        ]

        /// The readers outside the one place that take an unreadable login
        /// for none, each where that sends no request without it.
        /// STOCK WITHOUT SINGLE REASONS: a number is a count of lines; what
        /// the lines of a file are for stands above its entry.
        static let loginReaders: [String: Int] = [
            // The reason for a status after a fetch that went out. A removed
            // login and a server signed out of ask whether another feed of the
            // origin has one, and an unreadable one counts as held.
            "Sources/Providers/PodcastSubscriptions.swift": 2,
            // Adding a feed and its login sheet, on screens only an unlocked
            // device shows.
            "Sources/Views/PodcastSourceView.swift": 4,
            // The class label of a managed feed, on such a screen too.
            "Sources/Views/Podcasts/PremiumFeedsSection.swift": 1,
        ]

        /// The answers that lose the unknown: a declaration without the
        /// optional, a `??` behind the call, a header that knows only two.
        static func folds(_ file: TreeFile) -> [String] {
            guard ["streamAuthHeaders(forItemId", "authHeader(f", "hasCredentials(feedKey:"].contains(where: { file.code.contains($0) }) else { return [] }
            return file.codeLines.filter { line in
                (line.contains("func streamAuthHeaders(forItemId") && !line.contains("-> [String: String]?"))
                    || line.contains(#/streamAuthHeaders\(forItemId:.*\)\s*\?\?/#)
                    || line.contains("authHeader(feedKey:") || line.contains("authHeader(forItemId:")
                    || line.contains("hasCredentials(feedKey:")
            }.map { "folds the unknown into none: \($0.trimmingCharacters(in: .whitespaces))" }
        }

        @Test("nobody folds the three answers of a login into yes or no")
        func noCallerFoldsTheThreeAnswers() throws {
            try Fence.eachFile(Tree.shared.sources(), offenders: [
                "func streamAuthHeaders(forItemId itemId: String) -> [String: String] { [:] }",
                "let headers = provider.streamAuthHeaders(forItemId: id, to: url(of: track)) ?? [:]",
                "request.setValue(PodcastFeedAuth.authHeader(feedKey: key), forHTTPHeaderField: name)",
                "let value = PodcastFeedAuth.authHeader(forItemId: id)",
                "if PodcastFeedAuth.hasCredentials(feedKey: key) {}",
            ].map { TreeFile(path: "Sources/Planted.swift", text: $0) }, rule: Self.folds)
        }

        @Test("every answer of the headers and every reader of a login is in its stock")
        func everyAnswererAndReaderIsKnown() throws {
            try Fence.wholeSet(Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/Planted.swift", text: "func streamAuthHeaders(forItemId itemId: String) -> [String: String]? { nil }"),
                TreeFile(path: "Sources/Planted.swift", text: "let login = PodcastFeedAuth.credentials(feedKey: key)"),
                TreeFile(path: "Sources/Planted.swift", text: "if PodcastFeedAuth.signInHeld(feedKey: key) == true {}"),
                TreeFile(path: "Sources/Providers/RSSProvider.swift", text: ""),
            ]) { files in
                Self.drift(files, ["func streamAuthHeaders(forItemId"], stock: Self.headerAnswerers)
                    + Self.drift(files.filter { $0.path != Self.auth }, ["PodcastFeedAuth.credentials(", "PodcastFeedAuth.signInHeld("],
                                 stock: Self.loginReaders)
            }
        }

        /// The callers of the form with the address.
        /// STOCK WITHOUT SINGLE REASONS: each builds a request and hands
        /// over the address it asks.
        static let withAddress: [String: Int] = [
            // The queue once per track, the planner per address it plans,
            // the question whether a track needs a plan, and the one whether
            // its access changed since its stream was built.
            "Sources/ViewModels/PlayerViewModel.swift": 4,
            // Per file for its address.
            "Sources/Networking/DownloadManager.swift": 1,
            "Sources/Providers/MusicUnion.swift": 1,
            "Sources/Providers/ABSPodcastProvider.swift": 1,
        ]

        /// The callers of the form that says only whether a login can be read.
        /// STOCK WITHOUT SINGLE REASONS: each asks before it has an address
        /// and sends no request with the answer.
        static let readableOnly: [String: Int] = [
            // Before the first file.
            "Sources/Networking/DownloadManager.swift": 1,
            "Sources/Providers/MusicUnion.swift": 1,
            // The default of the form with the address.
            "Sources/Providers/AudioProvider.swift": 1,
        ]

        @Test("every caller that builds a request asks for the headers of its address")
        func everyReaderAsksWithTheAddress() throws {
            try Fence.wholeSet(Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/Planted.swift", text: "let headers = provider.streamAuthHeaders(forItemId: id)"),
                TreeFile(path: "Sources/Planted.swift", text: "let headers = provider.streamAuthHeaders(forItemId: id, to: url)"),
                TreeFile(path: "Sources/Networking/DownloadManager.swift", text: ""),
            ]) { files in
                var with: [String: Int] = [:], without: [String: Int] = [:]
                for file in files {
                    for line in Self.lines(file, with: ["streamAuthHeaders(forItemId:"]) where !line.contains("func streamAuthHeaders(") {
                        if line.contains(", to: ") { with[file.path, default: 0] += 1 } else { without[file.path, default: 0] += 1 }
                    }
                }
                return StockDrift.findings(counts: with, stock: Self.withAddress).map { "with the address, \($0)" }
                    + StockDrift.findings(counts: without, stock: Self.readableOnly).map { "without the address, \($0)" }
            }
        }

        @Test("no view asks the keychain for a feed's lock; the two places that need the three answers are named")
        func noViewReadsTheKeychainForALock() throws {
            let views = try Tree.shared.files(in: ["Sources/Views"])
            Fence.wholeSet(views, offenders: [
                "lock: PodcastSubscriptions.isPremiumFeed(show.feedURL)", "PodcastSubscriptions.premiumAnswer(url) ?? false",
                "let paid = PodcastSubscriptions.premiumFeeds(urls)", "PodcastFeedAuth.access(feedKey: key) != .absent",
            ].map { TreeFile(path: "Sources/Views/Planted.swift", text: $0) }) { files in
                Self.drift(files, ["isPremiumFeed(", "premiumAnswer(", "PodcastSubscriptions.premiumFeeds("], stock: [:])
                    + Self.drift(files, ["PodcastFeedAuth.access("], stock: [
                        // The add of a feed, in its button.
                        "Sources/Views/PodcastSourceView.swift": 1,
                        // The notice of a refused show, which waits for the unlock.
                        "Sources/Views/Podcasts/PodcastShowView.swift": 1,
                    ])
            }
        }

        // MARK: Leaving

        /// The functions of the store that take a login away, each with why.
        static let removals: [String: String] = [
            "set": "the person cleared the login",
            "clearRest": "the account's own logins are live again and settled, its resting copies go",
            "takeBack": "an add that failed takes back the login it had just stored",
            "remove": "the person disconnected the feed",
            "replaceForNewOwner": "another account owns the device; the login rests under the name of the account before, read back",
        ]

        /// The functions whose lines delete an item.
        static func removers(_ file: TreeFile) -> Set<String> {
            var found: Set<String> = []
            var current = "outside every function"
            for line in file.codeLines {
                if let name = line.firstMatch(of: #/func (\w+)/#)?.1 { current = String(name) }
                if line.contains("KeychainStore.delete(") || line.contains("SharedKeychain.remove(") { found.insert(current) }
            }
            return found
        }

        @Test("the store of the logins takes one away only in its named functions, and the change of account is called in one place")
        func theCredentialStoreHasItsNamedRemovals() throws {
            let store = try Tree.shared.file(Self.auth)
            try Fence.wholeSet(Tree.shared.sources(), offenders: [
                store.appending("\nstatic func forgetRefused(_ feedKey: String) { KeychainStore.delete(forKey: key(feedKey)) }\n"),
                TreeFile(path: "Sources/Planted.swift", text: "_ = PodcastFeedAuth.replaceForNewOwner(with: [:], leaving: keys)"),
            ]) { files in
                let found = try Self.removers(files.at(Self.auth))
                let strange = found.symmetricDifference(Self.removals.keys).sorted()
                return strange.map { "the stock of removals and the store differ at \($0)" }
                    + Self.drift(files.filter { $0.path != Self.auth }, ["PodcastFeedAuth.replaceForNewOwner("],
                                 stock: ["Sources/Networking/FeedAuthSync.swift": 1])
            }
        }

        @Test("the sign-in, the sign-out and the switch let the shared items follow the way, and nothing else does")
        func allThreeOccasionsCallTheRewrite() throws {
            let signIn = "Sources/Networking/MaerSyncSignIn.swift", settings = "Sources/Views/SettingsView.swift"
            try Fence.wholeSet(Tree.shared.sources(), offenders: [
                TreeFile(path: signIn, text: "SharedKeychain.followWay(by: \"sign-in\")"),
                TreeFile(path: signIn, text: "SharedKeychain.followWay(by: \"sign-out\")"),
                TreeFile(path: settings, text: ""),
                TreeFile(path: "Sources/Planted.swift", text: "SharedKeychain.followWay(by: \"start\")"),
            ]) { files in
                Self.drift(files, ["SharedKeychain.followWay(by: \"sign-in\")"], stock: [signIn: 1])
                    + Self.drift(files, ["SharedKeychain.followWay(by: \"sign-out\")"], stock: [signIn: 1])
                    + Self.drift(files, ["SharedKeychain.followWay(by: \"switch\")"], stock: [settings: 1])
                    + Self.drift(files, ["SharedKeychain.followWay(by:"], stock: [signIn: 2, settings: 1])
            }
        }

        @Test("one path sends a feed's address to the directory")
        func oneWayOutToTheDirectory() throws {
            try Fence.wholeSet(Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/Planted.swift", text: "try await directory\n    .episodes(feedURL: show.feedURL)"),
                TreeFile(path: "Sources/Planted.swift", text: "URL(string: \"https://api.example/episodes/byfeedurl\")"),
            ]) { files in
                Self.drift(files, [".episodes(feedURL:"], stock: ["Sources/Providers/PodcastSubscriptions.swift": 1])
                    + Self.drift(files, ["byfeedurl"], stock: ["Sources/Providers/PodcastDirectory.swift": 1])
            }
        }

        @Test("the step for the logins of old feeds has one caller, and only the question gives an origin its consent")
        func theStepAndTheGiver() throws {
            try Fence.wholeSet(Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/Planted.swift", text: "CleartextConsent.seedFeedLogins(shows: feeds, made: made)"),
                TreeFile(path: "Sources/Planted.swift", text: "CleartextConsent.giveOrigin(feed)"),
            ]) { files in
                Self.drift(files, ["CleartextConsent.seedFeedLogins("], stock: ["Sources/Providers/PodcastSubscriptions.swift": 1])
                    + Self.drift(files, ["CleartextConsent.giveOrigin("], stock: ["Sources/Views/CleartextHint.swift": 1])
            }
        }
    }
}
