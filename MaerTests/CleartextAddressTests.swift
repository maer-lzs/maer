// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A source reached over plain http across the open internet says so, and
/// a sign-in there asks first; inside a home network or a mesh both stay
/// silent.
struct CleartextAddressTests {
    typealias Reach = CleartextAddress.Reach

    /// Every row the rule is held to.
    static let table: [(String, Reach)] = [
        // Encrypted: https, and no scheme, which reads as https.
        ("https://music.example.com", .encrypted), ("music.example.com:4533", .encrypted),
        ("https://192.168.1.2", .encrypted), ("HTTPS://nas.local", .encrypted),
        // The private ranges, link-local, loopback.
        ("http://192.168.1.2:4533", .privateOrMesh), ("http://10.0.0.5", .privateOrMesh),
        ("http://172.20.1.1", .privateOrMesh), ("http://169.254.3.4", .privateOrMesh),
        ("http://127.0.0.1:13378", .privateOrMesh), ("http://localhost:8096", .privateOrMesh),
        ("http://[::1]:8096", .privateOrMesh), ("http://[fe80::1]", .privateOrMesh),
        ("HTTP://192.168.1.2", .privateOrMesh),
        // The mesh: 100.64.0.0/10 and Tailscale's names and IPv6 range.
        ("http://100.64.0.7:13378", .privateOrMesh), ("http://100.127.255.254", .privateOrMesh),
        ("http://box.tail1234.ts.net", .privateOrMesh), ("http://[fd7a:115c:a1e0::1]", .privateOrMesh),
        // Names that cannot resolve publicly.
        ("http://nas", .privateOrMesh), ("http://nas:4533", .privateOrMesh),
        ("http://nas.local", .privateOrMesh), ("http://nas.lan", .privateOrMesh),
        ("http://nas.home", .privateOrMesh), ("http://nas.localdomain", .privateOrMesh),
        ("http://nas.home.arpa", .privateOrMesh), ("http://nas.internal", .privateOrMesh),
        ("http://fritz.box", .privateOrMesh), ("http://nas.fritz.box:4533", .privateOrMesh),
        // Just outside the ranges, and real public endings.
        ("http://100.63.255.255", .public), ("http://100.128.0.1", .public),
        ("http://172.32.0.1", .public), ("http://8.8.8.8", .public),
        ("http://music.example.com", .public), ("http://home.example.com", .public),
        ("http://example.box", .public), ("http://nas.de", .public),
        ("http://notfritz.box", .public), ("http://lan.example.org", .public),
    ]

    @Test("the reach of an address: encrypted, inside a home network or a mesh, or public")
    func theReachOfAnAddress() {
        for (address, reach) in Self.table {
            #expect(CleartextAddress.reach(of: address) == reach, "\(address)")
        }
    }

    @Test("a sign-in asks first exactly at a public http address")
    func asksBeforeSignIn() {
        for (address, reach) in Self.table {
            #expect(CleartextAddress.asksBeforeSignIn(address) == (reach == .public), "\(address)")
        }
    }

    @Test("the private ranges are written once: the rule asks the local network's rule", .needsTheSources)
    func oneRangeRule() throws {
        let rule = try FetchAnswerTests.squeezedSource("Sources/Models/CleartextAddress.swift")
        #expect(rule.contains("LocalNetworkAccess.isLocal(host:"), "the rule does not ask the local network's rule")
        for range in ["192, 168", "(10, _)", "172, 16"] {
            #expect(!rule.contains(range), "the rule writes a private range of its own: \(range)")
        }
    }

    /// The files whose forms sign in to a source, and the source page that
    /// shows a stored address.
    static let signInForms = ["SetupView.swift", "SubsonicSourceView.swift", "JellyfinSourceView.swift",
                              "GPodderSettingsView.swift", "PodcastSourceView.swift"]
    static let hintPlaces = signInForms + ["ABSSourceView.swift"]

    @Test("every sign-in of a source asks the one question first, through one modifier", .needsTheSources)
    func everySignInAsksFirst() throws {
        let texts = ProjectFileIntegrityTests.sourceTexts(in: ["Sources"])
        let asking = texts.filter { SyncContractFenceTests.stripped($0.text).contains("CleartextAddress.asksBeforeSignIn(") }.map(\.name)
        #expect(Set(asking) == Set(Self.signInForms), "the forms that ask: \(asking.sorted())")
        let questions = texts.flatMap { file in
            Array(repeating: file.name, count: SyncContractFenceTests.stripped(file.text).components(separatedBy: ".cleartextSignInQuestion(").count - 1)
        }
        // Audiobookshelf asks before both of its ways, the password and single
        // sign-on; the one address field asks on commit for all five forms.
        #expect(questions.sorted() == (Self.signInForms + ["SetupView.swift", "CredentialFields.swift"]).sorted(),
                "the questions: \(questions.sorted())")
        let setup = try FetchAnswerTests.squeezedSource("Sources/Views/SetupView.swift")
        #expect(setup.contains("CleartextAddress.asksBeforeSignIn(viewModel.serverURLString)"),
                "the sign-in of Audiobookshelf does not ask about its own address")
    }

    @Test("every place that shows a source's address says the plain connection, by the one rule", .needsTheSources)
    func everyAddressSaysIt() throws {
        let texts = ProjectFileIntegrityTests.sourceTexts(in: ["Sources"])
        let saying = texts.filter { SyncContractFenceTests.stripped($0.text).contains("CleartextHint(address:") }.map(\.name)
        #expect(Set(saying) == Set(Self.hintPlaces), "the places: \(saying.sorted())")
    }

    @Test("Mär Sync says nothing and asks nothing: its session seals the sign-in and the data", .needsTheSources)
    func maerSyncStaysSilent() throws {
        let page = try String(contentsOf: SourceTree.root.appendingPathComponent("Sources/Views/MaerSyncSettingsView.swift"),
                              encoding: .utf8)
        let code = SyncContractFenceTests.stripped(page)
        #expect(!code.contains("CleartextHint(") && !code.contains("cleartextSignInQuestion("),
                "Mär Sync says a sentence that is false for it")
        #expect(page.contains("the session seals the sign-in and every document"), "the reason is not written at the place")
    }

    @Test("the decided sentences, in German as proposed", .needsTheSources)
    func theSentences() throws {
        let german = [
            "This connection is not encrypted. Your password and what you play can be read on the way.":
                "Diese Verbindung ist nicht verschlüsselt. Dein Passwort und was du hörst, können unterwegs mitgelesen werden.",
            "Sign in without encryption?": "Ohne Verschlüsselung anmelden?",
            "This server is reached over http, so your password is sent unencrypted.":
                "Dieser Server wird über http erreicht, dein Passwort wird also unverschlüsselt gesendet.",
            "Sign In Anyway": "Trotzdem anmelden",
        ]
        for (key, value) in german {
            #expect(try AnswerSentences.german(key) == value, "\(key)")
        }
    }
}
#endif
