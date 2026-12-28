// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Nothing goes to a public http address without the person's consent:
    /// the question stands before every sign-in, only the question gives the
    /// consent, and every way out asks for it.
    @Suite struct CleartextFenceTests {
        /// The forms that sign in to a source.
        static let forms = ["SetupView", "SubsonicSourceView", "JellyfinSourceView", "GPodderSettingsView", "PodcastSourceView"]
            .map { "Sources/Views/\($0).swift" }

        /// The addresses a file asks about, and the ones its questions name.
        static func addresses(in file: TreeFile) -> (asked: [String], questioned: [String]) {
            let code = file.squeezed
            let asked = code.matches(of: #/(?:CleartextAddress\.asksBeforeSignIn|CleartextConsent\.asksOnCommit)\(([\w.]+)\)/#)
            let questioned = code.matches(of: #/\.cleartextSignInQuestion\(isPresented: \$\w+, address: ([\w.]+)\)/#)
            return (asked.map { String($0.output.1) }, questioned.map { String($0.output.1) })
        }

        /// Audiobookshelf asks before each of its two ways, the password and
        /// single sign-on; the one address field asks on commit for every
        /// form. Mär Sync asks nothing: its session seals the sign-in.
        @Test("every sign-in of a source asks the one question first, about its own address")
        func everySignInAsksFirst() throws {
            let files = try Tree.shared.files(in: ["Sources/Views"])
            let setup = try files.at("Sources/Views/SetupView.swift")
            let sync = try files.at("Sources/Views/MaerSyncSettingsView.swift")
            let expected = Dictionary(uniqueKeysWithValues: Self.forms.map { ($0, $0 == setup.path ? 2 : 1) }
                + [("Sources/Views/CredentialFields.swift", 1)])
            Fence.wholeSet(files, offenders: [
                setup.replacing("CleartextAddress.asksBeforeSignIn(viewModel.serverURLString)", with: "false"),
                setup.replacing("address: viewModel.serverURLString) { connectWithSSO() }", with: "address: other) { connectWithSSO() }"),
                sync.appending("\n.cleartextSignInQuestion(isPresented: $asking, address: serverURL) { signIn() }"),
                TreeFile(path: "Sources/Views/X.swift", text: "guard CleartextAddress.asksBeforeSignIn(serverURL) else { return }"),
            ]) { files in
                var findings: [String] = []
                for file in files {
                    let (asked, questioned) = Self.addresses(in: file)
                    if asked.count != questioned.count || Set(asked) != Set(questioned) {
                        findings.append("\(file.path) asks about \(asked) and questions \(questioned)")
                    }
                    if questioned.count != expected[file.path] ?? 0 {
                        findings.append("\(file.path) questions \(questioned.count) times")
                    }
                }
                return findings
            }
        }

        @Test("every place that shows a source's address says the plain connection, and Mär Sync does not")
        func everyAddressSaysIt() throws {
            let files = try Tree.shared.files(in: ["Sources/Views"])
            let page = try files.at("Sources/Views/ABSSourceView.swift")
            Fence.wholeSet(files, offenders: [
                page.replacing("CleartextHint(address:", with: "Text(verbatim:"),
                try files.at("Sources/Views/MaerSyncSettingsView.swift").appending("\nCleartextHint(address: serverURL)"),
            ]) { files in
                let saying = Set(files.filter { $0.code.contains("CleartextHint(address:") }.map(\.path))
                return saying.symmetricDifference(Self.forms + [page.path]).map { "\($0): says it or not, against the list" }
            }
        }

        @Test("only the question gives the consent, and the steps of the update run in one place")
        func onlyTheQuestionGives() throws {
            Fence.wholeSet(try Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/X.swift", text: "CleartextConsent.give(address)"),
                TreeFile(path: "Sources/X.swift", text: "CleartextConsent.giveOrigin(address)"),
                TreeFile(path: "Sources/X.swift", text: "CleartextConsent.seedFromConfigured([])"),
                TreeFile(path: "Sources/X.swift", text: "CleartextConsent.seedSignedInServer(address)"),
            ]) { files in
                let giving = files.filter { $0.code.contains(#/CleartextConsent\.give(Origin)?\(/#) && $0.name != "CleartextHint.swift" }
                let seeding = files.filter { $0.code.contains(#/CleartextConsent\.seed(FromConfigured|SignedInServer)\(/#) }
                return giving.map { "\($0.path) gives the consent" }
                    + (seeding.count == 1 ? [] : ["the step runs in \(seeding.map(\.path))"])
            }
        }

        @Test("the private address ranges are written once")
        func thePrivateRangesAreWrittenOnce() throws {
            let files = try Tree.shared.sources().filter { $0.name != "LocalNetworkAccess.swift" }
            Fence.eachFile(files, offenders: ["case (192, 168): true", "case (10, _): true", "case (172, 16...31): true"].map {
                TreeFile(path: "Sources/X.swift", text: $0)
            }) { file in
                ["192, 168", "(10, _)", "172, 16"].filter(file.code.contains)
            }
        }

        /// The clients whose addresses carry the sign-in to the player and
        /// to the loader of the pictures.
        static let builders = ["APIClient", "SubsonicClient", "JellyfinClient"].map { "Sources/Networking/\($0).swift" }

        @Test("every address a client builds on its server's base asks for the consent")
        func everyAddressAsks() throws {
            func building(_ file: TreeFile) -> [SwiftFunctions.Function] {
                SwiftFunctions.all(in: file.code).filter {
                    $0.head.contains("-> URL?") && ($0.body.contains("baseURL") || $0.body.contains("base()"))
                }
            }
            let files = try Tree.shared.files(Self.builders)
            let count = files.reduce(0) { $0 + building($1).count }
            #expect(count >= 5, "the fence read too few addresses: \(count)")
            Fence.eachFile(files, offenders: [
                TreeFile(path: "Sources/X.swift", text: "func stream() -> URL? { baseURL.appending(path: token) }"),
            ]) { file in
                building(file).filter { !$0.body.contains("CleartextConsent.mayReach(") }.map(\.name)
            }
        }

        /// The code of the sources that sends, the sign-in of the form and
        /// the renewal of an access.
        static let doors = builders + ["Sources/Networking/GPodderClient.swift", "Sources/Networking/PinchflatClient.swift",
                                       "Sources/Networking/TokenRenewal.swift", "Sources/ViewModels/AuthViewModel.swift"]
        static let sending = ["HTTP.data(", "HTTP.SignInFlow(", "HTTP.upload(", "RequestRetryPolicy.fetch(", "URLSession("]

        @Test("every function of a source that sends asks for the consent in its own body")
        func everySendingFunctionAsks() throws {
            func senders(_ file: TreeFile) -> [SwiftFunctions.Function] {
                SwiftFunctions.all(in: file.code).filter { function in Self.sending.contains(where: function.body.contains) }
            }
            let files = try Tree.shared.files(Self.doors)
            let count = files.reduce(0) { $0 + senders($1).count }
            #expect(count >= 8, "the fence read too few doors: \(count)")
            Fence.eachFile(files, offenders: Self.sending.map {
                TreeFile(path: "Sources/X.swift", text: "func ask() async throws { try await \($0)request) }")
            }) { file in
                senders(file).filter { !$0.body.contains("CleartextConsent.mayReach(") }.map(\.name)
            }
        }

        /// The table holds the headers of every server, the servers without
        /// a consent among them; a way out reads the list without those.
        @Test("no way out reads the whole table of server headers")
        func noWayOutReadsTheWholeTable() throws {
            let store = try Tree.shared.file("Sources/Networking/ServerHeaders.swift")
            Fence.eachFile(try Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/X.swift", text: "let table = ServerHeaders.entries()"),
                store.replacing("guard let entries = outgoing() else { return }", with: "guard let entries = entries() else { return }"),
            ]) { file in
                guard file.path == store.path else {
                    return file.code.contains("ServerHeaders.entries(") ? ["reads the whole table"] : []
                }
                let readers = SwiftFunctions.all(in: file.code)
                    .filter { $0.body.contains("entries()") || $0.body.contains("entries(now:") }.map(\.name)
                return Set(readers).symmetricDifference(["outgoing", "stored"]).sorted()
            }
        }

        /// "Could not be followed: " stands before the second one in the list
        /// of the feeds not followed, the title of the podcast in the summary
        /// of an import.
        @Test("the question, the hint and the words about a feed led on without encryption stand in German as decided")
        func theSentences() throws {
            let german = [
                "This connection is not encrypted. Your password and what you play can be read on the way.":
                    "Diese Verbindung ist nicht verschlüsselt. Dein Passwort und was du hörst, können unterwegs mitgelesen werden.",
                "Sign in without encryption?": "Ohne Verschlüsselung anmelden?",
                "This server is reached over http, so your password is sent unencrypted.":
                    "Dieser Server wird über http erreicht, dein Passwort wird also unverschlüsselt gesendet.",
                "Sign In Anyway": "Trotzdem anmelden",
                "This podcast's server redirects to an address without encryption. Your sign-in details could be read there, so Mär loads no new episodes. The ones you have stay.":
                    "Der Server dieses Podcasts leitet auf eine Adresse ohne Verschlüsselung um. Deine Zugangsdaten könnten dort mitgelesen werden, darum lädt Mär keine neuen Folgen. Die vorhandenen bleiben.",
                "your sign-in details would be sent without encryption": "deine Zugangsdaten würden unverschlüsselt gesendet",
            ]
            let catalog = try Tree.shared.file("Sources/Localizable.xcstrings")
            try Fence.eachFile([catalog], offenders: [
                catalog.replacing("Trotzdem anmelden", with: "Weiter"),
            ]) { file in
                let values = try StringCatalog.values(of: file).filter { $0.language == "de" && $0.part.isEmpty }
                return german.filter { key, value in !values.contains { $0.key == key && $0.text == value } }.keys.sorted()
            }
        }
    }
}
