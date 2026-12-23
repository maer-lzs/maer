// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import TreeReader

extension SourceFences {
    /// A view asks which item, which cover and which source an id has of the
    /// router in its environment (`\.itemRouter`), never of the session by name.
    /// Code outside a view takes the router as a parameter with the live one as
    /// default.
    @Suite struct IdQuestionDoorFenceTests {
        /// The questions the router answers, in the session's own words.
        static let questions = ["libraryItem(forId:", "coverURL(forItemId:", "provider(for:",
                                "playableItem(forId:", "resolve(forId:"]

        /// The door itself translates to the session; that is its job.
        static let door = "Sources/Views/ItemRouterEnvironment.swift"

        @Test("no view asks the session by name for the title, the cover or the source of an id")
        func noViewAsksTheSessionForAnId() throws {
            try Fence.eachFile(Tree.shared.files(in: ["Sources/Views"]).filter { $0.path != Self.door }, offenders: [
                .planted("let s = AppSession.shared\nlet x = s.coverURL(forItemId: id)"),
                .planted("@ObservedObject private var session = AppSession.shared\nsession.provider(for: id)"),
                .planted("AppSession.shared\n    .resolve(forId: id, carried: nil)"),
                .planted("AppSession.shared // why\n    .coverURL(forItemId: id)"),
                .planted("let u = \"https://x\"; AppSession.shared.provider(for: id)"),
            ] + Self.questions.map { TreeFile.planted("AppSession.shared.\($0) id)") }) { SessionReads.found(Self.questions, in: $0) }
            #expect(SessionReads.found(Self.questions, in: .planted("let music = AppSession.shared.musicProvider\nmusic.libraryItem(forId: id)")).isEmpty)
            #expect(SessionReads.found(Self.questions, in: .planted("// AppSession.shared.libraryItem(forId: id)")).isEmpty)
        }

        @Test("the door answers every question from the session")
        func theDoorAnswersEveryQuestion() throws {
            let door = try Tree.shared.file(Self.door)
            Fence.eachFile([door], offenders: Self.questions.map { door.replacing($0, with: "gone(") }) { file in
                Self.questions.filter { SessionReads.count(of: [$0], in: file) == 0 }.map { "\($0) is not asked" }
            }
        }
    }
}
