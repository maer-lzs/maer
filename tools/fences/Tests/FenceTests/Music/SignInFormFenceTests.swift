// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The address field of every source's form asks before a public plain
    /// address, and what the forms say about the key stands in the catalog.
    @Suite struct SignInFormFenceTests {
        /// The forms whose address never asks on commit, by the title of the
        /// field: Mär Sync takes https alone, and a feed is no sign-in server.
        static let exceptions = ["Sources/Views/MaerSyncSettingsView.swift": "\"Server URL\"",
                                 "Sources/Views/PodcastSourceView.swift": "\"Feed URL\""]

        /// The arguments of every call of `name` in a squeezed text.
        static func calls(of name: String, in text: String) -> [String] {
            text.components(separatedBy: name).dropFirst().map { rest in
                var depth = 1
                return String(rest.prefix { character in
                    if character == "(" { depth += 1 } else if character == ")" { depth -= 1 }
                    return depth > 0
                })
            }
        }

        @Test("every address field of a source asks on commit; Mär Sync and a feed's address do not")
        func everyAddressFieldAsks() throws {
            let silent = TreeFile(path: "Sources/Views/X.swift", text: "CredentialField.serverURL(\"Server URL\", text: $url, id: \"x\")")
            let sync = TreeFile(path: "Sources/Views/MaerSyncSettingsView.swift",
                                text: "CredentialField.serverURL(\"Server URL\", text: $url,\n    asksBeforeCleartext: true)")
            try Fence.wholeSet(Tree.shared.files(in: ["Sources/Views"]), offenders: [silent, sync]) { files in
                let fields = files.flatMap { file in Self.calls(of: "CredentialField.serverURL(", in: file.squeezed).map { (file.path, $0) } }
                return (fields.isEmpty ? ["no form has the one address field"] : []) + fields.compactMap { path, call -> String? in
                    let title = String(call.prefix { $0 != "," })
                    let asks = call.contains("asksBeforeCleartext: true")
                    let shouldAsk = Self.exceptions[path] != title
                    return asks == shouldAsk ? nil : "\(path): the field \(title) \(asks ? "asks" : "does not ask") on commit"
                }
            }
        }

        /// The blocks behind `.alert(` in a text: its call and the closures
        /// that follow it, up to the next modifier.
        static func alerts(in text: String) -> [String] {
            text.components(separatedBy: ".alert(").dropFirst().map { rest in
                var depth = 1
                var end = rest.startIndex
                while end < rest.endIndex {
                    if "({".contains(rest[end]) { depth += 1 }
                    if ")}".contains(rest[end]) { depth -= 1 }
                    end = rest.index(after: end)
                    if depth == 0, rest[end...].prefix(24).firstMatch(of: /^ ?(?:\w+: )?\{/) == nil { break }
                }
                return String(rest[..<end])
            }
        }

        @Test("a password is typed on a page, never in an alert, which cuts its fields off at the large text sizes")
        func noAlertAsksForAPassword() throws {
            try Fence.eachFile(Tree.shared.files(in: ["Sources/Views"]), offenders: [
                TreeFile(path: "Sources/Views/X.swift", text: ".alert(\"Sign in\", isPresented: $asks) {\n    SecureField(\"Password\", text: $password)\n}"),
                TreeFile(path: "Sources/Views/X.swift", text: ".alert(\"a\", isPresented: $a) { Button(\"OK\") {} } message: { Text(\"b\") }\n.alert(\"c\", isPresented: $c, presenting: d) { d in\n    CredentialField.secret(\"Password\", text: $password)\n}"),
            ]) { file in
                Self.alerts(in: file.squeezed).filter { $0.contains("SecureField(") || $0.contains("CredentialField.secret(") }
                    .map { _ in "an alert asks for a password" }
            }
            #expect(Self.alerts(in: ".alert(\"a\", isPresented: $a) { Button(\"OK\") {} } message: { Text(\"b\") } .sheet(item: $b) { SecureField(\"c\", text: $c) }")
                .allSatisfy { !$0.contains("SecureField(") }, "a page behind the alert counts as its part")
        }

        static let german = [
            "Signed in with the API key. The password is not sent.":
                "Angemeldet mit dem API-Schlüssel. Das Passwort wird nicht gesendet.",
            "This server does not offer sign-in with an API key. Mär signs in with the password.":
                "Dieser Server bietet die Anmeldung mit einem API-Schlüssel nicht an. Mär meldet sich mit dem Passwort an.",
            "This server is reached without encryption. Please confirm it briefly in the settings.":
                "Dieser Server wird unverschlüsselt erreicht. Bestätige das bitte kurz in den Einstellungen.",
        ]

        @Test("the sentences about the key and the plain address stand in the catalog with their German")
        func theSentencesAreTranslated() throws {
            let empty = TreeFile(path: "Sources/Localizable.xcstrings", text: #"{"strings": {"K": {}}}"#)
            try Fence.eachFile([Tree.shared.file("Sources/Localizable.xcstrings")], offenders: [empty]) { file in
                let values = try StringCatalog.values(of: file).filter { $0.language == "de" }
                return Self.german.filter { pair in !values.contains { $0.key == pair.key && $0.text == pair.value } }
                    .map { "no German: \($0.key)" }
            }
        }

        @Test("no text of the app names a server for the key sign-in that was not measured")
        func onlyMeasuredServersAreNamed() throws {
            let offender = TreeFile(path: "Sources/Views/X.swift", text: "Text(\"Navidrome and Nextcloud Music offer it.\")")
            let files = try Tree.shared.sources() + [Tree.shared.file("Sources/Localizable.xcstrings")]
            Fence.eachFile(files, offenders: [offender]) { file in
                file.text.contains("Nextcloud Music offer it") ? ["Nextcloud Music is named as offering the key sign-in"] : []
            }
        }
    }
}
