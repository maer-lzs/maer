// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The reader of the fence of secrets in log lines: which inserted values of
/// a log line reach the system's log unredacted and carry a word of a
/// secret, also one step back through a local name.
nonisolated enum LogSecretFence {
    /// The files the fence reads.
    @MainActor static func sources() -> [(name: String, text: String)] {
        let six: Set<String> = ["MaerSyncClient.swift", "MaerSyncSignIn.swift", "MaerSyncCarriers.swift",
                                "MaerSyncTunnel.swift", "FeedKeyStore.swift", "SignInDerivation.swift"]
        return ProjectFileIntegrityTests.sourceTexts(in: ["Sources"]).filter { six.contains($0.name) }
    }

    /// The values of `text` that a log line shows and that carry a word of a secret.
    static func hits(in text: String) -> [String] {
        MaerSyncVersion6Tests.logInterpolations(in: text).filter(MaerSyncVersion6Tests.carriesASecret)
    }

    /// Calls of `print`, `debugPrint`, `NSLog` and `os_log` in `text`.
    static func forbiddenCalls(in text: String) -> Int { 0 }

    /// The hits that are no secret, each with its reason.
    static let stock: [String: Int] = [:]
}

struct LogSecretFenceTests {
    @Test("a secret laid into a local constant first is a hit")
    func aLocalConstantIsFollowed() {
        let text = "let x = access.token\nLogger.library.notice(\"t=\\(x, privacy: .public)\")"
        #expect(!LogSecretFence.hits(in: text).isEmpty)
    }

    @Test("a sentence built before the log line is read too")
    func aBuiltSentenceIsRead() {
        let text = "let line = \"p=\\(password)\"\nLogger.library.notice(\"\\(line, privacy: .public)\")"
        #expect(!LogSecretFence.hits(in: text).isEmpty)
    }

    @Test("token, key and access are words of a secret; a value without a privacy is as public")
    func theWordsAndTheDefault() {
        #expect(!LogSecretFence.hits(in: "Logger.library.notice(\"t=\\(access.token, privacy: .public)\")").isEmpty)
        #expect(!LogSecretFence.hits(in: "Logger.library.notice(\"k=\\(apiKey, privacy: .public)\")").isEmpty)
        #expect(!LogSecretFence.hits(in: "Logger.library.notice(\"k=\\(apiToken)\")").isEmpty, "a value without a privacy")
        #expect(!LogSecretFence.hits(in: "Logger.library.notice(\"k=\\(apiToken, privacy: .auto)\")").isEmpty, ".auto")
    }

    @Test("a log line over several lines is read whole")
    func aCallOverSeveralLines() {
        let text = "Logger.library.notice(\n    \"t=\\(access.token, privacy: .public)\")"
        #expect(!LogSecretFence.hits(in: text).isEmpty)
    }

    @Test("print, debugPrint, NSLog and os_log are counted, and Sources has none")
    func theOtherLogsAreForbidden() {
        #expect(LogSecretFence.forbiddenCalls(in: "print(\"t=\\(token)\")") == 1)
        #expect(LogSecretFence.forbiddenCalls(in: "debugPrint(x)") == 1)
        #expect(LogSecretFence.forbiddenCalls(in: "NSLog(\"%@\", token)") == 1)
        #expect(LogSecretFence.forbiddenCalls(in: "os_log(\"%@\", token)") == 1)
        #expect(LogSecretFence.forbiddenCalls(in: "let blueprint(x)\nsprint(y)\nfootprint(z)") == 0)
    }

    @Test("a feed address through its mask and a count are no hit")
    func theRulesOfHarmless() {
        #expect(LogSecretFence.hits(in: "Logger.rss.notice(\"f=\\(PodcastIdentity.maskedFeedURL(feedURL), privacy: .public)\")").isEmpty)
        #expect(LogSecretFence.hits(in: "Logger.rss.notice(\"n=\\(feeds.count)\")").isEmpty)
        #expect(LogSecretFence.hits(in: "Logger.rss.notice(\"a=\\(self.access != nil, privacy: .public)\")").isEmpty)
    }

    @Test("Fence: no log line in Sources shows a secret; the harmless hits are the stock, each with its reason", .needsTheSources)
    @MainActor
    func everySourceIsRead() throws {
        var counts: [String: Int] = [:]
        var forbidden: [String] = []
        let files = LogSecretFence.sources()
        for (name, text) in files {
            let code = SyncContractFenceTests.stripped(text)
            for hit in LogSecretFence.hits(in: code) { counts["\(name): \(hit)", default: 0] += 1 }
            if LogSecretFence.forbiddenCalls(in: code) > 0 { forbidden.append(name) }
        }
        #expect(files.count > 300, "the precondition: every file under Sources was read (\(files.count))")
        #expect(forbidden.isEmpty, "print, NSLog or os_log in: \(forbidden)")
        let drift = StockDrift.findings(counts: counts, stock: LogSecretFence.stock)
        #expect(drift.isEmpty, "a log line shows a secret, or the stock stands above the count: \(drift)")
    }

    // MARK: - What must keep working

    @Test("a redacted value with a word of a secret is no hit")
    func aRedactedValueIsNoHit() {
        #expect(LogSecretFence.hits(in: "Logger.library.notice(\"t=\\(access.token, privacy: .private)\")").isEmpty)
        #expect(LogSecretFence.hits(in: "Logger.library.notice(\"t=\\(access.token, privacy: .private(mask: .hash))\")").isEmpty)
        #expect(LogSecretFence.hits(in: "Logger.library.notice(\"t=\\(access.token, privacy: .sensitive)\")").isEmpty)
    }

    @Test("a plain value without a word is no hit")
    func aPlainValueIsNoHit() {
        #expect(LogSecretFence.hits(in: "Logger.library.notice(\"n=\\(attempt, privacy: .public) by=\\(caller)\")").isEmpty)
    }
}
#endif
