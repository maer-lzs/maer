// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A feed address that carries access, or belongs to a private feed, goes
/// to no directory.
struct FeedAddressStaysHomeTests {

    private final class Asked {
        var addresses: [String] = []
    }

    private func show(_ feedURL: String) -> PodcastShow {
        PodcastShow(id: "feed:\(PodcastIdentity.feedKey(feedURL))", title: "Home", author: nil, artworkURL: nil,
                    description: nil, feedURL: feedURL, episodes: [])
    }

    /// The sign-ins of a witness: none, set here, not read from the keychain.
    private static let noSignIn: (String) -> PodcastFeedAuth.Access = { _ in .absent }
    private static let noKeychain: @Sendable (String) -> KeychainRead = { _ in .missing }

    @Test("a feed address with a secret does not go to the directory",
          arguments: ["https://paid.example/feed.xml?token=abc123",
                      "https://paid.example/feed.xml?show=7&freebie=xyz",
                      "https://user:secret@paid.example/feed.xml",
                      "https://user@paid.example/feed.xml"])
    func anAddressWithASecretIsNotSent(address: String) async {
        let asked = Asked()
        let answer = await PodcastSubscriptions.historyAdditions(of: show(address), browsed: false, ownHosts: []) { sent in
            asked.addresses.append(sent)
            return []
        }
        #expect(asked.addresses.isEmpty, "the directory was sent \(asked.addresses.count) address")
        #expect(answer == nil, "not asked is no finding")
    }

    @Test("a free feed address is asked")
    func aFreeAddressIsAsked() async throws {
        try await askFreeAddress()
    }

    /// An own server an earlier run left under the host of the free
    /// address does not make the address of the witness private.
    @Test("a free feed address over an own server left by an earlier run is asked")
    func aFreeAddressOverALeftoverOwnServer() async throws {
        try await Leftover.defaults([AppStorageKeys.absSignedInServer: "https://free.example"]) {
            try await askFreeAddress()
        }
    }

    /// The case of the free address, for the case and its witness.
    private func askFreeAddress() async throws {
        let name = "stays-home-free-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let address = "https://free.example/feed.xml?page=2"
        try #require(!PodcastSubscriptions.staysHome(address, defaults: defaults, ownHosts: [], access: Self.noSignIn),
                     "the free address counts as private here")
        let asked = Asked()
        let answer = await PodcastFeedAuth.$reading.withValue(Self.noKeychain) {
            await PodcastSubscriptions.historyAdditions(of: show(address), browsed: true, defaults: defaults,
                                                        ownHosts: []) { sent in
                asked.addresses.append(sent)
                return []
            }
        }
        #expect(asked.addresses == [address])
        #expect(answer?.isEmpty == true)
    }

    @Test("the rule: a secret in the address or one marked paid by hand stays, a free address goes")
    func theRule() throws {
        let name = "stays-home-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let free = "https://free.example/feed.xml"
        let marked = "https://marked.example/feed.xml"
        func stays(_ feed: String) -> Bool {
            PodcastSubscriptions.staysHome(feed, defaults: defaults, ownHosts: [], access: Self.noSignIn)
        }
        #expect(!stays(free))
        #expect(stays("https://paid.example/f?token=abc"))
        #expect(stays("https://u:p@paid.example/f"))
        #expect(!stays(marked))
        defaults.set([PodcastIdentity.feedKey(marked)], forKey: AppStorageKeys.premiumMarkedFeeds)
        #expect(stays(marked))
        #expect(!stays(free), "a marking of one feed holds another back")
        // A mirrored feed is never premium, but a secret in its address stays one.
        let mirrored = "https://mirror.example/feed.xml?token=abc"
        defaults.set([PodcastIdentity.feedKey(mirrored)], forKey: AppStorageKeys.pinchflatMirroredFeedKeys)
        #expect(stays(mirrored))
    }

    @Test("the export also holds back an address with a sign-in before the host")
    func theExportHoldsAnAddressWithUserInfoBack() {
        let split = OPMLExport.partition(
            shows: [("Free", "https://free.example/feed.xml"), ("Login", "https://u:p@paid.example/feed.xml"),
                    ("Token", "https://paid.example/feed.xml?key=abc")],
            staysHome: { _ in false })
        #expect(split.safe.map(\.title) == ["Free"])
        #expect(split.excluded.map(\.title) == ["Login", "Token"])
    }

    @Test("only one path sends a feed address to the directory, and it asks the rule before sending; the button stands under the same rule",
          .needsTheSources)
    func oneWayOutAndItAsksFirst() throws {
        let root = SourceTree.root.appendingPathComponent("Sources")
        var callers: [String] = []
        var senders: [String] = []
        for file in SourceTree.files(under: root) where file.pathExtension == "swift" {
            let text = try SourceTree.text(file)
            let code = text.split(separator: "\n", omittingEmptySubsequences: false)
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
            if code.contains(".episodes(feedURL:") { callers.append(file.lastPathComponent) }
            if code.contains("byfeedurl") { senders.append(file.lastPathComponent) }
        }
        #expect(callers == ["PodcastSubscriptions.swift"], "the directory's episode list is asked from \(callers)")
        #expect(senders == ["PodcastDirectory.swift"], "a feed address is sent to the directory from \(senders)")
        let store = try String(contentsOf: root.appendingPathComponent("Providers/PodcastSubscriptions.swift"), encoding: .utf8)
        #expect(store.components(separatedBy: "try await ask(").count - 1 == 1, "the directory is asked in another place")
        let head = try #require(store.range(of: "static func historyAdditions("))
        let guardAt = try #require(store.range(of: "guard !staysHome(show.feedURL, defaults: defaults, ownHosts: ownHosts) else {",
                                               range: head.upperBound..<store.endIndex))
        let askAt = try #require(store.range(of: "try await ask(show.feedURL)", range: head.upperBound..<store.endIndex))
        #expect(guardAt.lowerBound < askAt.lowerBound, "the address is sent before the rule is asked")
        let page = try String(contentsOf: root.appendingPathComponent("Views/Podcasts/PodcastShowView.swift"), encoding: .utf8)
        #expect(page.contains("if let show = liveShow, PodcastSubscriptions.mayAskDirectory(for: show.feedURL) {"))
    }
}
#endif
