// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The sign-in at Mär Sync, where only the text of the sources can say
    /// that a way does not exist: a password that travels, a secret in a
    /// log line, a key held nowhere, a redirect to another host.
    @Suite struct SyncSignInFenceTests {
        static let signIn = "Sources/Networking/MaerSyncSignIn.swift"
        static let client = "Sources/Networking/MaerSyncClient.swift"

        // MARK: The way back

        /// The lines that BUILD a `.secret(...)`: the pattern in a `switch`
        /// and the secure text fields of the views build none.
        static func secretBuilders(in file: TreeFile) -> [String] {
            file.codeLines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { line in
                line.contains(".secret(") && !line.contains("case .secret(let") && !line.contains("CredentialField.secret(")
            }
        }

        @Test("a password becomes the current credential in one place, the branch of form secret, and no code knows the old key path")
        func theWayBackDoesNotExist() throws {
            let branch = "case .secret: current = .secret("
            let offenders = [
                TreeFile(path: "Sources/Networking/X.swift", text: "let c = MaerSyncCurrent.secret(old)"),
                TreeFile(path: "Sources/Networking/Y.swift", text: "let path = \"v1/key\""),
                TreeFile(path: Self.signIn, text: "current = .secret(old)"),
            ]
            Fence.eachFile(try Tree.shared.sources(), offenders: offenders) { file in
                let builders = Self.secretBuilders(in: file).filter { file.path != Self.signIn || !$0.hasPrefix(branch) }
                return builders.map { "builds a password as the credential: \($0)" } + (file.code.contains("v1/key") ? ["knows the old key path"] : [])
            }
        }

        @Test("a password has one field in one body of the service: the change of a password in form secret")
        func aPasswordHasOneField() throws {
            let files = try Tree.shared.files(in: ["Sources/Networking"]).filter { $0.name.hasPrefix("MaerSync") }
            let client = try files.at(Self.client)
            let offenders = [client.appending("\nlet body = [\"secret\": password]"),
                             client.replacing("case .secret(let password): currentField = [\"secret\": password]", with: ""),
                             TreeFile(path: "Sources/Networking/MaerSyncX.swift", text: "let body = [\"secret\": password]")]
            Fence.wholeSet(files, offenders: offenders) { files in
                let lines = files.flatMap { file in
                    file.codeLines.filter { $0.contains("\"secret\"") }.map { "\(file.path): \($0.trimmingCharacters(in: .whitespaces))" }
                }
                let only = "\(Self.client): case .secret(let password): currentField = [\"secret\": password]"
                return lines == [only] ? [] : ["the lines that name the field: \(lines)"]
            }
        }

        // MARK: The log lines

        /// What a line of the log interpolates, each expression whole.
        static func interpolations(in text: String) -> [String] {
            var out: [String] = []
            for line in text.split(separator: "\n") where line.contains("Logger.") {
                var rest = Substring(line)
                while let open = rest.range(of: "\\(") {
                    var depth = 1
                    var index = open.upperBound
                    while index < rest.endIndex, depth > 0 {
                        if rest[index] == "(" { depth += 1 } else if rest[index] == ")" { depth -= 1 }
                        index = rest.index(after: index)
                    }
                    out.append(String(rest[open.upperBound..<rest.index(before: index)]))
                    rest = rest[index...]
                }
            }
            return out
        }

        static let secretWords = ["password", "proof", "feed", "secret", "keys", "salt", "owner", "account"]

        /// Interpolations that carry one of the words and no secret: the
        /// form the service reported and what a sign-out read back of the
        /// feed key are words (gone, stands, unknown), never the value.
        static let harmless: Set<String> = ["salt.form.rawValue, privacy: .public", "back.feedKey.rawValue, privacy: .public"]

        static func secrets(in file: TreeFile) -> [String] {
            interpolations(in: file.code).filter { part in
                !harmless.contains(part) && secretWords.contains { part.lowercased().contains($0) }
            }
        }

        @Test("no log line of the sign-in interpolates a password, a proof, an account or a feed key")
        func noSecretInALogLine() throws {
            let files = try Tree.shared.files([
                Self.client, Self.signIn, "Sources/Networking/MaerSyncCarriers.swift", "Sources/Networking/MaerSyncTunnel.swift",
                "Sources/Networking/FeedKeyStore.swift", "Sources/Networking/SignInDerivation.swift",
            ])
            let planted = ["newPassword, privacy: .public", "salt.salt.base64EncodedString(), privacy: .public", "account, privacy: .public",
                           "salt.form.rawValue + salt.salt.count, privacy: .public"]
            Fence.eachFile(files, offenders: planted.map { TreeFile(path: Self.signIn, text: "Logger.library.notice(\"x \\(\($0))\")") }) { file in
                Self.secrets(in: file).map { "a log line carries \($0)" }
            }
        }

        @Test("the reader takes the values of a log line, not the words of its text")
        func theReader() {
            #expect(Self.interpolations(in: "Logger.library.notice(\"password changed host=\\(base.host ?? \"-\")\")") == ["base.host ?? \"-\""])
            #expect(Self.interpolations(in: "Logger.library.notice(\"r=\\(MaerSyncFailure.reason(of: error), privacy: .public)\")")
                    == ["MaerSyncFailure.reason(of: error), privacy: .public"])
            #expect(Self.secrets(in: TreeFile(path: Self.signIn, text: "Logger.library.notice(\"\\(salt.form.rawValue, privacy: .public)\")")).isEmpty)
        }

        /// A case that runs the stretch cannot tell the two clocks apart.
        @Test("a stretch is timed on the monotonic clock, never on the wall clock")
        func theStretchesClock() throws {
            let file = try Tree.shared.file("Sources/Networking/SignInDerivation.swift")
            Fence.eachFile([file], offenders: [file.replacing("ContinuousClock()", with: "SuspendingClock()"), file.appending("\nlet now = Date()")]) { file in
                (file.code.contains("ContinuousClock()") ? [] : ["no monotonic clock"])
                    + ["Date()", "CFAbsoluteTimeGetCurrent"].filter { file.code.contains($0) }.map { "a wall clock: \($0)" }
            }
        }

        // MARK: The held key

        @Test("no caller discards what a hold of the service's key says, and no source reads an unreadable key as none")
        func theHoldIsRead() throws {
            let offenders = ["        _ = ServiceKeyPin.hold(key, for: base)", "if ready { _ = ServiceKeyPin.hold(key, for: base) }",
                             "        ServiceKeyPin.hold(key, for: base)",
                             "        _ = MaerSyncSignIn.acceptKey(offered, forAddress: address)", "        if ServiceKeyPin.held(for: base) == nil {"]
            Fence.eachFile(try Tree.shared.sources(), offenders: offenders.map { TreeFile(path: "Sources/X.swift", text: $0) }) { file in
                file.codeLines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { line in
                    ["ServiceKeyPin.hold(", "MaerSyncSignIn.acceptKey("].contains { line.hasPrefix($0) || line.contains("_ = " + $0) }
                        || line.contains("ServiceKeyPin.held(")
                }
            }
        }

        /// A case in the simulator cannot see what would reach the iCloud
        /// keychain of a device.
        @Test("the store of the held key never names the travel parameter, holds on this device only, and is the one that names the key's account")
        func theHeldKeyDoesNotTravel() throws {
            let files = try Tree.shared.sources()
            let pin = try files.at("Sources/Networking/ServiceKeyPin.swift")
            let offenders = [pin.appending("\nlet world = [\"synchronizable\": true]"), pin.replacing("ThisDeviceOnly", with: ""),
                             TreeFile(path: "Sources/X.swift", text: "let account = \"serviceKeyPin:host\"")]
            try Fence.wholeSet(files, offenders: offenders) { files in
                let pin = try files.at("Sources/Networking/ServiceKeyPin.swift")
                var found = files.filter { $0.path != pin.path && $0.code.contains("serviceKeyPin:") }.map { "\($0.path) names the account" }
                if pin.code.contains("synchronizable") { found.append("the store names the travel parameter") }
                if !pin.code.contains("ThisDeviceOnly") { found.append("the store does not hold on this device only") }
                return found
            }
        }

        // MARK: The ways to the service

        @Test("every request and every socket to the service follows a redirect only to its own origin")
        func everyWayStaysAtItsOrigin() throws {
            let files = try Tree.shared.files(in: ["Sources/Networking"]).filter { $0.name.hasPrefix("MaerSync") }
            let offenders = ["let wire = { try await HTTP.data(for: $0, retry: false) }", "let socket = try HTTP.webSocket(for: request)"]
            Fence.eachFile(files, offenders: offenders.map { TreeFile(path: "Sources/Networking/MaerSyncX.swift", text: $0) }) { file in
                file.codeLines.filter { line in
                    ["HTTP.data(", "HTTP.webSocket("].contains { line.contains($0) } && !line.contains("redirects: .sameOrigin(as:")
                }.map { "follows any redirect: \($0.trimmingCharacters(in: .whitespaces))" }
            }
        }
    }
}
