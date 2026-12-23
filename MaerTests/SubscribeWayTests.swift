// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Where a subscribe tap goes: to Audiobookshelf only while the person
/// subscribes there, and a private feed only with the switch for private
/// feeds. One way for every button and the add by address.
@MainActor
@Suite(.serialized)
struct SubscribeWayTests {
    private typealias Server = SubscriptionMirrorSeamTests.Server

    private static let server = "https://abs-way.example"
    private static let keys = [AppStorageKeys.absPodcastsEnabled, AppStorageKeys.podcastSubscribeToServer,
                               AppStorageKeys.absSignedInServer, AppStorageKeys.absPrivateFeedsServers]

    /// One tap with the app's own rule over the switches given.
    private func tap(_ feedURL: String, subscribesOnServer: Bool = true, privateFeeds: Bool = false) async -> (server: [String], here: [String]) {
        await Leftover.defaults([AppStorageKeys.absPodcastsEnabled: true,
                                 AppStorageKeys.podcastSubscribeToServer: subscribesOnServer,
                                 AppStorageKeys.absSignedInServer: Self.server], keeping: Self.keys) {
            AppStorageKeys.setAbsPrivateFeeds(privateFeeds, server: Self.server)
            let server = Server()
            var here: [String] = []
            _ = await SubscribeTap.subscribe(feedURL, server: server, read: {}, here: { here.append($0); return .subscribed })
            return (server.created, here)
        }
    }

    @Test("a feed with access in its address stays here while the switch for private feeds is off",
          arguments: ["https://paid.example/feed.xml?token=abc123", "https://paid.example/private/1234.rss",
                      "https://user:secret@paid.example/feed.xml"])
    func aPrivateFeedStaysHere(feed: String) async {
        let went = await tap(feed)
        #expect(went.server.isEmpty, "the key of a private feed went to the server")
        #expect(went.here == [feed], "the feed was not subscribed here")
    }

    @Test("with the switch a feed with its key in the address goes to the server, one with a login never")
    func theSwitchForPrivateFeeds() async {
        let address = "https://paid.example/feed.xml?token=abc123"
        #expect(await tap(address, privateFeeds: true).server == [address])
        let login = "https://user:secret@paid.example/feed.xml"
        let went = await tap(login, privateFeeds: true)
        #expect(went.server.isEmpty && went.here == [login], "a login went to the server")
    }

    @Test("with subscribing on the server off every feed stays here; with it on a free feed goes there")
    func theSwitchForTheServer() async {
        let free = "https://free-\(UUID().uuidString.lowercased()).example/feed.xml"
        let off = await tap(free, subscribesOnServer: false, privateFeeds: true)
        #expect(off.server.isEmpty && off.here == [free], "off, and the show was created on the server")
        #expect(await tap(free).server == [free], "on, and the show was not created on the server")
    }

    @Test("a server without podcasts gets nothing")
    func noPodcastsNoServer() async {
        let server = Server()
        server.hasPodcasts = false
        let done = await SubscribeTap.subscribe("https://free.example/feed.xml", server: server, read: {},
                                                goesToServer: { _ in true }, here: { _ in .subscribed })
        #expect(server.created.isEmpty && !done.onServer && done.tap == .subscribed)
    }

    @Test("Fence: a show is created on Audiobookshelf only by the one way of a tap and by the mirror", .needsTheSources)
    func noSecondWay() throws {
        var callers: Set<String> = []
        for (file, text) in ProjectFileIntegrityTests.sourceTexts() {
            let calls = SyncContractFenceTests.stripped(text).replacingOccurrences(of: "func subscribeOnServer(", with: "")
            if calls.contains("subscribeOnServer(") { callers.insert(file) }
        }
        #expect(callers == ["SubscribeTap.swift", "PodcastSubscriptionSync.swift"], "a way of its own: \(callers.sorted())")
    }

    @Test("a tap whose account at Audiobookshelf changes while the server is read creates nothing at the next one and follows nothing here; without a change it goes",
          .ownStores, arguments: [true, false])
    func aTapStaysWithItsAccount(changes: Bool) async {
        AbsSignIn.hold()
        let server = Server()
        var here: [String] = []
        let done = await SubscribeTap.subscribe("https://free.example/feed.xml", server: server, read: { if changes { AbsSignIn.replace() } },
                                                goesToServer: { _ in true }, here: { here.append($0); return .subscribed })
        #expect(server.created.count == (changes ? 0 : 1), "the show was created for the next account")
        #expect(here.isEmpty)
        if changes { #expect(done.tap == .failed(sentence: ErrorSentence.of(SignInLeft()))) }
    }
}
#endif
