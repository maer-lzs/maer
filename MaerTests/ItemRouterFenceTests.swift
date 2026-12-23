// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
@testable import Maer

/// GOAL 3.0 point 3, second slice: the address of a cover is ASKED for,
/// not built by oneself. The STOCK carries most of it: which surfaces still
/// ask the session for a cover address themselves, per file, with a reason.
///
/// In addition a statement about the setting sites, but for a different reason
/// than with the network value. There it held the CORRECTNESS (a forgotten
/// pass-along would have stayed silent); here a forgotten pass-along is
/// harmless, because the default value is the real router. Here it holds the
/// COST: `ItemRouter` carries a closure and is therefore not
/// comparable. Whoever sets it in a `body` builds a new value on every pass
/// that SwiftUI cannot recognize as equal, and all
/// readers below are re-evaluated. As long as only the default value applies,
/// nothing is ever compared and nothing invalidated.
struct ItemRouterFenceTests {
    @Test("The default value is the REAL router, a forgotten pass-along breaks nothing")
    func theDefaultIsTheRealRouter() {
        // Unlike with the network value there would be no harmless substitute here:
        // a router that knows nothing returns no address, and images
        // would silently stay away. That is why the default is the real one, as with
        // the environment actions of SwiftUI itself.
        let fromEnvironment = EnvironmentValues().itemRouter
        // The default value ANSWERS. The case needs an id whose
        // provider answers WITHOUT session state, otherwise it checks nothing:
        // a radio id would give nil here, because during the run nobody knows the
        // station, and `nil == nil` would pass an empty
        // substitute router too. An archive id derives the address PURELY from
        // the id.
        let derived = fromEnvironment.coverURL("\(FreeCatalog.archivePrefix)beispielwerk")
        #expect(derived != nil)
        #expect(derived?.absoluteString.contains("beispielwerk") == true)
        // And the rule of the session still applies: an id from an
        // unknown namespace gets no address (the protection that ended the
        // 404 storm).
        #expect(fromEnvironment.coverURL("quatsch:42") == nil)
        // Being replaceable IS the gain of this slice, so it stands as a
        // case: a substituted router answers differently, and an
        // empty one fails at the first assertion.
        let stub = ItemRouter(coverURL: { _ in URL(string: "https://example.org/x.jpg") })
        #expect(stub.coverURL("egal")?.host() == "example.org")
        let empty = ItemRouter(coverURL: { _ in nil })
        #expect(empty.coverURL("\(FreeCatalog.archivePrefix)beispielwerk") == nil)
    }
}
#endif
