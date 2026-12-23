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

/// The areas list must be COMPLETE. Free music steered a visible
/// surface for months while its switch existed only under network services
/// (a different question: privacy per service, not presence of an area), so
/// the list looked complete and was not. A source-scan fence instead of a
/// house rule: every `FreeCatalog.Area` has to appear in the areas section,
/// and the section may not carry a switch the enumeration does not know.
struct SourceMapAreasTests {

    private func sourceText(_ relative: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
    }

    /// The three places that show the card: setup, settings
    /// and the next steps after setup.
    static let doors = ["Sources/Views/SetupView.swift",
                        "Sources/Views/SettingsView.swift",
                        "Sources/Views/NextStepsView.swift"]

    /// MOVED with the two-questions rebuild: the area switches live
    /// as ROWS on the rows page. The completeness statement still
    /// holds (Free music steered a surface for months without a switch
    /// in the list) and now holds the area enumeration against the
    /// rows enumeration: every catalog area has its switchable
    /// row.
    @Test("every catalog area resolves to a toggleable row")
    func everyAreaHasItsRow() throws {
        for area in FreeCatalog.Area.allCases {
            let row = AppRows.row(key: area.rowKey)
            #expect(row != nil,
                    "area \(area.rawValue) has no row in the rows enumeration")
            #expect(row?.toggleable == true,
                    "area \(area.rawValue) has a row without a switch")
        }
    }

    /// The tick means "available", not "has a server": radio, the free
    /// catalogs and podcasts without a sync server are ready the moment
    /// the app starts. Only an area that still needs a server stays empty.
    /// At an accessibility size the card had no room: the tick took width,
    /// and "example.invalid" broke as "example.in-valid". The host may break
    /// after a dot, and the tick stays out where the line says it.
    @Test("a host breaks after a dot instead of with a hyphen, and at accessibility sizes no tick stands")
    @MainActor
    func theHostBreaksAtADot() {
        #expect(SourceMapCard.breakableHost("example.invalid") == "example.\u{200B}invalid")
        #expect(SourceMapCard.breakableHost("abs.home.example.net") == "abs.\u{200B}home.\u{200B}example.\u{200B}net")
        #expect(SourceMapCard.showsTick(connected: true, accessibilitySize: false))
        #expect(!SourceMapCard.showsTick(connected: true, accessibilitySize: true))
        #expect(!SourceMapCard.showsTick(connected: false, accessibilitySize: false))
        // The lines of the areas name the host with its breaks. That both
        // kinds of row ask the two rules is held by `SurfacePlaceFenceTests`.
        var facts = SourceMapFacts()
        facts.absConnected = true
        facts.absServer = "https://abs.example.net"
        facts.gpodderConfigured = true
        facts.gpodderEnabled = true
        facts.gpodderServer = "https://gpodder.example.net"
        let broken = "abs.\u{200B}example.\u{200B}net", synced = "gpodder.\u{200B}example.\u{200B}net"
        func said(_ area: SourceMapArea) -> String {
            // In the language the app runs in, as `String(localized:)` answers.
            var values = EnvironmentValues()
            values.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
            return SourceMapCard.stateLine(area, facts: facts)._resolveText(in: values)
        }
        #expect(said(.audiobooks) == String(localized: "Connected to \(broken)"))
        #expect(said(.podcasts) == String(localized: "No account needed · synced with \(synced)"))
    }

    @Test("Ready is ticked; only an area that needs a server stays without a tick")
    func readyAreasAreTicked() {
        let none = SourceMapFacts()
        #expect(SourceMapCard.isConnected(.radio, facts: none))
        #expect(SourceMapCard.isConnected(.freeCatalogs, facts: none))
        #expect(SourceMapCard.isConnected(.podcasts, facts: none))
        #expect(!SourceMapCard.isConnected(.audiobooks, facts: none))
        #expect(!SourceMapCard.isConnected(.music, facts: none))
        var abs = SourceMapFacts()
        abs.absConnected = true
        abs.absServer = "https://abs.example.net"
        #expect(SourceMapCard.isConnected(.audiobooks, facts: abs))
    }

    /// The line under a row's title stands at the title's edge at every
    /// size, where the separator starts (seen at AX3: it ran under the
    /// symbol, and at the usual size too): it is part of the label's title.
    /// A line longer than the title makes the row as wide as a label whose
    /// title it is: under the symbol, the row would be narrower. That both
    /// kinds of row on the card go through the one row label is held by
    /// `SurfacePlaceFenceTests`.
    @Test("a card row's subline stands at the title edge at every size", arguments: [DynamicTypeSize.large, .accessibility3])
    @MainActor
    func theLineKeepsTheTitleEdge(size: DynamicTypeSize) throws {
        let sentence = "No account needed, stations worldwide"
        func measured(_ view: some View) -> CGSize {
            UIHostingController(rootView: view.environment(\.dynamicTypeSize, size))
                .sizeThatFits(in: CGSize(width: 4000, height: 4000))
        }
        let row = measured(SourceMapRowLabel(title: "Radio", symbol: "radio", line: Text(verbatim: sentence)))
        let label = measured(Label { Text(verbatim: sentence).font(.caption) } icon: { Image(systemName: "radio") })
        let bare = measured(Text(verbatim: sentence).font(.caption))
        try #require(label.width > bare.width + 4, "the precondition: the symbol takes a width of its own")
        #expect(abs(row.width - label.width) < 1, "the line does not start at the title's edge: \(row.width) against \(label.width)")
        #expect(row.height > label.height + 4, "the line does not stand under the title")
    }

    /// Mär Sync is no media area, but it stands on the card: otherwise
    /// the way the data travels between the devices is missing there.
    /// The row says every state of the one rule, and only the carrying one
    /// gets the tick.
    @Test("The Mär Sync row says every state, only the carrying one is ticked")
    func syncLineTable() {
        // The test host runs in the simulator's language: the translated
        // sentence is expected, as in the other witnesses of the catalog.
        let host = "sync.example.net"
        let erwartet: [(MaerSyncStanding, String, Bool)] = [
            (.carrying, String(localized: "Connected to \(host)"), true),
            (.notInUse, String(localized: "Not set up · tap to set up"), false),
            (.tokenRefused, String(localized: "Sign-in refused · tap to fix"), false),
            (.serviceOlder, String(localized: "The service is older than this app"), false),
            (.switchedOff, String(localized: "Syncing between devices is off"), false),
        ]
        var saetze: Set<String> = []
        for (standing, text, connected) in erwartet {
            let line = SourceMapSyncLine.of(standing, host: host)
            #expect(line.text == text, "\(standing): \(line.text)")
            #expect(line.connected == connected, "\(standing)")
            saetze.insert(line.text)
        }
        // Seven states, seven different sentences: none speaks for
        // another.
        #expect(saetze.count == erwartet.count)
        #expect(SourceMapSyncLine.of(.carrying, host: host).text.contains(host))
        #expect(SourceMapSyncLine.of(.carrying, host: nil).text.contains("Mär Sync"))
        #expect(SourceMapFacts().syncStanding == .notInUse)
    }

    /// The card's facts carry what the one reader of the standing says, and
    /// that one reads the stored access: an address without a token is none,
    /// and an access that does not read yet counts as signed in. That the
    /// card and the service's page ask these readers, and that the row leads
    /// to the page, is held by `SurfaceRuleCallersFenceTests` and
    /// `SurfacePlaceFenceTests`.
    @Test("The Mär Sync row's state is that of the stored access", .ownStores)
    @MainActor
    func syncRowWiring() throws {
        let own = try #require(OwnStores.current)
        #expect(!MaerSyncAccess.read().servesFamilies)
        AppStorageKeys.store.set("https://sync.example.net", forKey: AppStorageKeys.maerSyncURL)
        #expect(MaerSyncStandingReader.current().host == nil, "an address alone is named as the service")
        KeychainStore.save("a-token", forKey: KeychainKey.maerSyncToken)
        #expect(MaerSyncStandingReader.current().host == "sync.example.net")
        #expect(SourceMapFacts.current.syncHost == "sync.example.net")
        #expect(SourceMapFacts.current.syncStanding == MaerSyncStandingReader.current().standing)
        own.keychain.lock()
        #expect(MaerSyncAccess.read().servesFamilies, "a token that does not read yet reads as signed out")
    }

    private final class Reads {
        var count = 0
    }

    /// The card reads its facts at every draw and is drawn again when the
    /// sources change: a sign-in on the page it led to shows at once, not at
    /// the next start. That it reads anew when it comes back into view needs
    /// a journey; that its three hosts hand it a reader and no stand is held
    /// by `SourceMapFenceTests` in `tools/fences`.
    @Test("the sources card reads its state again when the sources change, not once")
    @MainActor
    func theCardReadsItsStandEachTime() async {
        let reads = Reads()
        let card = SourceMapCard(facts: { reads.count += 1; return SourceMapFacts() }) { _ in AnyView(EmptyView()) }
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 800)
        window.rootViewController = UIHostingController(rootView: NavigationStack { Form { card } })
        window.isHidden = false
        defer { window.isHidden = true }
        // Standing still: two looks in a row with no read between them.
        var last = -1
        await eventually("the card is drawn and rests") {
            window.layoutIfNeeded()
            defer { last = reads.count }
            return reads.count > 0 && reads.count == last
        }
        let before = reads.count
        AppSession.shared.notifySourcesChanged()
        await eventually("a change of the sources reads the state again") {
            window.layoutIfNeeded()
            return reads.count > before
        }
    }
}
#endif
