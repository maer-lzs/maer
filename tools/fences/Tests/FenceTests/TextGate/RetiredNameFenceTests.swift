// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension TextGate {
    /// Names that left the app and must not come back, neither in the
    /// sources nor in the texts that describe them.
    @Suite struct RetiredNameFenceTests {
        /// Documents the stores kept before the rows, and what poured them.
        static let documents = [
            "library_cache.json", "pending_sync.json", "syncHistory.json", "lastchecked.json", "maer_playlists.json",
            "DownloadsMeta", "playback_context.json", "local_library.json", "play_queue.json", "podcast_queue.json",
            "podcast-listen-log.json", "listening_stats.json", "DocumentMigration", "settingAside", ".migrated\"",
        ]

        /// Markers and keys of one-time steps every device has behind it.
        static let steps = [
            "sourcesTwoQuestionsMigrated", "migrateMasterIfNeeded", "keychainAccessibilityMigrated", "keychainRetiredServicePurged",
            "radioLogoChainVersion", "radioLogoChainResults", "feedArtworkResults", "downloadExtensionRepairV2",
            "downloadDeepValidationV1", "migrateSynthesizedFlag", "formerStampKey", "legacyList", "legacyStatements",
            "premiumMarkedFeedsRemoved", "blockedFeedKeysRemoved",
        ]

        @Test("no source and no public text names a retired document or step")
        func noRetiredName() throws {
            let files = try Tree.shared.sources() + Tree.shared.files(PublicTexts.surface)
            let offenders = [TreeFile(path: "Sources/X.swift", text: "let a = \"play_queue.json\""), TreeFile(path: "README.md", text: "`legacyList`")]
            Fence.eachFile(files, offenders: offenders) { file in
                let code = file.code
                return (Self.documents + Self.steps).filter { code.contains($0) }.map { "names \($0)" }
            }
        }

        /// The one claim key every device shared. The one line allowed is the
        /// list of keys the user owns, where the name is a prefix that covers
        /// the key of each device.
        @Test("the shared claim key stands only in the list of the user's keys")
        func theSharedClaimKey() throws {
            Fence.eachFile(try Tree.shared.sources(), offenders: [TreeFile(path: "Sources/X.swift", text: "let key = \"playbackClaim\"")]) { file in
                file.codeLines
                    .filter { $0.contains("\"playbackClaim\"") && !(file.name == "DerivedStores.swift" && $0.contains("userOwnedPrefixes")) }
                    .map { $0.trimmingCharacters(in: .whitespaces) }
            }
        }

        private static let twoWords = Pattern(#"(?i)\buser name"#)

        /// The published sections of the changelog stay as they went out.
        @Test("the texts of the app write username in one word, as its fields do")
        func usernameIsOneWord() throws {
            let changelog = try Tree.shared.file("CHANGELOG.md")
            let unreleased = changelog.text.range(of: "\n## v").map { String(changelog.text[..<$0.lowerBound]) } ?? changelog.text
            let texts = try Tree.shared.files(StringCatalog.paths + PublicTexts.surface) + [TreeFile(path: changelog.path, text: unreleased)]
            let sources = try Tree.shared.shipped()
            let offenders = [TreeFile(path: "Sources/X.swift", text: "Text(\"Your user name\")"), .planted("two user names", at: "docs/privacy.md")]
            Fence.eachFile(sources + texts, offenders: offenders) { file in
                let text = file.path.hasSuffix(".swift") ? file.code : file.text
                return text.split(separator: "\n").filter { Self.twoWords.isFound(in: String($0)) }
                    .map { "writes user name: \($0.trimmingCharacters(in: .whitespaces).prefix(90))" }
            }
        }

        /// The stems of the app's identity before its name, put together so
        /// this file does not carry them.
        static let stems = ["de." + "lzs", "com.example." + "absplayer", "ABS" + "Player"]

        /// The lines that carry a stem. The store checklist keeps the history
        /// of the app id, and nothing else beside it.
        static func stemLines(in file: TreeFile) -> [String] {
            let id = stems[0] + "." + stems[2]
            return file.lines.enumerated().filter { _, line in
                let rest = file.name == "appstore.md" ? line.replacingOccurrences(of: id, with: "") : line
                return stems.contains(where: { rest.contains($0) }) && !line.contains("oldIdentityStemIsGone")
            }.map { "line \($0.offset + 1) carries an old stem" }
        }

        /// A file that is no text, an image or a project, is left out by its
        /// extension.
        @Test("no source, document or tool carries a stem of the old identity")
        func noOldStem() throws {
            let files = try Tree.shared.files(in: ["Sources", "docs", "tools"], extensions: ["swift", "md", "py", "sh", "json", "plist", "csv", "pbxproj", "xcscheme"])
            let checklist = try files.at("docs/appstore.md")
            let id = Self.stems[0] + "." + Self.stems[2]
            #expect(Self.stemLines(in: TreeFile(path: "docs/appstore.md", text: "id `\(id)` and `group.\(id)`")).isEmpty)
            Fence.eachFile(files, offenders: [checklist.appending("\nid `\(id)`, file `\(Self.stems[2]).entitlements`"),
                                              TreeFile(path: "docs/app-keys.md", text: "id `\(id)`")]) { Self.stemLines(in: $0) }
        }
    }
}
