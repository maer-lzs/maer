// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// No log line shows a secret: an inserted value that reaches the system's log
    /// unredacted and carries a word of a secret is a finding, also one step back
    /// through a local name. The harmless ones stand in the stock, each with its
    /// reason. A text handed to a door of the log (`doors`) is read the same way.
    /// `print`, `debugPrint`, `NSLog` and `os_log` are not used at all.
    @Suite struct LogSecretFenceTests {
        /// The words of a secret, in any case.
        static let words = ["password", "proof", "secret", "salt", "token", "credential", "key", "feed",
                            "owner", "account", "access", "authorization"]

        private static let otherLogs = Pattern(#"(?<![A-Za-z0-9_.])(print|debugPrint|NSLog|os_log)\("#)
        private static let count = Pattern(#"\.count( \?\? 0)?$"#)
        private static let bareName = Pattern("^[A-Za-z_][A-Za-z0-9_]*$")

        /// The values a file's log lines show that carry a word of a secret; a
        /// name followed one step back stands with what it came from.
        static func hits(in file: TreeFile) -> [String] {
            let code = file.code
            var found: [String] = []
            for part in values(in: code) {
                let (expression, privacy) = split(part)
                if privacy.hasPrefix(".private") || privacy.hasPrefix(".sensitive") || isHarmless(expression) { continue }
                if carriesAWord(expression) {
                    found.append(expression)
                } else if bareName.isFound(in: expression),
                          let source = definitions(of: expression, in: code).first(where: { carriesAWord($0) && !isHarmless($0) }) {
                    found.append("\(expression) <- \(source)")
                }
            }
            return found
        }

        static func carriesAWord(_ text: String) -> Bool {
            let lower = text.lowercased()
            return words.contains { lower.contains($0) }
        }

        /// Harmless by its form, whatever its words: a feed address in the form
        /// of the log, a count, a question whether something is there. The form
        /// for the page is none, it keeps a query it does not know, and the mask
        /// of the query alone leaves access in the path readable.
        static func isHarmless(_ expression: String) -> Bool {
            expression.contains("LogAddress.of(")
                || count.isFound(in: expression) || expression.hasSuffix("!= nil") || expression.hasSuffix("== nil")
        }

        /// The value and its privacy: `x, privacy: .public` is `x` and `.public`.
        static func split(_ part: String) -> (expression: String, privacy: String) {
            guard let label = part.range(of: ", privacy:", options: .backwards) else {
                return (part.trimmingCharacters(in: .whitespaces), "")
            }
            return (part[..<label.lowerBound].trimmingCharacters(in: .whitespaces),
                    part[label.upperBound...].trimmingCharacters(in: .whitespaces))
        }

        /// What a local name is made of, one step back in the same file: the
        /// right side of each `let` or `var` of that name, and of each tuple or
        /// loop that binds it.
        static func definitions(of name: String, in code: String) -> [String] {
            let forms = ["(?:let|var)\\s+\(name)\\s*(?::[^=]*)?=\\s*(.+)$",
                         "for\\s*\\([^)]*\\b\(name)\\b[^)]*\\)\\s*in\\s+(.+)$",
                         "(?:let|var)\\s*\\([^)]*\\b\(name)\\b[^)]*\\)\\s*=\\s*(.+)$"].map { Pattern($0) }
            return code.split(separator: "\n").filter { $0.contains(name) }.map(String.init).flatMap { line in
                forms.compactMap { $0.matches(in: line).first?[1].trimmingCharacters(in: .whitespaces) }
            }
        }

        // MARK: - Reading the calls

        /// The calls that hand their text to the log unredacted: the log line is
        /// written behind them, where only the finished text is seen.
        static let doors = ["place.note(", "say("]

        private static let logger = Array("Logger.".utf8)
        private static let doorBytes = doors.map { Array($0.utf8) }

        /// The parenthesis of the log call that begins at `index`, nil when
        /// none does: `Logger.….…(` or one of the doors.
        private static func logCall(_ bytes: [UInt8], at index: Int) -> Int? {
            let first = bytes[index]
            guard first == logger[0] || doorBytes.contains(where: { $0[0] == first }),
                  index == 0 || !isNamePart(bytes[index - 1]) else { return nil }
            let rest = bytes[index...]
            if let door = doorBytes.first(where: { rest.starts(with: $0) }) { return index + door.count - 1 }
            guard rest.starts(with: logger) else { return nil }
            var open = index + logger.count
            while open < bytes.count, isNamePart(bytes[open]) || bytes[open] == UInt8(ascii: ".") { open += 1 }
            return open < bytes.count && bytes[open] == UInt8(ascii: "(") ? open : nil
        }

        /// The values the strings of each log call insert, a call read whole
        /// over as many lines as it takes.
        static func values(in code: String) -> [String] {
            let bytes = Array(code.utf8)
            var found: [String] = []
            var index = 0
            while index < bytes.count {
                if let open = logCall(bytes, at: index), let call = read(bytes, open: open) {
                    found += call.values
                    index = call.end
                }
                index += 1
            }
            return found
        }

        /// A byte of a letter beyond ASCII counts as part of a name.
        private static func isNamePart(_ byte: UInt8) -> Bool {
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
                 UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"), 0x80...: true
            default: false
            }
        }

        private enum Context { case code(Int), string, block }

        /// From the parenthesis at `open` to the one that closes it, through
        /// strings, multi-line strings and the values they insert.
        private static func read(_ bytes: [UInt8], open: Int) -> (end: Int, values: [String])? {
            let quote = UInt8(ascii: "\"")
            func isTriple(_ i: Int) -> Bool { i + 2 < bytes.count && bytes[i] == quote && bytes[i + 1] == quote && bytes[i + 2] == quote }
            var stack: [(context: Context, start: Int)] = [(.code(1), open)]
            var values: [String] = []
            var index = open + 1
            while index < bytes.count, let top = stack.last {
                let byte = bytes[index]
                switch top.context {
                case .code(let depth):
                    if isTriple(index) {
                        stack.append((.block, index))
                        index += 3
                        continue
                    }
                    if byte == quote {
                        stack.append((.string, index))
                    } else if byte == UInt8(ascii: "(") {
                        stack[stack.count - 1].context = .code(depth + 1)
                    } else if byte == UInt8(ascii: ")"), depth > 1 {
                        stack[stack.count - 1].context = .code(depth - 1)
                    } else if byte == UInt8(ascii: ")") {
                        stack.removeLast()
                        if stack.isEmpty { return (index, values) }
                        values.append(String(decoding: bytes[(top.start + 1)..<index], as: UTF8.self))
                    }
                case .string, .block:
                    if byte == UInt8(ascii: "\\"), index + 1 < bytes.count {
                        if bytes[index + 1] == UInt8(ascii: "(") { stack.append((.code(1), index + 1)) }
                        index += 2
                        continue
                    }
                    if case .block = top.context {
                        if isTriple(index) {
                            stack.removeLast()
                            index += 3
                            continue
                        }
                    } else if byte == quote {
                        stack.removeLast()
                    }
                }
                index += 1
            }
            return nil
        }

        // MARK: - The fences

        /// The hits that are no secret, counted per file and expression.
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
            "GPodderSync.swift: held <- try awaitsHandOver(account: account, stands: stands)": (1, "whether a hand-over is held, a yes or no"),
            "GPodderSync.swift: heldStands <- (try subs.awaitsHandOver(to: account), try stands.awaitsHandOver())": (1, "whether a hand-over is held, a yes or no"),
            "GPodderSync.swift: heldSubs <- (try subs.awaitsHandOver(to: account), try stands.awaitsHandOver())": (1, "whether a hand-over is held, a yes or no"),
            "FreeCatalogLoader.swift: AppStorageKeys.jamendoActive": (1, "the name of a setting"),
            "FreeCatalogStore.swift: key.rawValue": (2, "the name of a storage key, not a value"),
            "HostCourtesy.swift: group <- states.sorted(by: { $0.key < $1.key }) where state.asked + state.held > 0 {": (1, "the name of a group of hosts"),
            "JamendoLoader.swift: key": (1, "the name of a shelf"),
            "JamendoLoader.swift: shelfKey": (1, "the name of a shelf"),
            "JellyfinProvider.swift: AppStorageKeys.jellyfinActive": (1, "the name of a setting"),
            "KeychainStore.swift: cleared <- KeychainCalls.current.delete(place as CFDictionary)": (1, "the number the keychain answered"),
            "KeychainStore.swift: LogId.of(key)": (4, "the name of a keychain entry, not its content; the one of a server's headers holds its address, which `LogId` hides"),
            "KeychainStore.swift: status <- KeychainCalls.current.copy(query as CFDictionary)": (5, "the number the keychain answered"),
            "LibraryView.swift: AppStorageKeys.absPodcastsActive": (1, "the name of a setting"),
            "LibraryView.swift: AppStorageKeys.audiobooksTabEnabledValue": (1, "the name of a setting"),
            "LibraryView.swift: AppStorageKeys.musicTabEnabledValue": (1, "the name of a setting"),
            "LibraryView.swift: AppStorageKeys.podcastsTabEnabledValue": (1, "the name of a setting"),
            "LibraryView.swift: AppStorageKeys.radioTabEnabledValue": (1, "the name of a setting"),
            "LibraryView.swift: AppStorageKeys.rssActive": (1, "the name of a setting"),
            "AuthViewModel.swift: another <- switched || (open && queue.leftAccounts.persons(at: formerAddress).contains {": (1, "whether another person signed in, a yes or no"),
            "MaerSyncCarriers.swift: access.baseURL.host ?? \"-\"": (1, "the host of the own service, public by an earlier decision"),
            "MaerSyncCarriers.swift: family <- [(playlistsFamily, Self.playlistsMirrorKey, Self.playlistsPendingKey),": (1, "the kind of a document, a fixed word"),
            "MaerSyncCarriers.swift: foreignKinds <- read.foreign.keys.sorted().joined(separator: \",\")": (1, "the names of kinds a newer build wrote"),
            "MaerSyncCarriers.swift: stored <- try await transport.fetch(kind: family.kind, scope: scope, access: access)?.etag": (2, "the version tag of a document"),
            "MaerSyncSignIn.swift: back.access.rawValue": (1, "a read-back word of the one item of the access: gone, stands or unknown"),
            "MaerSyncSignIn.swift: back.feedKey.rawValue": (1, "a read-back word: gone, stands or unknown"),
            "MaerSyncSignIn.swift: back.token.rawValue": (1, "a read-back word: gone, stands or unknown"),
            "MaerSyncSignIn.swift: salt.form.rawValue": (1, "the form the service reported, a word, not the salt"),
            "PlayerViewModel.swift: index <- localTrackFiles.sorted(by: { $0.key < $1.key }) where tracks.indices.contains(index) {": (15, "the index of a track"),
            "PlaylistCarrier.swift: self.blobKey": (1, "the name of a storage key, not a value"),
            "PocketCastsClient.swift: status <- try await wire(request(url, json: json, token: token))": (1, "an HTTP status"),
            "PodcastRefreshService.swift: granted <- await requestAuthorization()": (1, "whether notifications are allowed"),
            "PodcastImport.swift: column <- [(\"FeedItems\", \"feed\", itemCols), (\"FeedMedia\", \"feeditem\", mediaCols)]": (1, "the name of a column the reader looks for"),
            "PodcastImport.swift: table <- [(\"FeedItems\", \"feed\", itemCols), (\"FeedMedia\", \"feeditem\", mediaCols)]": (3, "the name of a table the reader looks for"),
            "PodcastSubscriptions.swift: entry <- feedsNotFollowed[feedKey] else { return nil }": (2, "the caller's name, a parameter; the definition followed is another entry of the file"),
            "PodcastSubscriptions.swift: feed": (1, "a count of episodes, or unasked or failed"),
            "PodcastSubscriptions.swift: summary <- result.summary(read: feeds.count, states: library.states.count)": (1, "the import's summary, numbers and a truth value, no address"),
            "ResolutionCacheStore.swift: key": (1, "the name of a storage key, not a value"),
            "PodcastSubscriptions.swift: FeedRefusal.isLasting(record)": (1, "a truth value"),
            "PodcastSubscriptions.swift: freshLine <- PodcastIdentity.addressLine(fresh.feedURL)": (3, "a feed address, hashed"),
            "PodcastSubscriptions.swift: group.feedEpisodes": (1, "a count"),
            "PodcastSubscriptions.swift: heldLine <- PodcastIdentity.addressLine(held.feedURL)": (3, "a feed address, hashed"),
            "PodcastSubscriptions.swift: line <- PodcastIdentity.keyCensus(shows.map(\\.feedURL)).line(shows: shows.count)": (1, "counts of the feed keys, no address"),
            "PodcastSubscriptions.swift: measured <- PodcastIdentity.addressLine(show.feedURL)": (2, "a feed address, hashed"),
            "PodcastSubscriptions.swift: oldest <- group.oldestInFeed.map { Date(timeIntervalSince1970: $0 / 1000).formatted(.iso8601.year().month().day()) } ?? \"none\"": (1, "a date"),
            "PodcastSubscriptions.swift: outcome <- await follow(urlString: offer.feedURL, notesCloud: notesCloud, isSingleUserAct: true,": (1, "the outcome of following, a word"),
            "PodcastSubscriptions.swift: reason <- self.feedsNotFollowed[key]?.reason.rawValue ?? \"none\"": (1, "the reason of a refusal, a word"),
            "PodcastsView.swift: mode <- AppStorageKeys.string(PodcastTileCount.storageKey) ?? \"nil\"": (1, "the value of a setting, a mode"),
            "RadioModels.swift: key": (1, "the name of a storage key, not a value"),
            "SealedFeedAddress.swift: left <- read.closed + read.keyUnreadable + read.newer + read.damaged": (1, "a count"),
            "SealedFeedAddress.swift: read.keyUnreadable": (1, "a count"),
            "SecondaryShelf.swift: source.key": (1, "the name of a shelf"),
            "SharedLinkOpener.swift: source.key": (1, "the name of a source"),
            "ShellacSection.swift: area.key": (1, "the name of a shelf"),
            "StandCarrier.swift: readBack <- cloud.dictionary(forKey: Self.blobKey)?.count ?? -1": (1, "a count"),
            "StandCarrier.swift: Self.blobKey": (2, "the name of a storage key, not a value"),
            "StandMirror.swift: removed <- unnamed > 0 ? 0 : try await store.remove(itemIds: held.subtracting(entries.keys))": (1, "a count"),
            "StatsCarrier.swift: key": (1, "the name of a storage key, not a value"),
            "SyncQueue.swift: held <- account.map { HeldStands(defaults: defaults).keep([(itemId: itemId, update: update, account: $0)]) } ?? false": (2, "whether the stand was laid down, a yes or no"),
            "SubsonicProvider.swift: AppStorageKeys.subsonicActive": (1, "the name of a setting"),
            "UserChoiceCloudSync.swift: LogId.of(key)": (9, "the name of a storage key, not a value; the ones that name a title or a station carry its id, which `LogId` writes without an address"),
            "UserChoiceCloudSync.swift: family <- UserChoiceCatalog.family(ofCloudKey: key) ?? \"none\"": (1, "the prefix of a family of choices, never what follows it (the line of a dropped seed named the whole key, a search term with it, until 07.12.2026)"),
            "UserChoiceCloudSync.swift: keys.map(LogId.of).joined(separator: \" \")": (1, "the names of storage keys, not values; the id in one is written without an address"),
        ]

        /// Lines that show a secret: a value itself, through a local constant or
        /// a sentence built before, without a privacy, over several lines, and
        /// under a mask that leaves the path readable.
        static let offenders: [String] = [
            "let x = access.token\nLogger.library.notice(\"t=\\(x, privacy: .public)\")",
            "let title = show.title.isEmpty ? show.feedURL : show.title\nLogger.gpodder.warning(\"title=\\(title, privacy: .public)\")",
            "let line = \"p=\\(password)\"\nLogger.library.notice(\"\\(line, privacy: .public)\")",
            "Logger.library.notice(\"t=\\(access.token, privacy: .public)\")",
            "Logger.library.notice(\"k=\\(apiKey, privacy: .public)\")",
            "Logger.library.notice(\"k=\\(apiToken)\")",
            "Logger.library.notice(\"k=\\(apiToken, privacy: .auto)\")",
            "Logger.library.notice(\n    \"t=\\(access.token, privacy: .public)\")",
            "Logger.library.notice(\"\"\"\n    a \"b\" t=\\(access.token, privacy: .public)\n    \"\"\")",
            "Logger.rss.notice(\"f=\\(PodcastIdentity.maskedFeedURL(feedURL), privacy: .public)\")",
            "Logger.rss.notice(\"f=\\(PodcastIdentity.shownFeedAddress(feedURL), privacy: .public)\")",
            "place.note(\"RUN show=\\(show.id) f=\\(show.feedURL)\")",
            "say(\"import: t=\\(access.token)\")",
            "self.say(\n    \"import: t=\\(access.token)\")",
        ]

        @Test("no log line shows a secret; the harmless hits are the stock, each with its reason")
        func everySourceIsRead() throws {
            #expect(Self.stock.values.allSatisfy { !$0.reason.isEmpty })
            try Fence.stock(Tree.shared.sources(), keyed: Self.stock.mapValues(\.count), offenders: Self.offenders.map { TreeFile.planted($0) }) { file in
                Dictionary(Self.hits(in: file).map { ("\(file.name): \($0)", 1) }, uniquingKeysWith: +)
            }
        }

        @Test("a redacted value, a plain one and the harmless forms are no hit")
        func whatIsNoHit() {
            for inserted in ["access.token, privacy: .private", "access.token, privacy: .private(mask: .hash)",
                             "access.token, privacy: .sensitive", "attempt, privacy: .public",
                             "LogAddress.of(feedURL), privacy: .public",
                             "feeds.count", "self.access != nil, privacy: .public"] {
                #expect(Self.hits(in: .planted("Logger.library.notice(\"t=\\(\(inserted))\")")).isEmpty, "\(inserted)")
            }
            // A longer name is another call.
            for call in ["essay(", "market_place.note(", "place.notes("] {
                #expect(Self.hits(in: .planted("\(call)\"t=\\(access.token)\")")).isEmpty, "\(call)")
            }
        }

        @Test("print, debugPrint, NSLog and os_log stand nowhere in the app")
        func theOtherLogsAreForbidden() throws {
            try Fence.eachFile(Tree.shared.sources(), offenders: ["print(\"t\")", "debugPrint(x)", "NSLog(\"%@\", token)", "os_log(\"%@\", token)"]
                .map { TreeFile.planted($0) }) { file in Self.otherLogs.matches(in: file.code).map { $0[0] } }
            #expect(!Self.otherLogs.isFound(in: "let blueprint(x)\nsprint(y)\nfootprint(z)"))
        }

        /// `maskedFeedURL` is the form the identity of a show is hashed from; it
        /// is neither shown nor logged.
        static let maskStock: [String: (count: Int, reason: String)] = [
            "PodcastIdentity.swift": (3, "its declaration, the identity hashed from it, and the shown form that masks through it"),
        ]

        @Test("the mask of the query is called only where the identity is made and the shown form built")
        func theMaskStaysInTheIdentity() throws {
            try Fence.stock(Tree.shared.sources(), Self.maskStock.mapValues(\.count),
                            offenders: [.planted("Text(PodcastIdentity.maskedFeedURL(url))")]) { $0.count(of: "maskedFeedURL(") }
        }
    }
}
