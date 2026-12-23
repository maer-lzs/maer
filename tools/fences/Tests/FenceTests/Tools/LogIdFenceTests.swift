// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// A public line of the log names a title only through `LogId.of`, the one
    /// place that decides whether an id can be read: an episode without a guid
    /// is named by its audio address, and that can carry the access of a
    /// private feed. An address goes through `LogAddress.of`, the title of a
    /// show through `OutwardShowTitle.withoutAddress`, since a feed without a
    /// title is named by its own address.
    ///
    /// The limit: a value is known by its name, or by the one its local name
    /// was given from. One that is called otherwise passes unless `otherNames`
    /// lists it, and one built into a sentence in another function unless
    /// `texts` does.
    @Suite struct LogIdFenceTests {
        private static let mark = Pattern(#",\s*privacy:\s*\.public\b"#)
        private static let plainMark = ", privacy: .public"

        /// The calls that make a value fit for the log, or name nothing of it.
        /// Each is taken out whole before the rest of the value is read.
        private static let safe = ["LogId.of(", "LogAddress.of(", "OutwardShowTitle.withoutAddress(", "CoverTrace.line(",
                                   "ItemNamespace.of(", "WholeNumber.logged(", "PodcastIdentity.stableHash(",
                                   "PodcastIdentity.addressLine("]
        /// The same for a list, and what is only a number, a host or a yes or no.
        private static let harmless = Pattern(#"[\w.?!$]+(?:\.map\(LogId\.of\)|\.(?:count|hashValue|isEmpty|host)\b| [!=]= nil\b)"#)

        private static let id = Pattern(#"(?<![A-Za-z0-9_])(?:[a-z]\w*(?:Ids?|IDs?)|ids?|guids?|uuid)(?![\w(:])"#)
        private static let address = Pattern(#"(?<![A-Za-z0-9_])(?:[a-z]\w*(?:URLs?|Url)|urls?|absoluteString)(?![\w(:])"#)
        private static let title = Pattern(#"(?:^|\.)\w*[tT]itle(?:\s*\?\?.*)?$"#)

        /// The right side of a name that is an id and nothing else, also behind
        /// the prefix of a key and behind a `??`: `activeItem?.id`,
        /// `prefix + station.id`, `identifier(of: itemId) ?? itemId`.
        private static let wholeId = Pattern(#"^(?:[\w.?!]+ \+ |.*\?\?\s*)?(?:[\w?!]+\.)*(?:[a-z]\w*(?:Id|ID)|id|guid)(?:\s*\?\?.*|\s*\{|\s+else\b.*)?$"#)
        /// The form for the eyes of the person, which keeps a query it does not know.
        private static let shown = "shownFeedAddress("
        /// A bare name, with or without a word for its absence.
        private static let bareName = Pattern(#"^([A-Za-z_]\w*)(?:\s*\?\?.*)?$"#)

        /// The names under which a file holds an id that its name does not say.
        static let otherNames: [String: Set<String>] = [
            "PodcastServerSave.swift": ["new"],
            "PlayerCoordinator.swift": ["target"],
        ]

        /// The values a file hands to the log readable: every one marked public,
        /// whatever the logger is called, and every one without a word on its
        /// privacy in a log call or in a text for a door of the log.
        static func readable(in file: TreeFile) -> [String] {
            let code = mark.replacing(in: file.code, with: plainMark)
            var found: [String] = []
            var from = code.startIndex
            while let end = code.range(of: plainMark, range: from..<code.endIndex) {
                found.append(value(before: end.lowerBound, in: code) ?? "id")
                from = end.upperBound
            }
            return found + LogSecretFenceTests.values(in: code).map(LogSecretFenceTests.split).filter { $0.privacy.isEmpty }.map(\.expression)
        }

        /// The value between its opening and `end`; nil when none opens, which
        /// `readable` turns into a finding.
        private static func value(before end: String.Index, in code: String) -> String? {
            var depth = 0
            var index = end
            while index > code.startIndex {
                index = code.index(before: index)
                if code[index] == ")" {
                    depth += 1
                } else if code[index] == "(" {
                    if depth == 0 {
                        return code[code.index(after: index)..<end].split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    }
                    depth -= 1
                }
            }
            return nil
        }

        /// What is left of a value once its safe calls are out.
        static func rest(of value: String) -> String {
            var left = value
            for call in safe {
                while let start = left.range(of: call) {
                    let open = left.index(before: start.upperBound)
                    let bytes = Array(left[open...].utf8)
                    guard let close = SwiftBrackets.closing(bytes, from: 0) else { break }
                    left = "\(left[..<start.lowerBound])safe\(String(decoding: bytes[(close + 1)...], as: UTF8.self))"
                }
            }
            return harmless.replacing(in: left, with: "safe").trimmingCharacters(in: .whitespaces)
        }

        static func hits(in file: TreeFile) -> [String] {
            let code = file.code
            guard code.contains("privacy:") || LogSecretFenceTests.doors.contains(where: { code.contains($0) }) else { return [] }
            let others = otherNames[file.name] ?? []
            var sources: [String: String?] = [:]
            return readable(in: file).compactMap { value in
                let rest = Self.rest(of: value)
                if id.isFound(in: rest) || address.isFound(in: rest) || title.isFound(in: rest) || rest.contains(shown) || others.contains(rest) {
                    return value
                }
                guard let name = bareName.matches(in: rest).first?[1], name != "safe" else { return nil }
                if sources[name] == nil {
                    sources[name] = .some(LogSecretFenceTests.definitions(of: name, in: code).first {
                        wholeId.isFound(in: Self.rest(of: $0)) || $0.contains(Self.shown)
                    })
                }
                return sources[name].flatMap { $0 }.map { "\(value) <- \($0)" }
            }
        }

        /// Values that name no title and no address that can carry an access.
        static let stock: [String: (count: Int, reason: String)] = [
            "Artwork.swift: parts.title": (1, "the title of a cover the app draws for a recording of a catalogue"),
            "CatalogShuffle.swift: sourceTitle": (1, "the name of a catalogue"),
            "DownloadManager.swift: url.lastPathComponent": (1, "the name of a downloaded file on the device, its place in the list"),
            "GutenbergWorks.swift: id": (9, "the number of a book of Project Gutenberg"),
            "MusicUnion.swift: source.providerId": (2, "the fixed name of a source"),
            "NavigationBarNudge.swift: expectedTitle": (2, "the title of a tab"),
            "PlayerCoordinator.swift: claim.deviceId.prefix(8)": (1, "a device, by the first signs of its random id"),
            "PlayerCoordinator.swift: self.isChangingTitle": (1, "a yes or no"),
            "PodcastDirectory.swift: genreId.map(String.init) ?? \"-\"": (1, "the number of a genre"),
            "PodcastRecommendationsStore.swift: genreId": (2, "the number of a genre"),
            "PodcastRecommendationsStore.swift: genreIds.map(String.init).joined(separator: \"|\")": (1, "the numbers of genres"),
        ]

        /// Lines with one value inserted, each a form that has to be seen.
        static let inserted: [String] = [
            "itemId, privacy: .public", "self.item?.id ?? \"-\", privacy: .public", "episode.guid, privacy: .public",
            "stationID, privacy: .public", "String(describing: itemId), privacy: .public",
            // A safe call says nothing about what stands beside it.
            "LogId.of(a.id) + b.id, privacy: .public", "ItemNamespace.of(itemId) ?? itemId, privacy: .public",
            // The id is not at the end of the value.
            "itemId.prefix(80), privacy: .public", "item.id.lowercased(), privacy: .public", "item.id + \" x\", privacy: .public",
            "playing ? item.id : \"-\", privacy: .public", "itemId!, privacy: .public",
            // Lists, and an id under its other name.
            "itemIds.joined(separator: \",\"), privacy: .public", "Array(ids), privacy: .public", "uuid, privacy: .public",
            // Other spellings of the mark.
            "itemId, align: .left(columns: 9), privacy: .public", "itemId,privacy:.public", "itemId,\n    privacy: .public",
            "\n    itemId, privacy: .public",
            // Addresses and titles.
            "url.absoluteString, privacy: .public", "episode.audioURL, privacy: .public",
            "PodcastIdentity.shownFeedAddress(norm), privacy: .public",
            "show.title, privacy: .public", "offer.showTitle, privacy: .public", "title, privacy: .public", "held?.title ?? \"-\", privacy: .public",
        ]

        static let offenders: [TreeFile] = inserted.map { .planted("Logger.library.notice(\"x \\(\($0))\")") } + [
            // Another logger, and a door the finished text goes through.
            .planted("log.error(\"x \\(itemId, privacy: .public)\")"),
            .planted("place.note(\"x show=\\(show.id)\")"),
            // One step back through a local name.
            .planted("let held = activeItem?.id\nLogger.player.notice(\"x \\(held ?? \"-\", privacy: .public)\")"),
            .planted("let key = UserChoiceCatalog.hiddenPrefix + id\nLogger.library.error(\"x key=\\(key, privacy: .public)\")"),
            .planted("let name = FreeCatalog.archiveIdentifier(of: itemId) ?? itemId\nLogger.library.error(\"x \\(name, privacy: .public)\")"),
            .planted("let shown = PodcastIdentity.shownFeedAddress(feed)\nLogger.rss.notice(\"x \\(shown, privacy: .public)\")"),
            // The place asked for one id says nothing about the next.
            .planted("Logger.library.notice(\"\\(LogId.of(first), privacy: .public) \\(second.id, privacy: .public)\")"),
            // A name only the list knows.
            .planted("Logger.library.notice(\"x \\(new, privacy: .public)\")", at: "Sources/Planted/PodcastServerSave.swift"),
        ]

        @Test("a public line of the log names a title and an address only through their one place")
        func everySourceIsRead() throws {
            #expect(Self.stock.values.allSatisfy { !$0.reason.isEmpty })
            try Fence.stock(Tree.shared.shipped(), keyed: Self.stock.mapValues(\.count), offenders: Self.offenders) { file in
                Dictionary(Self.hits(in: file).map { ("\(file.name): \($0)", 1) }, uniquingKeysWith: +)
            }
        }

        @Test("a value through its place, a redacted one, a namespace, a host and a count are no hit")
        func whatIsNoHit() {
            for inserted in ["LogId.of(itemId), privacy: .public", "LogId.of(self.item?.id ?? \"-\"), privacy: .public",
                             "keys.map(LogId.of).joined(separator: \" \"), privacy: .public",
                             "itemId, privacy: .private(mask: .hash)", "itemId, privacy: .private",
                             "ItemNamespace.of(itemId) ?? \"-\", privacy: .public", "itemIds.count", "kind, privacy: .public",
                             "PodcastIdentity.stableHash(group.id), privacy: .public",
                             "LogAddress.of(url.absoluteString), privacy: .public", "url.host ?? \"-\", privacy: .public",
                             "info?.imageURL == nil ? \"none\" : \"server\", privacy: .public",
                             "OutwardShowTitle.withoutAddress(show.title), privacy: .public"] {
                let line = TreeFile.planted("Logger.library.notice(\"x \\(\(inserted))\")")
                #expect(Self.hits(in: line).isEmpty, "\(inserted)")
            }
            #expect(Self.hits(in: .planted("// Logger.library.notice(\"x \\(itemId, privacy: .public)\")")).isEmpty)
        }

        /// The functions that build a text for the log out of ids: no privacy
        /// stands beside the id there.
        static let texts: [(path: String, head: String, broken: (old: String, new: String))] = [
            ("Sources/Views/PlayerSourceNavigation.swift", "var logged: String", ("LogId.of(id)", "id")),
            ("Sources/MaerApp.swift", "static func standing(routineId:", ("LogId.of($0)", "$0")),
        ]
        private static let insertion = Pattern(#"\\\(((?:[^()]|\([^()]*\))*)\)"#)

        @Test("a text built for the log names its ids and addresses through their one place")
        func theBuiltTextsAskThePlace() throws {
            for text in Self.texts {
                let file = try Tree.shared.file(text.path)
                try Fence.wholeSet([file], offenders: [file.replacing(text.broken.old, with: text.broken.new)]) { files in
                    guard let body = try files.at(text.path).declaration(text.head) else { return ["\(text.head) was not found"] }
                    let values = Self.insertion.matches(in: body).map { $0[1] }
                    return values.filter { Self.rest(of: $0) != "safe" } + (values.isEmpty ? ["\(text.head) names nothing"] : [])
                }
            }
        }
    }
}
