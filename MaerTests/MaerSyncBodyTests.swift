// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The one door of the sign-in bodies lays a secret open at every depth. A
/// secret left standing in a list reached `JSONSerialization` as it was,
/// and that does not throw: it raises an Objective-C exception, and the app
/// ends. The witnesses ask `plain` itself, so the red case reports instead
/// of ending the suite.
struct MaerSyncBodyTests {
    @Test("a secret in a list comes out as its string")
    func aSecretInAListComesOut() {
        let plain = MaerSyncBody.plain([Secret("x")])
        #expect((plain as? [String]) == ["x"], "the secret stays standing in the list: \(type(of: plain))")
    }

    @Test("a secret in a field of a list comes out as its string")
    func aSecretInAFieldOfAListComesOut() {
        let plain = MaerSyncBody.plain(["rows": [["s": Secret("y")]] as [Any]] as [String: Any])
        let rows = (plain as? [String: Any])?["rows"] as? [[String: String]]
        #expect(rows == [["s": "y"]])
    }

    @Test("a secret in nested fields comes out as today")
    func aSecretInFieldsComesOut() throws {
        let data = try MaerSyncBody.json(["current": ["secret": Secret("z")] as [String: Any], "rounds": 3])
        let back = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect((back?["current"] as? [String: String]) == ["secret": "z"])
        #expect((back?["rounds"] as? Int) == 3)
    }
}
#endif
