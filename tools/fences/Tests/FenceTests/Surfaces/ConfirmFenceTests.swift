// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What takes a person's state on every device runs only out of a
    /// confirmation.
    @Suite struct ConfirmFenceTests {
        static let calls = ["markAllEpisodes(played: false)", ".delete(playlistId:"]
        static let questions = [".confirmationDialog(", ".asksBeforeDeletingPlaylist("]

        /// The code without the closures of the questions.
        static func outsideTheQuestions(_ code: String) -> String {
            // A card is handed what its own question runs.
            withoutTheQuestions(code.replacingOccurrences(of: "delete: { store.delete(playlistId:", with: "delete: {"))
        }

        private static func withoutTheQuestions(_ code: String) -> String {
            var rest = code
            for question in questions {
                while let start = rest.range(of: question) {
                    var index = start.upperBound
                    /// Past the bracket that closes what is open here.
                    func close(_ open: Character, _ end: Character) {
                        var depth = 1
                        while index < rest.endIndex, depth > 0 {
                            if rest[index] == open { depth += 1 }
                            if rest[index] == end { depth -= 1 }
                            index = rest.index(after: index)
                        }
                    }
                    close("(", ")")
                    if rest[index...].hasPrefix(" {") {
                        index = rest.index(index, offsetBy: 2)
                        close("{", "}")
                    }
                    rest.removeSubrange(start.lowerBound..<index)
                }
            }
            return rest
        }

        @Test("unplaying a whole show and deleting a playlist happen only behind their question")
        func whatTakesStateAsksFirst() throws {
            let files = try Tree.shared.sources().filter { file in
                file.path.hasPrefix("Sources/Views/") && Self.calls.contains { file.squeezed.contains($0) }
            }
            #expect(files.count >= 3, "the fence found only \(files.map(\.path))")
            let offenders = ["Button(\"All\") { markAllEpisodes(played: false) }",
                             ".confirmationDialog(\"Sure?\", isPresented: $asks) { Button(\"Yes\") {} } Button { store.delete(playlistId: id) }"]
                .map { TreeFile(path: "Sources/Views/X.swift", text: $0) }
            Fence.eachFile(files, offenders: offenders) { file in
                let open = Self.outsideTheQuestions(file.squeezed)
                return Self.calls.filter { open.contains($0) }.map { "\($0) runs without its question" }
            }
        }

        // MARK: Every caller that deletes a playlist

        /// A call that deletes a playlist, on the device or at a server, and
        /// the card's hold of what it was handed. The declarations and the
        /// question whether a card can delete are none.
        private static let delete = Pattern(#"(?:(?<!func )\b(?:delete\(playlistId:|deletePlaylist\()|\bsource\.delete\b(?! != nil))"#)

        static let deletes: [String: (count: Int, reason: String)] = [
            "MusicLibraryPages.swift asks": (1, "the menu of a Mär playlist's own page"),
            "MusicAlbumView.swift asks": (1, "the menu of a server playlist's page"),
            "PlaylistCard.swift asks": (1, "the menu of every card, over what the card was handed"),
            "PodcastFolderViews.swift asks": (1, "the menu of a folder of shows, with a question of its own"),
            "PlaylistCard.swift does not ask": (2, "what the two kinds of card are handed; the card's question above runs it"),
            "MaerPlaylists.swift does not ask": (3, "a folder whose last show left goes, there is nothing in it to ask about"),
            "MusicUnion.swift does not ask": (1, "hands on to the server of the playlist, below the surfaces"),
            "JellyfinProvider.swift does not ask": (1, "the call to the server, below the surfaces"),
            "SubsonicProvider.swift does not ask": (1, "the call to the server, below the surfaces"),
        ]

        @Test("every caller that deletes a playlist asks first, or is named with the reason it does not")
        func everyDeletedPlaylistIsAskedFor() throws {
            let files = try Tree.shared.sources()
            let question = ".asksBeforeDeletingPlaylist(isPresented: $showDeleteConfirm) {"
            let unasked = try ["Sources/Views/Music/PlaylistCard.swift", "Sources/Views/Music/MusicAlbumView.swift"].map {
                try files.at($0).replacing(question, with: ".task(id: showDeleteConfirm) {")
            }
            let planted: [TreeFile] = [
                .planted("Button(\"Delete\", role: .destructive) { store.delete(playlistId: id) }"),
                .planted("Button(\"Delete\") { Task {\n    try await music\n        .deletePlaylist(itemId: id)\n} }"),
                .planted("func perform() async throws { MaerPlaylists.shared.delete(playlistId: list.id) }", at: "Sources/Planted.swift"),
                // A question beside the call asks nothing about it.
                .planted("\(question) tidy() }\n.onTapGesture { store.delete(playlistId: id) }"),
            ]
            Fence.stock(files, keyed: Self.deletes.mapValues(\.count), offenders: unasked + planted) { file in
                let all = Self.delete.count(in: file.squeezed)
                guard all > 0 else { return [:] }
                let open = Self.delete.count(in: Self.withoutTheQuestions(file.squeezed))
                return ["\(file.name) asks": all - open, "\(file.name) does not ask": open].filter { $0.value > 0 }
            }
        }
    }
}
