// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Two calls inside the player's coordinator that a case cannot hold to
    /// one place from outside.
    @Suite struct CoordinatorFenceTests {
        static let coordinator = "Sources/ViewModels/PlayerCoordinator.swift"

        /// The exit asks the origin before it speaks; a way that sets the
        /// sentence itself shows an error for an open nobody asked for.
        @Test("the coordinator sets the sentence of a failed open in one place")
        func theSentenceIsSetInOnePlace() throws {
            let file = try Tree.shared.file(Self.coordinator)
            Fence.eachFile([file], offenders: [
                file.appending("\nloadError = String(localized: \"x\")"),
                file.appending("\nself.loadError = \"x\""),
                file.replacing("loadError = sentence", with: "loadError = nil"),
            ]) { file in
                let set = file.squeezed.matches(of: #/loadError = ([^ ;}]+)/#).map { String($0.output.1) }.filter { $0 != "nil" }
                return set == ["sentence"] ? [] : ["set to \(set)"]
            }
        }

        /// The ladder of the standby title is private and reads the app's own
        /// subscriptions; what the fetch does is held by `ItemNotHereTests`.
        @Test("the ladder of the standby title takes the episode its fetch of the feed found")
        func theLadderTakesTheFetchedEpisode() throws {
            let file = try Tree.shared.file(Self.coordinator)
            let call = "fetched = await Self.fetchedEpisode(lastId, showId: showId, from: url, into: subscriptions)"
            Fence.eachFile([file], offenders: [
                file.replacing(call, with: "fetched = nil"),
                file.replacing(call, with: "_ = " + call.dropFirst("fetched = ".count)),
                file.appending("\nlet other = await Self.fetchedEpisode(id, showId: id, from: url, into: subscriptions)"),
            ]) { file in
                let calls = file.squeezed.components(separatedBy: ".fetchedEpisode(").count - 1
                let ladder = SwiftFunctions.all(in: file.squeezed).first { $0.name == "standbyLadder" }?.body ?? ""
                return calls == 1 && ladder.contains(call) ? [] : ["\(calls) calls, or the ladder does not take the result"]
            }
        }
    }
}
