// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A view asks „which item, which cover, which source for this id" of the
/// router in its environment (`\.itemRouter`), never of the session by name.
/// The router is the one door that translates to `AppSession`; six places
/// walked past it, and a witness could not answer for them.
///
/// Code outside a view (a free function, a factory, a background run) takes
/// the router as a parameter with the live one as default.
struct IdQuestionDoorFenceTests {
    /// The questions the router answers, in the session's own words.
    nonisolated static let questions = ["libraryItem(forId:", "coverURL(forItemId:", "provider(for:",
                                        "playableItem(forId:", "resolve(forId:"]

    /// The door itself translates to the session; that is its job.
    static let door = "ItemRouterEnvironment.swift"

}
#endif
