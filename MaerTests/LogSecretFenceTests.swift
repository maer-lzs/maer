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
    /// The words of a secret, in any case.
    static let words = ["password", "proof", "secret", "salt", "token", "credential", "key", "feed",
                        "owner", "account", "access", "authorization"]

    /// The files the fence reads: every one under Sources.
    @MainActor static func sources() -> [(name: String, text: String)] {
        ProjectFileIntegrityTests.sourceTexts(in: ["Sources"])
    }

    /// The values of `text` that a log line shows unredacted and that carry
    /// a word of a secret, itself or one step back through a local name.
    static func hits(in text: String) -> [String] {
        var out: [String] = []
        for part in calls(in: text).flatMap(\.parts) {
            let (expression, privacy) = split(part)
            if privacy.hasPrefix(".private") || privacy.hasPrefix(".sensitive") || harmlessByRule(expression) { continue }
            if carriesAWord(expression) {
                out.append(expression)
            } else if isBareName(expression),
                      let source = definitions(of: expression, in: text).first(where: { carriesAWord($0) && !harmlessByRule($0) }) {
                out.append("\(expression) <- \(source)")
            }
        }
        return out
    }

    /// Calls of `print`, `debugPrint`, `NSLog` and `os_log` in `text`.
    static func forbiddenCalls(in text: String) -> Int {
        let pattern = "(?<![A-Za-z0-9_.])(print|debugPrint|NSLog|os_log)\\("
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return -1 }
        return regex.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
    }

    // MARK: - Reading

    /// Each `Logger.…(` call whole, over as many lines as it takes, with the
    /// values its strings insert.
    static func calls(in text: String) -> [(text: String, parts: [String])] {
        let chars = Array(text)
        let marker = Array("Logger.")
        var out: [(String, [String])] = []
        var index = 0
        while index < chars.count {
            if index + marker.count <= chars.count, Array(chars[index..<index + marker.count]) == marker,
               index == 0 || !isNamePart(chars[index - 1]) {
                var open = index + marker.count
                while open < chars.count, isNamePart(chars[open]) || chars[open] == "." { open += 1 }
                if open < chars.count, chars[open] == "(", let read = lex(chars, open: open) {
                    out.append((String(chars[open...read.end]), read.parts))
                    index = read.end + 1
                    continue
                }
            }
            index += 1
        }
        return out
    }

    private enum Context { case code(Int), string, block }

    /// From the parenthesis at `open` to the one that closes it, through
    /// strings, multi-line strings and the values they insert.
    private static func lex(_ c: [Character], open: Int) -> (end: Int, parts: [String])? {
        var stack: [(context: Context, start: Int)] = [(.code(1), open)]
        var parts: [String] = []
        var i = open + 1
        while i < c.count, let top = stack.last {
            let ch = c[i]
            switch top.context {
            case .code(let depth):
                if ch == "\"" {
                    if i + 2 < c.count, c[i + 1] == "\"", c[i + 2] == "\"" {
                        stack.append((.block, i)); i += 3; continue
                    }
                    stack.append((.string, i))
                } else if ch == "(" {
                    stack[stack.count - 1].context = .code(depth + 1)
                } else if ch == ")" {
                    if depth == 1 {
                        let closed = stack.removeLast()
                        if stack.isEmpty { return (i, parts) }
                        parts.append(String(c[(closed.start + 1)..<i]))
                    } else {
                        stack[stack.count - 1].context = .code(depth - 1)
                    }
                }
            case .string, .block:
                if ch == "\\", i + 1 < c.count {
                    if c[i + 1] == "(" { stack.append((.code(1), i + 1)); i += 2; continue }
                    i += 2; continue
                }
                if ch == "\"" {
                    if case .block = top.context {
                        if i + 2 < c.count, c[i + 1] == "\"", c[i + 2] == "\"" { stack.removeLast(); i += 3; continue }
                    } else {
                        stack.removeLast()
                    }
                }
            }
            i += 1
        }
        return nil
    }

    /// The value and its privacy: `x, privacy: .public` is `x` and `.public`.
    static func split(_ part: String) -> (expression: String, privacy: String) {
        guard let label = part.range(of: ", privacy:", options: .backwards) else {
            return (part.trimmingCharacters(in: .whitespaces), "")
        }
        return (String(part[..<label.lowerBound]).trimmingCharacters(in: .whitespaces),
                String(part[label.upperBound...]).trimmingCharacters(in: .whitespaces))
    }

    /// Harmless by its form, whatever its words: a feed address in its shown
    /// form or a history line through its rule, a count, a question whether
    /// something is there. The mask of the query alone is none: it leaves
    /// access in the path readable.
    static func harmlessByRule(_ expression: String) -> Bool {
        expression.contains("shownFeedAddress(") || expression.contains("SyncHistory.redactedFeedLine(")
            || expression.range(of: "\\.count( \\?\\? 0)?$", options: .regularExpression) != nil
            || expression.hasSuffix("!= nil") || expression.hasSuffix("== nil")
    }

    static func carriesAWord(_ text: String) -> Bool {
        let lower = text.lowercased()
        return words.contains { lower.contains($0) }
    }

    private static func isNamePart(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" }

    static func isBareName(_ expression: String) -> Bool {
        expression.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil
    }

    /// What a local name is made of, one step back in the same text: the
    /// right side of each `let`/`var` of that name, and of each tuple or
    /// loop that binds it.
    static func definitions(of name: String, in text: String) -> [String] {
        let patterns = ["(?:let|var)\\s+\(name)\\s*(?::[^=]*)?=\\s*(.+)$",
                        "for\\s*\\(([^)]*\\b\(name)\\b[^)]*)\\)\\s*in\\s+(.+)$",
                        "(?:let|var)\\s*\\(([^)]*\\b\(name)\\b[^)]*)\\)\\s*=\\s*(.+)$"]
        var out: [String] = []
        for line in text.split(separator: "\n") {
            let line = String(line)
            for pattern in patterns {
                guard let regex = try? NSRegularExpression(pattern: pattern),
                      let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                      let range = Range(match.range(at: match.numberOfRanges - 1), in: line) else { continue }
                out.append(String(line[range]).trimmingCharacters(in: .whitespaces))
            }
        }
        return out
    }

    /// The hits that are no secret, each with its reason, counted per file
    /// and expression; a name followed one step stands with what it came from.
    /// Measured 30.11.2026; a new hit is red, an entry without its hit too.
    static let stock: [String: (count: Int, reason: String)] = [
        "ArchiveMusicLoader.swift: area.key": (3, "the name of a storage key or shelf, not a value"),
        "ArchiveMusicLoader.swift: shelfKey": (1, "the name of a storage key or shelf, not a value"),
        "ArchiveMusicPages.swift: area.key": (2, "the name of a storage key or shelf, not a value"),
        "ArchiveMusicPages.swift: key": (1, "the name of a storage key or shelf, not a value"),
        "ArchiveMusicPages.swift: shelf.key": (2, "the name of a storage key or shelf, not a value"),
        "AudiobookPreloader.swift: enabled <- AppStorageKeys.bool(AppStorageKeys.audiobookPreloadEnabled, default: false)": (1, "the value of a setting, a switch"),
        "AudiobookPreloader.swift: gb <- AppStorageKeys.int(AppStorageKeys.audiobookPreloadBudgetGB) ?? AudiobookPreload.defaultBudgetGB": (1, "the value of a setting, a number"),
        "AuthViewModel.swift: address <- KeychainStore.read(forKey: KeychainKey.serverURL) == .missing ? \"gone\" : \"stands\"": (1, "a read-back word: gone or stands"),
        "AuthViewModel.swift: token": (1, "a read-back word: gone or stands"),
        "CarrierRows.swift: key": (1, "the name of a storage key, not a value"),
        "CarrierRows.swift: owner": (1, "the name of a document in the carrier rows"),
        "CarrierRows.swift: prefix <- spec.legacyPrefixes.first(where: { key.hasPrefix($0) }) {": (1, "the old prefix of a storage key"),
        "CatalogRowStore.swift: key.rawValue": (1, "the name of a storage key, not a value"),
        "CatalogShuffle.swift: area.key": (2, "the name of a shelf"),
        "CatalogSourcePage.swift: key": (2, "the name of a shelf"),
        "CatalogSourcePage.swift: shelfKey": (2, "the name of a shelf"),
        "ChoiceCarrier.swift: Self.blobKey": (1, "the name of a storage key, not a value"),
        "CoListenedShows.swift: fetched <- session.first(where: { PodcastIdentity.normalizeFeedURL($0.feedURL) == show.feedKey }),": (1, "a count"),
        "DeadCatalogItems.swift: identifier <- key(id)": (2, "the id of a catalog item"),
        "FeedAuthSync.swift: envelope <- FeedAuthRound.writes(hasFeed: feed != nil)": (2, "the state of the envelope, a word"),
        "FeedKeyStore.swift: saved <- KeychainStore.save(feed.base64EncodedString(), forKey: account,": (1, "the outcome of saving the feed key, not the key"),
        "FreeAudiobooksPage.swift: chip.key": (1, "the name of a shelf"),
        "FreeCatalogLoader.swift: AppStorageKeys.jamendoActive": (1, "the name of a setting"),
        "FreeCatalogStore.swift: key.rawValue": (2, "the name of a storage key, not a value"),
        "HostCourtesy.swift: group <- states.sorted(by: { $0.key < $1.key }) where state.asked + state.held > 0 {": (1, "the name of a group of hosts"),
        "JamendoLoader.swift: key": (1, "the name of a shelf"),
        "JamendoLoader.swift: shelfKey": (1, "the name of a shelf"),
        "JellyfinProvider.swift: AppStorageKeys.jellyfinActive": (1, "the name of a setting"),
        "KeychainStore.swift: key": (3, "the name of a keychain entry, not its content"),
        "LibraryView.swift: AppStorageKeys.absPodcastsActive": (1, "the name of a setting"),
        "LibraryView.swift: AppStorageKeys.audiobooksTabEnabledValue": (1, "the name of a setting"),
        "LibraryView.swift: AppStorageKeys.musicTabEnabledValue": (1, "the name of a setting"),
        "LibraryView.swift: AppStorageKeys.podcastsTabEnabledValue": (1, "the name of a setting"),
        "LibraryView.swift: AppStorageKeys.radioTabEnabledValue": (1, "the name of a setting"),
        "LibraryView.swift: AppStorageKeys.rssActive": (1, "the name of a setting"),
        "MaerPlaylistMerge.swift: item <- newer.removed.merging(older.removed, uniquingKeysWith: max)": (1, "the id of a playlist rule"),
        "MaerSyncCarriers.swift: access.baseURL.host ?? \"-\"": (1, "the host of the own service, public by an earlier decision"),
        "MaerSyncCarriers.swift: foreignKinds <- read.foreign.keys.sorted().joined(separator: \",\")": (1, "the names of kinds a newer build wrote"),
        "MaerSyncCarriers.swift: stored <- try await transport.fetch(kind: family.kind, scope: scope, access: access)?.etag": (2, "the version tag of a document"),
        "MaerSyncSignIn.swift: back.access.rawValue": (1, "a read-back word of the one item of the access: gone, stands or unknown"),
        "MaerSyncSignIn.swift: back.feedKey.rawValue": (1, "a read-back word: gone, stands or unknown"),
        "MaerSyncSignIn.swift: back.token.rawValue": (1, "a read-back word: gone, stands or unknown"),
        "MaerSyncSignIn.swift: salt.form.rawValue": (1, "the form the service reported, a word, not the salt"),
        "PlayerCoordinator.swift: lastId <- AppStorageKeys.lastPlayedItemIdValue else { return }": (2, "the id of the last played item"),
        "PlayerViewModel.swift: index <- localTrackFiles.sorted(by: { $0.key < $1.key }) where tracks.indices.contains(index) {": (13, "the index of a track"),
        "PlaylistCarrier.swift: self.blobKey": (1, "the name of a storage key, not a value"),
        "PocketCastsClient.swift: status <- try await wire(request(url, json: json, token: token))": (1, "an HTTP status"),
        "PodcastRefreshService.swift: granted <- await requestAuthorization()": (1, "whether notifications are allowed"),
        "PodcastSubscriptions.swift: entry <- feedsNotFollowed[feedKey] else { return }": (2, "the caller's name, a parameter; the definition followed is another entry of the file"),
        "PodcastSubscriptions.swift: feed": (1, "a count of episodes, or unasked or failed"),
        "PodcastSubscriptions.swift: result.summary(read: feeds.count, states: library.states.count)": (1, "the import's summary, numbers and a truth value, no address"),
        "PodcastSubscriptions.swift: FeedRefusal.isLasting(record)": (1, "a truth value"),
        "PodcastSubscriptions.swift: freshLine <- PodcastIdentity.addressLine(fresh.feedURL)": (3, "a feed address, hashed"),
        "PodcastSubscriptions.swift: group.feedEpisodes": (1, "a count"),
        "PodcastSubscriptions.swift: heldLine <- PodcastIdentity.addressLine(held.feedURL)": (3, "a feed address, hashed"),
        "PodcastSubscriptions.swift: measured <- PodcastIdentity.addressLine(show.feedURL)": (2, "a feed address, hashed"),
        "PodcastSubscriptions.swift: oldest <- group.oldestInFeed.map { Date(timeIntervalSince1970: $0 / 1000).formatted(.iso8601.year().month().day()) } ?? \"none\"": (1, "a date"),
        "PodcastSubscriptions.swift: outcome <- await follow(urlString: offer.feedURL, notesCloud: notesCloud, isSingleUserAct: true,": (1, "the outcome of following, a word"),
        "PodcastSubscriptions.swift: reason <- self.feedsNotFollowed[key]?.reason.rawValue ?? \"none\"": (1, "the reason of a refusal, a word"),
        "PodcastsView.swift: mode <- AppStorageKeys.string(PodcastTileCount.storageKey) ?? \"nil\"": (1, "the value of a setting, a mode"),
        "SecondaryShelf.swift: source.key": (1, "the name of a shelf"),
        "ShellacSection.swift: area.key": (1, "the name of a shelf"),
        "StandCarrier.swift: readBack <- cloud.dictionary(forKey: Self.blobKey)?.count ?? -1": (1, "a count"),
        "StandCarrier.swift: Self.blobKey": (2, "the name of a storage key, not a value"),
        "StandMirror.swift: removed <- unnamed > 0 ? 0 : try await store.remove(itemIds: held.subtracting(entries.keys))": (1, "a count"),
        "StatsCarrier.swift: key": (1, "the name of a storage key, not a value"),
        "SubsonicProvider.swift: AppStorageKeys.subsonicActive": (1, "the name of a setting"),
        "UserChoiceCloudSync.swift: key": (9, "the name of a storage key, not a value; the lines of an unreadable statement name a favourite, an own station or a last-heard station by its station id, a chosen stream by its variant key, a subscription by its feed key (a hash) and a hidden marker by its item id"),
        "UserChoiceCloudSync.swift: family <- UserChoiceCatalog.family(ofCloudKey: key) ?? \"none\"": (1, "the prefix of a family of choices, never what follows it (the line of a dropped seed named the whole key, a search term with it, until 07.12.2026)"),
        "UserChoiceCloudSync.swift: keys.joined(separator: \" \")": (1, "the names of storage keys, not values"),
    ]
}

struct LogSecretFenceTests {
    @Test("a secret laid into a local constant first is a hit")
    func aLocalConstantIsFollowed() {
        let text = "let x = access.token\nLogger.library.notice(\"t=\\(x, privacy: .public)\")"
        #expect(!LogSecretFence.hits(in: text).isEmpty)
        // The case the fence found in the removal of gpodder: a show without
        // a title logged its whole feed address, access and all.
        let removal = "let title = show.title.isEmpty ? show.feedURL : show.title\n"
            + "Logger.gpodder.warning(\"title=\\(title, privacy: .public)\")"
        #expect(!LogSecretFence.hits(in: removal).isEmpty)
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

    @Test("a feed address through the shown form, a history line, a count and a nil question are no hit; the mask of the query alone is")
    func theRulesOfHarmless() {
        #expect(LogSecretFence.hits(in: "Logger.rss.notice(\"f=\\(PodcastIdentity.shownFeedAddress(feedURL), privacy: .public)\")").isEmpty)
        #expect(LogSecretFence.hits(in: "Logger.rss.notice(\"f=\\(SyncHistory.redactedFeedLine(line), privacy: .public)\")").isEmpty)
        #expect(LogSecretFence.hits(in: "Logger.rss.notice(\"n=\\(feeds.count)\")").isEmpty)
        #expect(LogSecretFence.hits(in: "Logger.rss.notice(\"a=\\(self.access != nil, privacy: .public)\")").isEmpty)
        // The mask of the query leaves access in the path readable.
        #expect(!LogSecretFence.hits(in: "Logger.rss.notice(\"f=\\(PodcastIdentity.maskedFeedURL(feedURL), privacy: .public)\")").isEmpty)
    }

    /// `maskedFeedURL` is the form the identity of a show is hashed from;
    /// nothing outside `PodcastIdentity` shows or logs it.
    nonisolated static let maskStock: [String: (count: Int, reason: String)] = [
        "PodcastIdentity.swift": (2, "the identity is hashed from it, and the shown form masks through it"),
    ]

    @Test("Fence: the mask of the query is called only where the identity is made and the shown form built", .needsTheSources)
    @MainActor
    func theMaskStaysInTheIdentity() throws {
        var counts: [String: Int] = [:]
        for (name, text) in LogSecretFence.sources() {
            let found = SyncContractFenceTests.stripped(text).components(separatedBy: "maskedFeedURL(").count - 1
                - (text.contains("static func maskedFeedURL(") ? 1 : 0)
            if found > 0 { counts[name] = found }
        }
        let drift = StockDrift.findings(counts: counts, stock: Self.maskStock.mapValues(\.count))
        #expect(drift.isEmpty, "the mask of the query outside the identity: \(drift)")
    }

    @Test("Fence: the pages that show a feed address show it through the shown form", .needsTheSources)
    func thePagesShowTheShownForm() throws {
        // Through the one component, which asks the one rule; the radio
        // source page shows a stream address the same way.
        let component = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Views/ShownAddressText.swift"))
        #expect(component.contains("PodcastIdentity.shownFeedAddress("), "the component does not show the shown form")
        for file in ["Sources/Views/PodcastSourceView.swift", "Sources/Views/Podcasts/NotFollowedRow.swift",
                     "Sources/Views/Podcasts/PremiumFeedsSection.swift", "Sources/Views/RadioSourceView.swift"] {
            let text = try SourceTree.text(SourceTree.root.appendingPathComponent(file))
            #expect(text.contains("ShownAddressText("), "\(file) does not show the shown form")
        }
        let history = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Views/SyncHistoryView.swift"))
        #expect(history.contains("SyncHistory.redactedFeedLine("), "the history page does not read its lines through the rule")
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
        let drift = StockDrift.findings(counts: counts, stock: LogSecretFence.stock.mapValues(\.count))
        #expect(drift.isEmpty, "a log line shows a secret, or the stock stands above the count:\n\(drift.joined(separator: "\n"))")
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
