// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A directory hands out an `http://` address for a feed or a cover that
/// answers identically over https, so a foreign address is raised; a server
/// the person entered keeps its scheme. The cases that raise name no own
/// server (`ownHosts: []`), so the register of the test's host plays no part.
struct PodcastFeedAddressTests {
    /// The image door raises a feed's cleartext image address the same
    /// way, and keeps host, path and query.
    @Test("an http image address goes out as https, otherwise unchanged")
    func imageAddressIsRaised() {
        let raised = PodcastFeedAddress.upgraded(URL(string: "http://ichef.bbci.co.uk/images/ic/3000x3000/p0.jpg?v=1")!, ownHosts: [])
        #expect(raised.absoluteString == "https://ichef.bbci.co.uk/images/ic/3000x3000/p0.jpg?v=1")
        let kept = PodcastFeedAddress.upgraded(URL(string: "https://files.relay.fm/a.png")!)
        #expect(kept.absoluteString == "https://files.relay.fm/a.png")
    }

    @Test("the device itself is not upgraded: an address on the loopback stays http, every other host does not")
    func loopbackStaysCleartext() {
        for host in ["127.0.0.1:8811", "localhost:8080", "[::1]:9"] {
            let url = URL(string: "http://\(host)/cover.png")!
            #expect(PodcastFeedAddress.upgraded(url, ownHosts: []) == url, "\(host) was raised")
        }
        #expect(PodcastFeedAddress.upgraded(URL(string: "http://127.0.0.2/cover.png")!, ownHosts: []).scheme == "https",
                "a neighbour of the loopback is not the device")
        #expect(PodcastFeedAddress.upgraded(URL(string: "http://192.168.178.5/cover.png")!, ownHosts: []).scheme == "https")
    }

    @Test("an own server keeps http, for covers and feeds; a foreign host beside it is upgraded")
    func anOwnServerKeepsItsScheme() throws {
        let own: Set<String> = ["100.64.0.7", "nas.local"]
        for address in ["http://100.64.0.7:13378/api/items/1/cover", "http://nas.local:4533/rest/getCoverArt?id=1"] {
            let url = try #require(URL(string: address))
            #expect(PodcastFeedAddress.upgraded(url, ownHosts: own) == url, "\(address) was raised")
        }
        #expect(PodcastFeedAddress.requestURL("http://nas.local:8945/feeds/channel.xml", ownHosts: own)?.absoluteString
                == "http://nas.local:8945/feeds/channel.xml", "a feed on an own server was raised")
        #expect(PodcastFeedAddress.upgraded(try #require(URL(string: "http://100.64.0.8/cover.jpg")), ownHosts: own).scheme == "https",
                "a neighbour of an own server is not it")
        #expect(PodcastFeedAddress.requestURL("http://feeds.example.org/show", ownHosts: own)?.scheme == "https")
    }

    @Test("the hosts of the own servers, also from entries without a scheme")
    func theHostsOfTheOwnServers() throws {
        #expect(KnownServers.host(of: "http://100.64.0.7:13378") == "100.64.0.7")
        #expect(KnownServers.host(of: "100.64.0.7:13378") == "100.64.0.7")
        #expect(KnownServers.host(of: "nas.local:4533") == "nas.local")
        #expect(KnownServers.host(of: "https://Audio.Example.com/abs/") == "audio.example.com")
        #expect(KnownServers.host(of: "https://name:secret@books.example") == "books.example")
        #expect(KnownServers.host(of: "") == nil)
        let defaults = try #require(UserDefaults(suiteName: "own-hosts-\(UUID().uuidString)"))
        KnownServers.remember("100.64.0.7:13378", service: .audiobookshelf, now: 1, defaults: defaults)
        KnownServers.remember("http://nas.local:4533", service: .subsonic, now: 2, defaults: defaults)
        #expect(KnownServers.hosts(defaults: defaults) == ["100.64.0.7", "nas.local"])
    }

    @Test("a configured server whose suggestion is removed stays own and keeps http")
    func aSetUpServerStaysOwnWithoutItsSuggestion() throws {
        let defaults = try #require(UserDefaults(suiteName: "own-hosts-\(UUID().uuidString)"))
        let entry = KnownServer(url: "http://100.64.0.7:13378", service: .audiobookshelf, lastSuccessAt: 1)
        KnownServers.remember(entry.url, service: entry.service, now: 1, defaults: defaults)
        KnownServers.forget(entry, defaults: defaults)
        #expect(KnownServers.hosts(defaults: defaults).isEmpty, "the suggestion is still in the register")
        let own = KnownServers.ownHosts(defaults: defaults, configured: ["http://100.64.0.7:13378", "nas.local:4533"])
        #expect(own == ["100.64.0.7", "nas.local"])
        let cover = try #require(URL(string: "http://100.64.0.7:13378/api/items/1/cover"))
        #expect(PodcastFeedAddress.upgraded(cover, ownHosts: own) == cover, "the set-up server's cover was raised")
    }

    /// Measured on a register of its own with twelve entries, so every call
    /// decodes a filled register and not the empty one of the test's host.
    @Test("Measurement: the own hosts per cover request, 200 calls in a row, with twelve entries in the register")
    func theOwnHostsCostPerRequest() throws {
        let defaults = try #require(UserDefaults(suiteName: "own-hosts-cost-\(UUID().uuidString)"))
        let services: [KnownServer.Service] = [.audiobookshelf, .subsonic, .jellyfin, .gpodder, .pinchflat, .maerSync]
        for index in 0..<12 {
            let address = index.isMultiple(of: 2) ? "http://server\(index).home.example:\(4000 + index)"
                                                  : "100.64.0.\(index):13378"
            KnownServers.remember(address, service: services[index % services.count], now: Double(index), defaults: defaults)
        }
        try #require(KnownServers.hosts(defaults: defaults).count == 12, "the register is not filled")
        let started = ContinuousClock.now
        var hosts = 0
        for _ in 0..<200 { hosts += KnownServers.ownHosts(defaults: defaults).count }
        let elapsed = ContinuousClock.now - started
        let micros = Double(elapsed.components.seconds) * 1e6 + Double(elapsed.components.attoseconds) / 1e12
        print(String(format: "COVERHOSTS calls=200 us_per_call=%.1f hosts=%d registered=12", micros / 200, hosts / 200))
        #expect(hosts / 200 >= 12, "the measured calls did not read the filled register")
        #expect(micros / 200 < 1000, "over a millisecond per cover request: a held image of the hosts belongs in")
    }

    @Test("an http address goes out as an https request")
    func cleartextIsRaised() {
        #expect(PodcastFeedAddress.requestURL("http://feeds.example.org/show", ownHosts: [])?.absoluteString
                == "https://feeds.example.org/show")
        #expect(PodcastFeedAddress.upgraded(URL(string: "http://feeds.example.org/show")!, ownHosts: [])
                .absoluteString == "https://feeds.example.org/show")
        // Case is not a licence to smuggle cleartext through.
        #expect(PodcastFeedAddress.requestURL("HTTP://Feeds.Example.org/Show", ownHosts: [])?.scheme == "https")
    }

    @Test("path, query and letter case stay untouched")
    func onlyTheSchemeChanges() {
        let raised = PodcastFeedAddress.requestURL("http://feeds.example.org/Show?token=AbC&x=1", ownHosts: [])
        // The address is an identity: lowercasing it would turn a token into a
        // different one. Only the scheme is this rule's business.
        #expect(raised?.absoluteString == "https://feeds.example.org/Show?token=AbC&x=1")
    }

    @Test("scheme-less input becomes https, https stays https")
    func defaultsAndPassThrough() {
        #expect(PodcastFeedAddress.requestURL("feeds.example.org/show")?.absoluteString
                == "https://feeds.example.org/show")
        #expect(PodcastFeedAddress.requestURL("https://feeds.example.org/show")?.absoluteString
                == "https://feeds.example.org/show")
        #expect(PodcastFeedAddress.requestURL("  https://feeds.example.org/show  ")?.absoluteString
                == "https://feeds.example.org/show")
        #expect(PodcastFeedAddress.requestURL("") == nil)
        #expect(PodcastFeedAddress.requestURL("   ") == nil)
    }

    @Test("a foreign scheme is not the concern of this rule")
    func foreignSchemesPassThrough() {
        // Not web transport at all. Raising it would invent an address.
        #expect(PodcastFeedAddress.requestURL("file:///tmp/feed.xml")?.scheme == "file")
        #expect(PodcastFeedAddress.upgraded(URL(string: "itpc://example.org/f")!).scheme == "itpc")
    }

    @Test("a host with a port is read like the same host without one")
    func aPortChangesNothingButThePort() {
        // A home server often answers on a port, over http; a public feed
        // can sit on one too. The port never decides the scheme.
        for host in ["nas.local", "192.168.1.20", "feeds.example.org"] {
            for own in [Set<String>(), [host]] {
                for raw in ["\(host)/feed", "http://\(host)/feed", "https://\(host)/feed"] {
                    let plain = PodcastFeedAddress.requestURL(raw, ownHosts: own)?.absoluteString
                    let ported = PodcastFeedAddress.requestURL(
                        raw.replacingOccurrences(of: host, with: "\(host):13378"), ownHosts: own)?.absoluteString
                    #expect(ported == plain?.replacingOccurrences(of: host, with: "\(host):13378"),
                            "\(raw), own: \(own.isEmpty ? "no" : "yes")")
                }
            }
        }
    }

    @Test("a real scheme stays what it is")
    func realSchemesStay() {
        #expect(PodcastFeedAddress.requestURL("itpc://x.org/f", ownHosts: [])?.absoluteString == "itpc://x.org/f")
        #expect(PodcastFeedAddress.requestURL("file:///tmp/f.xml", ownHosts: [])?.absoluteString == "file:///tmp/f.xml")
        #expect(PodcastFeedAddress.requestURL("feed:https://x.org/f", ownHosts: [])?.absoluteString
                == "feed:https://x.org/f")
        #expect(PodcastFeedAddress.requestURL("http://x.org/f", ownHosts: [])?.absoluteString == "https://x.org/f")
        #expect(PodcastFeedAddress.requestURL("x.org/f", ownHosts: [])?.absoluteString == "https://x.org/f")
    }

    @Test("an address that begins with a name and a password is read like one that begins with its host", arguments: [
        "anna:word@pods.example/feed.xml", "Anna:Word@pods.example/feed.xml", "anna:word@nas.local:13378/feed",
        "anna:word@nas.local:13378", "anna:word@pods.example/feed.xml?show=1",
    ])
    func aSignInBeforeTheHostIsNoScheme(raw: String) {
        #expect(PodcastFeedAddress.requestURL(raw, ownHosts: [])?.absoluteString == "https://" + raw)
    }

    @Test("an address of mail is none of a feed", arguments: ["mailto:anna@pods.example", "mailto:anna@pods.example?subject=feed"])
    func mailStaysMail(raw: String) {
        #expect(PodcastFeedAddress.requestURL(raw, ownHosts: [])?.absoluteString == raw)
    }

    @Test("the upgrade cannot create a subscription twin")
    func identityIsSchemeFree() {
        // The subscription identity strips the scheme, so raising the REQUEST
        // cannot split one subscription into two. Without this the fix would
        // have been a data bug in disguise.
        #expect(PodcastIdentity.normalizeFeedURL("http://feeds.example.org/show")
                == PodcastIdentity.normalizeFeedURL("https://feeds.example.org/show"))
    }
}
#endif
