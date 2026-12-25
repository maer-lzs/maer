// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The sign-in of a Subsonic server: what the form hands to the rules,
    /// what the start moves before the first client, and that no secret
    /// reaches a log line or a password field.
    @Suite struct SubsonicFormFenceTests {
        static let decisions: [OneDecision] = [
            // The key goes the way of the password at a switch of server.
            OneDecision("SubsonicProvider.apiKeyAfterAddress(", in: "Sources/Providers/SubsonicProvider.swift",
                        askedIn: ["Sources/Views/SubsonicSourceView.swift": ["SubsonicProvider.apiKeyAfterAddress(address, user: newUser, typed: apiKey, isTyped: apiKeyTyped)"]]),
        ]

        @Test("the key's rules are asked where they belong and nowhere else", arguments: decisions.indices)
        func theDecisions(_ index: Int) throws {
            try Fence.decision(Self.decisions[index], in: Tree.shared.sources())
        }

        // STOCK WITHOUT SINGLE REASONS: each form stands where the sign-in is
        // built, kept or moved; the comments name the promise.
        static let places: [String: [String: Int]] = [
            // Nothing but the client keeps the way a server signs in.
            "persistSignIn(": ["Sources/Networking/SubsonicClient.swift": 2],
            // The form keeps an address in one place, after its rules
            // (`storeAddress`); the seed of the interface tests is the other.
            "AppStorageKeys.subsonicServerURLValue =": ["Sources/Views/SubsonicSourceView.swift": 1, "Sources/UITestSeed.swift": 1],
            "let stored = Self.storeAddress(serverURL: field, username: username, password: password.text, passwordTyped: password.isTyped, apiKey: apiKey.text, apiKeyTyped: apiKey.isTyped)": ["Sources/Views/SubsonicSourceView.swift": 1],
            // One line below the fields says what the key does here.
            "if let note = Self.keyNote(address: serverURL, keyFilled: !apiKey.text.isEmpty) { Section { Text(Self.sentence(of: note))": ["Sources/Views/SubsonicSourceView.swift": 1],
            // One secret field at a time: with two, the system lays its
            // password panel over the first instead of the keyboard.
            "if signInChoice == .password { CredentialField.secret(\"Password\", text: $password.typing, id: \"subsonic-password\") } else { CredentialField.secret(\"API key\", text: $apiKey.typing, id: \"subsonic-api-key\", kind: .key) }": ["Sources/Views/SubsonicSourceView.swift": 1],
            // A page that empties a secret field says why, and hands on
            // whether the person typed what stands in it.
            "Text(SecretField.leftSentence)": ["Sources/Views/SubsonicSourceView.swift": 1, "Sources/Views/JellyfinSourceView.swift": 1, "Sources/Views/GPodderSettingsView.swift": 1],
            "Self.keep(serverURL: serverURL, username: username, password: password.text, passwordTyped: password.isTyped)": ["Sources/Views/JellyfinSourceView.swift": 1, "Sources/Views/GPodderSettingsView.swift": 1],
            // Both moves run before anything else of a start outside a
            // test build, so before the first client reads what they move.
            "#endif SubsonicKeyMove.run() SubsonicApiKeyMove.run()": ["Sources/MaerApp.swift": 1],
            // The line of a move names the two keys, hashed, never a value.
            "Logger.music.notice(\"SUBSONIC key moved \\(move.from, privacy: .private(mask: .hash)) to \\(move.to, privacy: .private(mask: .hash))\")": ["Sources/Models/SubsonicKeyMove.swift": 1],
        ]

        @Test("the form and the start hand on what the sign-in needs", arguments: places.keys.sorted())
        func thePlaces(_ form: String) throws { try Fence.places(of: form, are: Self.places[form] ?? [:]) }

        @Test("every secret field titled key, token or secret is of the kind key")
        func everyKeyFieldIsOfTheKindKey() throws {
            let offender = TreeFile(path: "Sources/Views/X.swift", text: "CredentialField.secret(\"API key\", text: $key,\n    id: \"x\")")
            try Fence.wholeSet(Tree.shared.sources(), offenders: [offender]) { files in
                var read = 0
                var findings: [String] = []
                for file in files {
                    for call in file.squeezed.matches(of: /CredentialField\.secret\("([^"]*)"[^)]*\)/) {
                        read += 1
                        let title = call.1.lowercased()
                        guard ["key", "token", "secret"].contains(where: title.contains) else { continue }
                        if !call.0.contains("kind: .key") { findings.append("\(file.path): \(call.1) is typed as a password") }
                    }
                }
                return read == 0 ? ["no secret field is found"] : findings
            }
        }

        @Test("the move of the keys writes one log line, the one that names keys alone")
        func theMoveWritesOneLine() throws {
            let move = try Tree.shared.file("Sources/Models/SubsonicKeyMove.swift")
            try Fence.eachFile([move], offenders: [move.appending("Logger.music.notice(\"\\(kept)\")")]) { file in
                let count = file.count(of: "Logger.")
                return count == 1 ? [] : ["\(count) log lines, not 1"]
            }
        }

        /// Words that name a credential or the builder of an address that
        /// carries one.
        static let credentialWords = ["password", "apikey", "secret", "token", "salt", "requesturl", "queryitems"]

        /// The interpolated expressions of the log lines of a text.
        static func loggedExpressions(in text: String) -> [String] {
            var found: [String] = []
            for line in text.split(separator: "\n") where line.contains("Logger.")
                && !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                var rest = Substring(line)
                while let open = rest.range(of: "\\(") {
                    let tail = rest[open.upperBound...]
                    var depth = 1
                    var end = tail.endIndex
                    for index in tail.indices {
                        if tail[index] == "(" { depth += 1 }
                        if tail[index] == ")" { depth -= 1 }
                        if depth == 0 { end = index; break }
                    }
                    found.append(String(tail[..<end]))
                    rest = tail[end...]
                }
            }
            return found
        }

        @Test("no log line of the Subsonic sign-in names a credential")
        func noLogLineNamesACredential() throws {
            let files = try Tree.shared.sources().filter { $0.name.hasPrefix("Subsonic") }
            let offenders = [#"Logger.music.notice("x \(password, privacy: .public)")"#, #"Logger.music.notice("u \(requestURL("ping")?.query ?? "")")"#]
                .map { TreeFile(path: "Sources/Networking/SubsonicX.swift", text: $0) }
            try Fence.eachFile(files, offenders: offenders) { file in
                Self.loggedExpressions(in: file.text).filter { logged in
                    Self.credentialWords.contains { logged.lowercased().contains($0) }
                }.map { "a log line names \($0)" }
            }
        }
    }
}
