// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// A played mark goes through one door when a person sets it, and through
    /// one question when it comes from elsewhere.
    @Suite struct PlayedMarkFenceTests {
        // MARK: The person marks a book

        @Test("no view writes a book's mark past the door")
        func noViewWritesTheMark() throws {
            let offenders = ["try await provider.updateProgress(itemId: id, currentTime: 0, duration: 0, isFinished: true)",
                             "await SyncQueue.shared.enqueue(itemId: id, currentTime: 0, duration: 0, isFinished: true)"]
            Fence.eachFile(try Tree.shared.files(in: ["Sources/Views"]),
                           offenders: offenders.map { TreeFile(path: "Sources/Views/X.swift", text: $0) }) { file in
                [".updateProgress(", "SyncQueue.shared.enqueue("].filter { file.code.contains($0) }.map { "writes with \($0)" }
            }
        }

        /// Every surface that marks a book, by path. The player's button
        /// takes the door through its model.
        static let doors = ["Sources/Views/BookDetailScreen.swift", "Sources/Views/BookGridComponents.swift",
                            "Sources/ViewModels/PlayerViewModel+Sync.swift"]
        static let playerButtons = ["Sources/Views/PlayerView.swift"]

        @Test("the detail page, the tile menu and the player mark a book through the one door")
        func everySurfaceTakesTheDoor() throws {
            let files = try Tree.shared.sources()
            let fourth = TreeFile(path: "Sources/Views/X.swift", text: "_ = await BookFinishMark.apply(entry, target: true)")
            let gone = try files.at("Sources/Views/BookDetailScreen.swift").replacing("BookFinishMark.apply(", with: "own(")
            let button = try files.at("Sources/Views/PlayerView.swift").replacing("markWithTheBookDoor(", with: "own(")
            Fence.wholeSet(files, offenders: [fourth, gone, button]) { files in
                func callers(_ call: String) -> [String] { files.filter { $0.code.contains(call) }.map(\.path).sorted() }
                let doors = callers("BookFinishMark.apply("), buttons = callers(".markWithTheBookDoor(")
                return (doors == Self.doors.sorted() ? [] : ["the door is called in \(doors)"])
                    + (buttons == Self.playerButtons ? [] : ["the player's door is called in \(buttons)"])
            }
        }

        /// The menu is closed when the answer comes, so its cell says the
        /// sentence; the call hands it out through `onRefused`.
        @Test("every surface that marks a book says the sentence of a refusal")
        func everyRefusalIsSaid() throws {
            let files = try Tree.shared.sources().filter { $0.code.contains("BookFinishMark.apply(") || $0.code.contains("onRefused:") }
            let dropped = TreeFile(path: "Sources/Views/X.swift", text: "_ = await BookFinishMark.apply(entry, target: true)")
            let silent = TreeFile(path: "Sources/Views/Y.swift", text: "BookContextMenu(entry: entry, onRefused: { refusal = $0 })")
            Fence.eachFile(files, offenders: [dropped, silent]) { file in
                var found: [String] = []
                if file.code.contains("BookFinishMark.apply("), !file.code.contains("if let reason = outcome.reason") {
                    found.append("drops the reason of a refusal")
                }
                if file.code.contains("onRefused: {"), !file.code.contains(".sentenceAlert(") {
                    found.append("takes the sentence and shows it nowhere")
                }
                return found
            }
        }

        // MARK: A mark that comes from elsewhere

        /// Who takes a title out of Up Next because it was heard, by path.
        /// The change of account replaces the whole stock and calls nothing.
        static let callers = [
            "Sources/ViewModels/BookFinishMark.swift": 1,           // the person marks a book
            "Sources/ViewModels/PlayerViewModel+Sync.swift": 1,     // the player marks the title it plays
            "Sources/Views/Podcasts/PodcastPlayState.swift": 1,     // the person marks an episode
            "Sources/Storage/PodcastListenLog.swift": 2,            // the stand carriers and gpodder, one door and its batch
            "Sources/Providers/PodcastSubscriptions.swift": 1,      // a foreign import
            "Sources/ViewModels/LibraryViewModel.swift": 1,         // the servers' book progress
            "Sources/Providers/ABSPodcastProvider.swift": 1,        // the Audiobookshelf episode progress
        ]
        /// The callers that act for the person at this device.
        static let ownMarks: Set = ["BookFinishMark.swift", "PlayerViewModel+Sync.swift", "PodcastPlayState.swift"]

        @Test("who takes a heard title out of Up Next is in the stock, and one that acts for elsewhere asks for the change")
        func everyCallerIsNamed() throws {
            let files = try Tree.shared.sources()
            let another = TreeFile(path: "Sources/Providers/X.swift", text: "upNext?.markedPlayed(ids)")
            let gone = try files.at("Sources/Providers/PodcastSubscriptions.swift").replacing(".markedPlayed(", with: ".drop(")
            let unasked = try files.at("Sources/Providers/ABSPodcastProvider.swift").replacing(".adopt(before:", with: ".take(")
            Fence.wholeSet(files, offenders: [another, gone, unasked]) { files in
                let counts = Dictionary(uniqueKeysWithValues: files.map {
                    ($0.path, $0.code.components(separatedBy: ".markedPlayed(").count - 1)
                })
                let unasked = files.filter { file in
                    file.code.contains(".markedPlayed(") && !Self.ownMarks.contains(file.name)
                        && !file.code.contains("HeardElsewhere.") && !file.code.contains(".adopt(before:")
                }.map { "\($0.path): takes out without asking for the change" }
                return StockDrift.findings(counts: counts, stock: Self.callers) + unasked
            }
        }

        /// What each sync hands on as its entries from before the round.
        static let befores = [
            "Sources/Networking/GPodderSync.swift": ["before: outcome.before)"],
            "Sources/Networking/PodcastCloudSync.swift": ["before: local)", "before: localArr.map"],
        ]

        @Test("a sync that reports what it brought names the entries from before the round")
        func everyRoundNamesItsBefore() throws {
            let files = try Tree.shared.sources().filter { $0.code.contains(".noteReconciled(") }
            let another = TreeFile(path: "Sources/Networking/X.swift", text: "log.noteReconciled(guids: ids, before: [:])")
            let after = try files.at("Sources/Networking/GPodderSync.swift").replacing("before: outcome.before)", with: "before: outcome.after)")
            Fence.eachFile(files, offenders: [another, after]) { file in
                let known = Self.befores[file.path] ?? []
                return file.codeLines.filter { line in
                    line.contains(".noteReconciled(") && !known.contains { line.contains($0) }
                }.map { "hands on other entries than those from before: \($0.trimmingCharacters(in: .whitespaces))" }
            }
        }
    }

    /// The sentence of a refused download, with a number behind it.
    @Suite struct DownloadTextFenceTests {
        @Test("the sentence of a failed download is in German as chosen, and in Spanish, French and Italian")
        func theSentenceIsTranslated() throws {
            let key = "Download failed."
            let file = try Tree.shared.file("Sources/Localizable.xcstrings")
            let other = file.replacing("\"Download fehlgeschlagen.\"", with: "\"Laden ging nicht.\"")
            let missing = file.replacing("\"\(key)\"", with: "\"Another sentence.\"")
            try Fence.eachFile([file], offenders: [other, missing]) { file in
                let own = try StringCatalog.values(of: file).filter { $0.key == key && $0.part.isEmpty }
                func text(_ language: String) -> String { own.first { $0.language == language }?.text ?? "" }
                return (text("de") == "Download fehlgeschlagen." ? [] : ["other German words: \(text("de"))"])
                    + ["es", "fr", "it"].filter { text($0).isEmpty || text($0) == key }.map { "\($0) is not translated" }
            }
        }
    }
}
