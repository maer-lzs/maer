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

    @Test("a free feed address under the host of the person's own server goes to no directory", .ownStores)
    func anAddressOfTheOwnServerIsNotSent() async {
        AppStorageKeys.set("https://free.example", for: AppStorageKeys.absSignedInServer)
        let asked = Asked()
        let answer = await PodcastSubscriptions.historyAdditions(of: show("https://free.example/feed.xml?page=2"),
                                                                 browsed: true) { sent in
            asked.addresses.append(sent)
            return []
        }
        #expect(asked.addresses.isEmpty && answer == nil, "the address of the own server went to the directory")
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
}
#endif
