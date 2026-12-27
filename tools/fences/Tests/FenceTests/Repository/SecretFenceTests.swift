// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Where a secret is held, where it comes out, and that none reaches a
    /// text, a log line or the sources.
    @Suite struct SecretFenceTests {
        private static func planted(_ text: String, name: String = "X.swift") -> TreeFile { TreeFile(path: "Sources/\(name)", text: text) }

        /// Counts something per file of the sources against a stock.
        private static func stocked(_ stock: [String: Int], offenders: [String], sourceLocation: SourceLocation = #_sourceLocation,
                                    _ count: @escaping (TreeFile) -> Int) throws {
            try Fence.wholeSet(Tree.shared.sources(), offenders: offenders.map { planted($0) }, sourceLocation: sourceLocation) { files in
                StockDrift.findings(counts: CodeReader.counts(files, count), stock: stock)
            }
        }

        // MARK: Held

        /// The plain strings of a file whose name says a secret, one
        /// declaration per line. A secret under another name passes this.
        static func plainHolders(_ file: TreeFile) -> [String] {
            CodeReader.codeLines(file).compactMap { _, line in
                guard line.contains("String"), line.contains("let ") || line.contains("var ") else { return nil }
                return CodeReader.groups(
                    #"\b(?:let|var)\s+([A-Za-z_]*(?i:password|token|secret|apikey|salt|credential|proof)[A-Za-z_]*)\s*:\s*String\??(?:\s|=|\{|$)"#,
                    in: line).first?[1]
            }
        }

        /// Names that say a secret word and hold none, per file.
        static let notSecret: [String: (names: Set<String>, reason: String)] = [
            "HomeView.swift": (["discoverToken", "recomputeToken"], "a key that says when the page computes again"),
            "PodcastsView.swift": (["token"], "the key of the recompute scope of the tab"),
            "MusopenCatalog.swift": (["token", "continueToken"], "the cursor of the next page of a category"),
            "CarrierRows.swift": (["legacyToken"], "the name of an old defaults key, not its value"),
        ]

        static let holderStock: [String: (count: Int, reason: String)] = [
            "AuthViewModel.swift": (2, "the password and API key fields of the sign-in form, bound to text fields that edit strings"),
        ]

        @Test("a secret is held as a plain string only where the stock names it")
        func plainHoldersStayInTheStock() throws {
            try Self.stocked(Self.holderStock.mapValues(\.count), offenders: ["    private let password: String"]) { file in
                let exempt = Self.notSecret[file.name]?.names ?? []
                return Self.plainHolders(file).count { !exempt.contains($0) }
            }
        }

        @Test("the reader finds a plain holder by its name and lets a secret, a count and a comment pass")
        func theReaderFindsAPlainHolder() {
            func names(_ text: String) -> [String] { Self.plainHolders(Self.planted(text)) }
            #expect(names("    var accessToken: String?") == ["accessToken"])
            #expect(names("    static var gpodderPasswordValue: String {") == ["gpodderPasswordValue"])
            #expect(names("    @Published var apiToken: String = \"\"") == ["apiToken"])
            for passes in ["    let password: Secret", "    let tokenCount: Int", "    let title: String", "    // let password: String"] {
                #expect(names(passes).isEmpty, "\(passes)")
            }
        }

        // MARK: Taken out

        /// The files that take a secret out. The holders only fall; this
        /// stock may rise with a door that lowers them. A value taken out by
        /// reflection or an unsafe cast passes this.
        static let revealStock: [String: (count: Int, reason: String)] = [
                "ABSStoredAccess.swift": (4, "the Audiobookshelf sign-in into the one item of the keychain and out of it, and the stored address read twice"),
                "APIClient.swift": (1, "the Audiobookshelf token in the Bearer header"),
                "AppStorageKeys+Identity.swift": (1, "a device id or the stock owner read back from the keychain, which hands every item out as a secret"),
                "AudiobookshelfModels.swift": (1, "the user an access of a sign-in names, read from its payload to compare two sign-ins"),
                "AuthViewModel.swift": (5, "the stored server address read four times, and the token into the keychain after a sign-in"),
                "MaerApp.swift": (1, "the stored server address, once, for the step of the update that counts the agreed addresses"),
                "DeviceLinkCodeStore.swift": (1, "the code of the device link, checked and handed on"),
                "FeedAuthBlock.swift": (2, "the password of a private feed into the sealed block and into its keychain line"),
                "FeedKeyStore.swift": (1, "the key of the feed block, decoded from base64"),
                "FormSecret.swift": (1, "the stored password of the forms of Subsonic, Jellyfin and gPodder into the field the person edits"),
                "GPodderClient.swift": (1, "the gpodder password in the Basic header of every request"),
                "JellyfinClient.swift": (3, "the Jellyfin token in the header, the password in the sign-in body, the Quick Connect secret in its request"),
                "JellyfinProvider.swift": (1, "the Jellyfin token into the keychain after a sign-in"),
                "PodcastDirectory.swift": (1, "the PodcastIndex secret into the SHA1 signature of a request; only the hash travels"),
                "PodcastSourceView.swift": (1, "the stored PodcastIndex secret into the field the person edits"),
                "KeychainStore.swift": (2, "the Mär Sync token into the one item of the access and out of it, read back from the keychain"),
                "MaerSyncClient.swift": (2, "the Mär Sync token in its Bearer header, and the body of the sign-in and of a password change"),
                "MaerSyncSignIn.swift": (1, "the Mär Sync token into the keychain after a sign-in"),
                "NextcloudSignIn.swift": (4, "an app password fetched in the browser into its item of the keychain and out of it and to the one way a form stores it, and the word of the sign-in into its request"),
                "OutwardServerTag.swift": (1, "the salt of the outward ids, decoded from base64"),
                "PinchflatClient.swift": (2, "the Pinchflat login and route token"),
                "PodcastFeedAuth.swift": (3, "user and password of a private feed, and the read back after a write"),
                "ServerGate.swift": (2, "the sign-in of a guard in front of the music server in its Basic header, and under its https address when the server moves up"),
                "ServiceKeyPin.swift": (1, "the pinned key of the service"),
                "SharedKeychain.swift": (1, "a shared item for the hash that binds its moment to it; the value goes nowhere"),
                "StationAccess.swift": (1, "the sign-in of a station entered by hand in the Basic header of its stream"),
                "SubsonicApiKeyMove.swift": (2, "the step of the update reads the password field and the key field once, to move the key between them"),
                "SubsonicClient.swift": (1, "the Subsonic secrets: the password into the token, or the key of every request"),
                "SubsonicSourceView.swift": (1, "the stored Subsonic API key into the field the person edits"),
                "SyncHistoryStore.swift": (1, "the id of the device in the sync history"),
                "TokenRenewal.swift": (3, "the renewal token in the header of its renewal, and the renewal token and a renewed access into the keychain"),
        ]

        @Test("a secret comes out only where the stock names it")
        func revealsStayInTheStock() throws {
            func reveals(_ file: TreeFile) -> Int {
                file.text.contains(".reveal()") ? CodeReader.occurrences(of: ".reveal()", in: file.code) : 0
            }
            try Self.stocked(Self.revealStock.mapValues(\.count),
                             offenders: ["request.setValue(token.reveal(), forHTTPHeaderField: \"Authorization\")"], reveals)
            #expect(reveals(Self.planted("let pair = (user.reveal(), password.reveal())")) == 2)
            #expect(reveals(Self.planted("    func reveal() -> String { value }\n    // token.reveal() goes into the header")) == 0)
        }

        // MARK: Written

        /// The one entry holds while its file lies wholly inside `#if DEBUG`:
        /// a Release has no such line.
        static let literalStock: [String: (count: Int, reason: String)] = [
            "UITestSeed.swift": (1, "the fixed token of the seed for the UI tests, no secret; the whole file is compiled only in Debug"),
        ]

        @Test("no string literal becomes a secret in the app, and the one of the seed stays out of a Release")
        func noLiteralBecomesASecret() throws {
            func literals(_ file: TreeFile) -> Int {
                guard file.text.contains("Secret(") else { return 0 }
                return CodeReader.codeLines(file).reduce(0) { $0 + CodeReader.count(#"\bSecret\(\s*#*""#, in: $1.line) }
            }
            let sources = try Tree.shared.sources()
            let seed = try #require(sources.first { $0.name == "UITestSeed.swift" })
            try Fence.wholeSet(sources, offenders: [
                Self.planted("let s = Secret( #\"x\"# )"), seed.replacing("#if DEBUG", with: "#if true"), seed.appending("\nlet late = 1\n"),
            ]) { files in
                let open = files.filter { Self.literalStock[$0.name] != nil }.flatMap { file in
                    CodeReader.linesWithDebug(file).filter { !$0.inDebug && !$0.line.isEmpty }.map { "\(file.name) line \($0.number) reaches a Release" }
                }
                return StockDrift.findings(counts: CodeReader.counts(files, literals), stock: Self.literalStock.mapValues(\.count)) + open
            }
            #expect(literals(Self.planted("f(Secret(\"a\"), Secret(\"b\"))")) == 2)
            for passes in ["let s = Secret(value)", "let s = Secret(keys.proofBase64)", "    // Secret(\"x\") would be a literal", "let n = NotSecret(\"x\")"] {
                #expect(literals(Self.planted(passes)) == 0, "\(passes)")
            }
        }

        /// A secret set into a string writes dots, and reading the same dots
        /// back does not notice. The overload that writes them is deprecated
        /// with a message of its own, and the run stops on that message in
        /// the test build and in the Release build, in the log and in the
        /// diagnostic files the build keeps. A log line meets an overload
        /// that does not build at all. An optional or a generic value and
        /// `String(describing:)` pass both.
        @Test("a secret set into a string or a log line stops the run with its own message")
        func aSecretInAStringStopsTheRun() throws {
            let message = "a secret comes out only through reveal() at a door"
            let type = try Tree.shared.file("Sources/Models/Secret.swift")
            let run = try Tree.shared.file(ProjectFenceTests.runPath)
            let marked = "@available(*, deprecated, message: \"\(message)\") nonisolated mutating func appendInterpolation(_ secret: Secret"
            let inTests = "secret_in_string \"$STORE/lauf.log\" \"$BAU_ROOT/${udid:0:8}\"", inRelease = "secret_in_string \"$log\" \"$dd\""
            try Fence.wholeSet([type, run], offenders: [
                type.replacing("extension DefaultStringInterpolation", with: "extension Other"),
                type.replacing("extension OSLogInterpolation", with: "extension Other"),
                type.replacing(message, with: "use reveal()"), run.replacing(message, with: "use reveal()"),
                run.replacing(inTests, with: "true"), run.replacing(inRelease, with: "true"),
            ]) { files in
                let code = try files.at(type.path).squeezed, script = try files.at(run.path).text
                let overloads = ["extension DefaultStringInterpolation { \(marked)) {",
                                 "extension OSLogInterpolation { \(marked), privacy: OSLogPrivacy = .auto) {"]
                return allOf(
                    overloads.filter { !code.contains($0) }.map { "without its overload: \($0.prefix(40))" },
                    (script.contains("SECRET_MESSAGE='\(message)'") ? [] : ["the run looks for another message"]),
                    (ProjectFenceTests.shellFunction("run_tests", in: script).contains(inTests) ? [] : ["the test build does not look"]),
                    (ProjectFenceTests.shellFunction("release_symbols", in: script).contains(inRelease) ? [] : ["the Release build does not look"]))
            }
        }

        // MARK: Logged

        /// The public interpolations of a file whose expression looks like an
        /// address and is not made safe. The mask of the query alone is not
        /// safe, an access can stand in the path.
        static func publicAddresses(_ file: TreeFile) -> [String] {
            guard file.text.contains(", privacy: .public") else { return [] }
            return CodeReader.codeLines(file).flatMap { _, line -> [String] in
                var out: [String] = []
                var rest = Substring(line)
                while let mark = rest.range(of: ", privacy: .public") {
                    // The opening of the interpolation, not a parenthesis in it.
                    guard let open = rest[..<mark.lowerBound].range(of: "\\(", options: .backwards) else { break }
                    let expression = rest[open.upperBound..<mark.lowerBound].trimmingCharacters(in: .whitespaces)
                    let lowered = expression.lowercased()
                    let safe = ["logaddress.of(", ".host", "covertrace.line(", "== nil"].contains(where: lowered.contains)
                    if !safe, lowered.contains("url") || lowered.contains("absolutestring") { out.append(expression) }
                    rest = rest[mark.upperBound...]
                }
                return out
            }
        }

        static let publicAddressStock: [String: (count: Int, reason: String)] = [
            "DownloadManager.swift": (1, "the name of a downloaded file on the device, no host and no query"),
        ]

        @Test("no public log line carries an address that can hold an access")
        func publicLinesCarryNoAddress() throws {
            try Self.stocked(Self.publicAddressStock.mapValues(\.count), offenders: [
                "Logger.x.notice(\"COVER \\(url.absoluteString, privacy: .public)\")",
                "Logger.x.notice(\"feed=\\(feedURL, privacy: .public)\")",
                "Logger.x.notice(\"feed=\\(maskedFeedURL(feedURL), privacy: .public)\")",
                "Logger.x.notice(\"feed=\\(shownFeedAddress(feedURL), privacy: .public)\")",
            ]) { Self.publicAddresses($0).count }
            for passes in [
                "Logger.x.notice(\"feed=\\(LogAddress.of(feedURL), privacy: .public)\")",
                "Logger.x.notice(\"host=\\(url.host ?? \"-\", privacy: .public)\")",
                "Logger.x.notice(\"\\(CoverTrace.line(pot: p, outcome: o, attempt: 1, url: url), privacy: .public)\")",
                "Logger.x.notice(\"feed=\\(feedURL, privacy: .private)\")",
                "Logger.x.notice(\"source=\\(info?.imageURL == nil ? \"none\" : \"server\", privacy: .public)\")",
            ] {
                #expect(Self.publicAddresses(Self.planted(passes)).isEmpty, "\(passes)")
            }
        }
    }
}
