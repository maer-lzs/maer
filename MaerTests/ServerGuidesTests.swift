// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
import UIKit
@testable import Maer

/// The server guides are data with a contract: every address is https on
/// a project host, no guide twice, and every area that needs a server has
/// somewhere to send the person.
struct ServerGuidesTests {
    /// Every host a guide's address may point to. A positive list.
    nonisolated static let projectHosts: Set<String> = [
        "audiobookshelf.org", "www.audiobookshelf.org", "booksonic.org", "www.navidrome.org", "jellyfin.org",
        "github.com", "docs.funkwhale.audio", "dev.funkwhale.audio"
    ]

    @Test("Every server has docs and source code, both https on a project host")
    func everyAddressIsHTTPSOnAProjectHost() throws {
        for guide in ServerGuides.all {
            for url in [try #require(guide.docsURL, "\(guide.name) has no documentation"),
                        try #require(guide.repoURL, "\(guide.name) has no source code")] {
                #expect(url.scheme == "https", "\(guide.name): \(url)")
                #expect(Self.projectHosts.contains(url.host ?? ""), "\(guide.name) points off the project hosts: \(url.host ?? "-")")
            }
            // Compared without the fragment: `repo#readme` is the repo page.
            // Where the README is the whole documentation, that is said by name.
            let docsPage = guide.docs.split(separator: "#").first.map(String.init) ?? guide.docs
            let readmeIsTheDocs: Set<String> = ["https://github.com/kd2org/opodsync", "https://github.com/maer-lzs/maer-sync"]
            if !readmeIsTheDocs.contains(guide.repo) {
                #expect(docsPage != guide.repo, "\(guide.name): two links, not one twice")
            }
        }
    }

    @Test("Every page says what the server can do, what it needs and what to enter in Mär; Mär Sync is included")
    func everyPageSaysItsThreeThings() {
        for guide in ServerGuides.all {
            #expect(!guide.oneLiner.isEmpty && !guide.signIn.sentence.isEmpty, Comment(rawValue: guide.name))
            #expect(guide.signIn.sentence.hasPrefix("In Mär: "), Comment(rawValue: guide.name))
        }
        #expect(!ServerGuides.needs.isEmpty)
        let sync = ServerGuides.all.filter { $0.area == nil }
        #expect(sync.map(\.name) == ["Mär Sync"] && sync.first?.repo == "https://github.com/maer-lzs/maer-sync")
        #expect(Set(ServerGuides.all.map(\.signIn)) == Set(ServerGuide.SignIn.allCases), "no sign-in sentence without a server")
    }

    @Test("No entry twice per area, every server area has guides")
    func noDoublesAndEveryServerAreaIsCovered() {
        let ids = ServerGuides.all.map(\.id)
        #expect(Set(ids).count == ids.count)
        // An area that is empty without a server of one's own, as the map
        // answers it for a device with nothing connected.
        let facts = SourceMapFacts()
        for area in SourceMapArea.allCases where facts.state(of: area) == .needsServer {
            #expect(!ServerGuides.guides(for: area).isEmpty, "\(area) has no guide")
        }
        #expect(!ServerGuides.guides(for: .podcasts).isEmpty)
        #expect(ServerGuides.guides(for: .radio).isEmpty)
        #expect(ServerGuides.guides(for: .freeCatalogs).isEmpty)
    }

    @Test("The first-level list names every server once, the area page those of the area")
    func theListsNameEveryServer() {
        let first = ServerGuides.listed(in: nil)
        #expect(first.map(\.name) == ["Audiobookshelf", "Booksonic", "Navidrome", "Jellyfin", "gonic",
                                      "Airsonic Advanced", "Funkwhale", "oPodSync", "Pinchflat", "Mär Sync"])
        #expect(Set(first.map(\.name)) == Set(ServerGuides.all.map(\.name)), "no server is left out")
        #expect(ServerGuides.listed(in: .podcasts).map(\.name) == ["oPodSync", "Pinchflat", "Audiobookshelf"])
    }

    /// The guides stay once a server is connected, for when something changes
    /// later: the list asks the area alone, and the section, laid out with
    /// nothing connected and again with a server, stands the same on the
    /// first level and on an area's page.
    @Test("The guides stand in every state: on the first level and on the page of an area that has some, not where there are none", .ownStores)
    @MainActor
    func theGuidesStandInEveryState() throws {
        func height(_ area: SourceMapArea?) -> CGFloat {
            UIHostingController(rootView: VStack { ServerGuidesSection(area: area) })
                .sizeThatFits(in: CGSize(width: 340, height: CGFloat.greatestFiniteMagnitude)).height
        }
        #expect(height(nil) > 100, "the first level shows no guides")
        #expect(height(.podcasts) > 100, "the page of the podcasts shows no guides")
        #expect(height(nil) > height(.podcasts), "the first level does not name every server")
        #expect(height(.radio) < 1, "an area without a server of its own offers one")
        let first = height(nil), music = height(.music)
        #expect(music > 100, "the page of the music shows no guides")
        #expect(!AppStorageKeys.subsonicConfigured, "the precondition: nothing is connected yet")
        AppStorageKeys.subsonicServerURLValue = "https://music.example"
        AppStorageKeys.subsonicUsernameValue = "anna"
        AppStorageKeys.setSubsonicPassword("a-password")
        try #require(AppStorageKeys.subsonicConfigured, "the precondition: a server is connected")
        #expect(height(nil) == first && height(.music) == music, "the guides go once a server is connected")
    }

    @Test("No promotional tone: no entry says recommended or best")
    func noRanking() {
        #expect(ServerGuides.localizedKeys.count == 21, "the precondition: every guide text was read")
        for text in ServerGuides.localizedKeys {
            let line = text.lowercased()
            #expect(!line.contains("recommended") && !line.contains("best "), Comment(rawValue: text))
            // Installation is the projects' own guides' job: commands age
            // with each of their releases.
            #expect(!line.contains("docker") && !line.contains("install"), Comment(rawValue: text))
            #expect(!text.contains("\u{2014}") && !text.contains("\u{2013}"), Comment(rawValue: text))
        }
    }
}
#endif
