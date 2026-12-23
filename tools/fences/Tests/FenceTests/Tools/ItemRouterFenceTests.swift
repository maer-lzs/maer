// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import TreeReader

extension SourceFences {
    /// The address of a cover and what stands behind an id are asked of the router
    /// in the environment, not of the session. Nobody sets the router in the
    /// app: it carries closures and cannot be compared, so set in a `body` it is
    /// a new value on every pass and every reader below is evaluated anew.
    @Suite struct ItemRouterFenceTests {
        /// The questions of the router, as they are named on the session.
        static let questions = ["coverURL", "libraryItem", "playableItem", "provider(", "resolve("]

        @Test("no view asks the session what the router answers")
        func theRouterIsAsked() throws {
            try Fence.stock(Tree.shared.files(in: ["Sources/Views"]), [:],
                            offenders: Self.questions.map { TreeFile.planted("let u = AppSession.shared.\($0)") }) { file in
                Self.questions.reduce(0) { $0 + file.count(of: "AppSession.shared.\($1)") }
            }
            #expect(TreeFile.planted("// was AppSession.shared.coverURL(forItemId:)").count(of: "AppSession.shared.coverURL") == 0)
        }

        @Test("nobody sets the router in the app")
        func nobodyHandsTheRouterDown() throws {
            try Fence.eachFile(Tree.shared.sources(), offenders: [
                .planted("content.environment(\\.itemRouter, ItemRouter())"), .planted("content\n    .environment( \\.itemRouter, router)"),
            ]) { file in
                file.dense.contains(".environment(\\.itemRouter") ? ["sets the router; make it comparable first, or hold it outside the body"] : []
            }
        }
    }
}
