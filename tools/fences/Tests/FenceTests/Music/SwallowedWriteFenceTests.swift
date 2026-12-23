// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// An action of the person that the server did not take is not done:
    /// no place drops the failure of a write, and every surface that keeps
    /// a refusal shows it.
    @Suite struct SwallowedWriteFenceTests {
        /// The writes of a music server, at the provider and at its client.
        /// A bookmark that is only cleaned up (`deleteBookmark`) is none of
        /// the person's actions and may fail quietly.
        static let writes = ["renamePlaylist", "deletePlaylist", "addSongs", "updatePlaylist", "removeSongs", "removePlaylistSongs",
                             "setStar", "star", "setFavorite", "sendAlbumFavourite", "setAlbumFavourite",
                             "createBookmark", "scrobble", "markPlayed"]

        @Test("no write to a music server drops its failure")
        func noWriteIsSwallowed() throws {
            let offender = TreeFile(path: "Sources/Views/X.swift", text: "try? await\n    music.renamePlaylist(itemId: id, newName: name)")
            try Fence.eachFile(Tree.shared.sources(), offenders: [offender]) { file in
                // `client.star(`, `client?.star(`, `source.music.star(`.
                file.squeezed.components(separatedBy: "try? await ").dropFirst().compactMap { rest in
                    let call = String(rest.prefix { $0.isLetter || $0.isNumber || "._?!".contains($0) })
                    guard rest.dropFirst(call.count).first == "(", let name = call.split(separator: ".").last.map(String.init),
                          Self.writes.contains(name) else { return nil }
                    return "a swallowed write: \(call)("
                }
            }
        }

        @Test("every view that keeps a refusal shows it in the one alert")
        func everyRefusalIsShown() throws {
            let offender = TreeFile(path: "Sources/Views/X.swift", text: "@State private var refused: ActionRefusal?")
            try Fence.eachFile(Tree.shared.files(in: ["Sources/Views"]), offenders: [offender]) { file in
                file.squeezed.components(separatedBy: "@State private var ").dropFirst().compactMap { rest in
                    let name = String(rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
                    guard rest.dropFirst(name.count).hasPrefix(": ActionRefusal?"),
                          !file.squeezed.contains(".actionFailedAlert($\(name))") else { return nil }
                    return "\(name) is kept and never shown"
                }
            }
        }

        @Test("every press that signs in at Mär Sync asks now, past the rest after a refusal")
        func everyPressAsksNow() throws {
            let offender = TreeFile(path: "Sources/Views/X.swift", text: "show(await MaerSyncSignIn.changePassword(address: a))")
            try Fence.wholeSet(Tree.shared.files(in: ["Sources/Views"]), offenders: [offender]) { files in
                ["perform(", "changePassword("].flatMap { call -> [String] in
                    // What stands before each call, with its file.
                    let before = files.flatMap { file in
                        file.squeezed.components(separatedBy: "await MaerSyncSignIn." + call).dropLast().map { (file.path, $0) }
                    }
                    return (before.isEmpty ? ["no view calls \(call)"] : [])
                        + before.filter { !$0.1.hasSuffix("LookupOccasion.deliberate { ") }
                        .map { "\($0.0): \(call) waits out the rest after a refusal" }
                }
            }
        }
    }
}
