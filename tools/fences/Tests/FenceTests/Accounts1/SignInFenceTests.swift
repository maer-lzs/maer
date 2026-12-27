// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The clients of Audiobookshelf and the forms that sign in.
    @Suite struct SignInFenceTests {
        /// A client made elsewhere would carry a token past the switch of
        /// the server.
        @Test("a client of Audiobookshelf is made in one place, and the shared one signs nobody in")
        func theSignInNeverRunsOnTheSharedClient() throws {
            let model = try Tree.shared.file("Sources/ViewModels/AuthViewModel.swift")
            Fence.wholeSet(try Tree.shared.shipped(), offenders: [
                TreeFile(path: "Sources/X.swift", text: "let client = APIClient(baseURL: url, token: nil)"),
                model.appending("\nlet tokens = try await self.apiClient.login(username: user, password: password)"),
            ]) { files in
                let makers = files.flatMap { file in
                    Array(repeating: file.path, count: file.squeezed.components(separatedBy: "APIClient(baseURL:").count - 1)
                }
                // Simple boundaries: the default ones see none behind the dot of `self.`.
                let shared = #/\bapiClient\.login\(/#.wordBoundaryKind(.simple)
                let signing = files.filter { $0.squeezed.contains(shared) }.map { "\($0.path) signs in on the shared client" }
                return signing + (makers == [model.path] ? [] : ["made in \(makers)"])
            }
        }

        /// Who lets a sign-in follow a redirect. Every other one follows none,
        /// or its credential goes where the answer points.
        static let followers: [String: (count: Int, reason: String)] = [
            "APIClient.swift": (1, "the password typed in, for a server that moved; the guard keeps it on the host"),
        ]

        @Test("a sign-in follows no redirect, but the one with its reason")
        func aSignInFollowsNoRedirect() throws {
            let follows = Pattern(#"followsRedirects: (?:true|Bool = true)"#)
            let renewal = try Tree.shared.file("Sources/Networking/TokenRenewal.swift")
            let http = try Tree.shared.file("Sources/Networking/HTTP.swift")
            Fence.stock(try Tree.shared.shipped(), Self.followers.mapValues(\.count), offenders: [
                renewal.replacing("SignInFlow(followsRedirects: false)", with: "SignInFlow(followsRedirects: true)"),
                http.replacing("init(followsRedirects: Bool = false)", with: "init(followsRedirects: Bool = true)"),
            ]) { follows.count(in: $0.squeezed) }
        }

        /// The index bound to a task belongs to a test: in the app the books
        /// go to the index of the process.
        @Test("no source of the app binds the task's index of the search")
        func noSourceBindsTheTaskIndex() throws {
            Fence.eachFile(try Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/X.swift", text: "SpotlightIndex.$taskIndex.withValue(index) { run() }"),
            ]) { file in
                file.code.contains("$taskIndex") ? ["binds the task's index"] : []
            }
        }

        /// The feed's own address field is no server of a sign-in.
        static func serverFields(in code: String) -> Int {
            code.components(separatedBy: "CredentialField.serverURL(").count
                - code.components(separatedBy: "CredentialField.serverURL(\"Feed URL\"").count
        }

        @Test("every sheet with a server's address carries the section of its headers once")
        func everyServerSheetCarriesTheSection() throws {
            let files = try Tree.shared.shipped()
            let sheets = files.filter { Self.serverFields(in: $0.code) > 0 }
            #expect(sheets.count >= 6, "the fence read too few sheets: \(sheets.map(\.path))")
            Fence.eachFile(files, offenders: [
                TreeFile(path: "Sources/Views/X.swift", text: #"CredentialField.serverURL("Server URL", text: $url)"#),
                TreeFile(path: "Sources/Views/X.swift", text: #"CredentialField.serverURL("Feed URL", text: $url) CustomHeadersSection(address: url)"#),
            ]) { file in
                let fields = Self.serverFields(in: file.code)
                let sections = file.code.components(separatedBy: "CustomHeadersSection(address:").count - 1
                return sections == min(fields, 1) ? [] : ["\(fields) server fields, \(sections) sections"]
            }
        }

        /// A sheet is found by its section of headers, so a new one is asked
        /// too.
        @Test("every sheet with headers signs in with the rows on its screen and ends the attempt")
        func everySheetSignsInWithItsRows() throws {
            let files = try Tree.shared.shipped()
            let setup = try files.at("Sources/Views/SetupView.swift")
            Fence.eachFile(files, offenders: [
                TreeFile(path: "Sources/Views/X.swift", text: "CustomHeadersSection(address: url, draft: $headers); Button { signIn() }"),
                setup.replacing("headers.trying(at: ", with: "attempt(at: "),
                setup.replacing("ServerHeaders.finishAttempt(signedIn: ", with: "finish("),
                setup.replacing("draft: $headers)", with: "draft: .constant(rows))"),
            ]) { file in
                guard file.code.contains("CustomHeadersSection(address:") else { return [] }
                return ["draft: $headers)", "headers.trying(at: ", "ServerHeaders.finishAttempt(signedIn: "]
                    .filter { !file.code.contains($0) }.map { "a sheet with headers without `\($0)`" }
            }
        }

        /// Where the check of a connection asks whether a guard stands in
        /// front of the server, and the forms that check through the one test.
        static let guarded: Set = ["Sources/ViewModels/AuthViewModel.swift", "Sources/ViewModels/SourceConnectionTest.swift",
                                   "Sources/ViewModels/PinchflatConnect.swift", "Sources/Views/MaerSyncSettingsView.swift"]
        static let tested: Set = ["SubsonicSourceView", "JellyfinSourceView", "GPodderSettingsView"].reduce(into: Set<String>()) {
            $0.insert("Sources/Views/\($1).swift")
        }

        @Test("every check of a connection asks for a guard in front of the server")
        func everyCheckAsksTheGuard() throws {
            let files = try Tree.shared.shipped()
            Fence.wholeSet(files, offenders: [
                try files.at("Sources/ViewModels/SourceConnectionTest.swift").replacing("AccessGuard.sentence(after:", with: "plain("),
                try files.at("Sources/Views/JellyfinSourceView.swift").replacing("SourceConnectionTest.run(", with: "ask("),
            ]) { files in
                let asking = Set(files.filter { $0.code.contains("AccessGuard.sentence(after:") }.map(\.path))
                let testing = Set(files.filter { $0.code.contains("SourceConnectionTest.run(") }.map(\.path))
                return asking.symmetricDifference(Self.guarded).map { "\($0): asks the guard or not, against the list" }
                    + testing.symmetricDifference(Self.tested).map { "\($0): checks through the one test or not, against the list" }
            }
        }

        /// What a form asks of the stored secret and of the sentence of one
        /// the keychain did not take goes through `FormSecret`.
        @Test("no form of Subsonic, Jellyfin or gPodder reads its stored secret or the keychain's sentence itself")
        func theFormsAskTheOnePlace() throws {
            Fence.eachFile(try Tree.shared.files(Self.tested.sorted()), offenders: [
                TreeFile(path: "Sources/Views/X.swift", text: "password = AppStorageKeys.subsonicStoredPassword?.reveal() ?? \"\" // FormSecret.subsonic"),
                TreeFile(path: "Sources/Views/X.swift", text: "FormSecret.subsonic; status = KeychainStore.notStoredSentence(forKeys: keys)"),
                TreeFile(path: "Sources/Views/X.swift", text: "Text(verbatim: \"\")"),
            ]) { file in
                ["StoredPassword?.reveal()", "KeychainStore.notStoredSentence("].filter(file.code.contains)
                    + (file.code.contains(#/\bFormSecret\.\w+/#) ? [] : ["asks no FormSecret"])
            }
        }
    }
}
