// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Synchronization
@testable import Maer

/// A tile's lock comes from an index built before anything is drawn: the
/// feeds with a sign-in and the three lists. Before, every tile read the
/// keychain in its body, at every tab switch.
struct FeedLockIndexTests {
    private static let feed = "https://feeds.test/show.xml"
    private static var key: String { PodcastIdentity.feedKey(feed) }

    @Test("the index answers by the rule of a paid feed, without reading anything")
    func theIndexAnswersByTheRule() {
        let key = Self.key
        #expect(FeedLockIndex(signedIn: [key]).isPremium(feedURL: Self.feed), "a sign-in makes a feed paid")
        #expect(!FeedLockIndex(signedIn: [key], mirrored: [key]).isPremium(feedURL: Self.feed),
                "a feed held on a mirror is never paid")
        #expect(FeedLockIndex().isPremium(feedURL: "https://feeds.test/show.xml?token=abc"), "a token address")
        #expect(FeedLockIndex(blocked: [key]).isPremium(feedURL: Self.feed), "a feed that refused")
        #expect(FeedLockIndex(manual: [key]).isPremium(feedURL: Self.feed), "a feed marked by hand")
        #expect(FeedLockIndex().isPremium(feedURL: "https://www.patreon.com/rss/show"), "a known members host")
    }
}

/// The store keeps its index current after every change of the feed
/// sign-ins and of the marks, and a lock never reads the keychain.
@MainActor
struct FeedLockIndexStoreTests {
    private static let feed = "https://feeds.test/indexed.xml"
    private static var key: String { PodcastIdentity.feedKey(feed) }

    private static func store() throws -> (PodcastSubscriptions, UserDefaults, () -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lockindex-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = "lockindex-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let subs = PodcastSubscriptions(fileURL: folder.appendingPathComponent("podcast_subscriptions.json"),
                                        database: MaerDatabase(path: folder.appendingPathComponent("maer.sqlite").path),
                                        defaults: defaults, isTheApp: false)
        return (subs, defaults, {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        })
    }

    @Test("every way that changes the feed sign-ins renews the index")
    func everyWayRenewsTheIndex() throws {
        let (subs, defaults, done) = try Self.store()
        defer { done() }
        var listed: Set<String> = []
        subs.feedAuthListing = { listed }
        let key = Self.key
        listed = [key]
        PodcastFeedAuth.set(feedKey: key, user: "u", password: "p", defaults: defaults, writing: { _, _, _ in true })
        #expect(subs.isPremium(feedURL: Self.feed), "a sign-in saved: the feed is not paid on its tiles")
        listed = []
        PodcastFeedAuth.set(feedKey: key, user: "", password: "", defaults: defaults, writing: { _, _, _ in true },
                            deleting: { _ in })
        #expect(!subs.isPremium(feedURL: Self.feed), "a sign-in removed: the feed stays paid")
        listed = [key]
        PodcastFeedAuth.putBack(feedKey: key, user: "u", password: "p", momentMs: nil, defaults: defaults,
                                writing: { _, _, _ in true })
        #expect(subs.isPremium(feedURL: Self.feed), "a sign-in put back")
        listed = []
        PodcastFeedAuth.set(feedKey: key, user: "", password: "", defaults: defaults, writing: { _, _, _ in true },
                            deleting: { _ in })
        listed = [key]
        let entry = FeedAuthBlock.Entry(credentials: FeedAuthBlock.Credentials(user: "u", password: Secret("p")), at: 1)
        PodcastFeedAuth.apply([key: entry], mine: [:], defaults: defaults, writing: { _, _ in true })
        #expect(subs.isPremium(feedURL: Self.feed), "a sign-in that arrived from another device")
    }

    @Test("a mark by hand renews the index")
    func aMarkRenewsTheIndex() throws {
        let (subs, defaults, done) = try Self.store()
        defer { done() }
        subs.feedAuthListing = { [] }
        PodcastSubscriptions.setManualPremium(true, feedURL: Self.feed, defaults: defaults)
        #expect(subs.isPremium(feedURL: Self.feed))
    }

    @Test("a hundred tiles ask their lock without one read of the keychain")
    func aLockReadsNoKeychain() throws {
        let (subs, _, done) = try Self.store()
        defer { done() }
        subs.feedAuthListing = { [] }
        let reads = Mutex(0)
        PodcastFeedAuth.$reading.withValue({ _ in reads.withLock { $0 += 1 }; return .missing }) {
            for index in 0..<100 { _ = subs.lock(feedURL: "https://feeds.test/tile\(index).xml") }
        }
        #expect(reads.withLock { $0 } == 0, "a tile reads the keychain while it is drawn")
    }
}

struct FeedLockFenceTests {
    private static func text(_ path: String) throws -> String {
        SyncContractFenceTests.stripped(try SourceTree.text(SourceTree.root.appendingPathComponent(path)))
    }

    @Test("Fence: no view asks the keychain for a feed's lock; the two places that need its three answers are named", .needsTheSources)
    func noViewReadsTheKeychainForALock() throws {
        var premium: [String] = []
        var access: [String] = []
        for file in SourceTree.files(under: SourceTree.root.appendingPathComponent("Sources/Views"))
        where file.pathExtension == "swift" {
            let text = SyncContractFenceTests.stripped(try SourceTree.text(file))
            let name = SourceTree.relativePath(of: file)
            // The static questions read the keychain per feed; a view asks
            // the store, which reads its index. `premiumFeeds` came in after
            // the measurement found the snapshot of the podcast sections.
            if text.contains("isPremiumFeed(") || text.contains("premiumAnswer(")
                || text.contains("PodcastSubscriptions.premiumFeeds(") { premium.append(name) }
            let reads = text.components(separatedBy: "PodcastFeedAuth.access(").count - 1
            if reads > 0 { access.append("\(name): \(reads)") }
        }
        #expect(premium.isEmpty, "a view asks the keychain for a lock: \(premium)")
        // The banner of a refused show needs the keychain's three answers
        // (waits for the unlock); the add of a feed reads it in its button.
        #expect(access.sorted() == ["Sources/Views/PodcastSourceView.swift: 1", "Sources/Views/Podcasts/PodcastShowView.swift: 1"],
                "a view reads a feed's sign-in: \(access)")
    }

    @Test("Fence: every write and removal of a feed's sign-in goes through the door that renews the index", .needsTheSources)
    func everyChangePassesTheDoor() throws {
        let auth = try Self.text("Sources/Networking/PodcastFeedAuth.swift")
        var missing: [String] = []
        for body in auth.components(separatedBy: "static func ").dropFirst() {
            let name = String(body.prefix(while: { $0 != "(" && $0 != "<" }))
            let end = body.components(separatedBy: "\n    }").first ?? body
            let changes = end.contains("writing(feedKey") || end.contains("writing(key")
                || end.contains("saving(key(") || end.contains("deleting(key(") || end.contains("delete(forKey: key(")
            if changes, !end.contains("changed()") { missing.append(name) }
        }
        #expect(missing.isEmpty, "a sign-in changes past the door, the tiles keep the old lock: \(missing)")
    }

    /// Measured at the frames: with `.contentTransition(.identity)` alone the
    /// target symbol still lacked a frame; without an animation of its colour
    /// it stood in every one. The pill still glides.
    @Test("Fence: the symbol of a tab changes its colour without an animation", .needsTheSources)
    func theTabSymbolHasNoTransition() throws {
        let bar = try Self.text("Sources/Views/MediaTabBar.swift")
        let symbol = bar.components(separatedBy: "let symbol = Image(systemName: cell.systemImage)").dropFirst().first?
            .components(separatedBy: "let word").first ?? ""
        #expect(symbol.contains(".transaction { $0.animation = nil }"), "the symbol fades out and in on every switch")
    }
}
#endif
