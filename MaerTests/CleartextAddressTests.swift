// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A source reached over plain http across the open internet says so, and
/// a sign-in there asks first; inside a home network or a mesh both stay
/// silent.
struct CleartextAddressTests {
    typealias Reach = CleartextAddress.Reach

    /// Every row the rule is held to.
    static let table: [(String, Reach)] = [
        // Encrypted: https, and no scheme, which reads as https.
        ("https://music.example.com", .encrypted), ("music.example.com:4533", .encrypted),
        ("https://192.168.1.2", .encrypted), ("HTTPS://nas.local", .encrypted),
        // The private ranges, link-local, loopback.
        ("http://192.168.1.2:4533", .privateOrMesh), ("http://10.0.0.5", .privateOrMesh),
        ("http://172.20.1.1", .privateOrMesh), ("http://169.254.3.4", .privateOrMesh),
        ("http://127.0.0.1:13378", .privateOrMesh), ("http://localhost:8096", .privateOrMesh),
        ("http://[::1]:8096", .privateOrMesh), ("http://[fe80::1]", .privateOrMesh),
        ("HTTP://192.168.1.2", .privateOrMesh),
        // The mesh: 100.64.0.0/10 and Tailscale's names and IPv6 range.
        ("http://100.64.0.7:13378", .privateOrMesh), ("http://100.127.255.254", .privateOrMesh),
        ("http://box.tail1234.ts.net", .privateOrMesh), ("http://[fd7a:115c:a1e0::1]", .privateOrMesh),
        // Names that cannot resolve publicly.
        ("http://nas", .privateOrMesh), ("http://nas:4533", .privateOrMesh),
        ("http://nas.local", .privateOrMesh), ("http://nas.lan", .privateOrMesh),
        ("http://nas.home", .privateOrMesh), ("http://nas.localdomain", .privateOrMesh),
        ("http://nas.home.arpa", .privateOrMesh), ("http://nas.internal", .privateOrMesh),
        ("http://fritz.box", .privateOrMesh), ("http://nas.fritz.box:4533", .privateOrMesh),
        // Just outside the ranges, and real public endings.
        ("http://100.63.255.255", .public), ("http://100.128.0.1", .public),
        ("http://172.32.0.1", .public), ("http://8.8.8.8", .public),
        ("http://music.example.com", .public), ("http://home.example.com", .public),
        ("http://example.box", .public), ("http://nas.de", .public),
        ("http://notfritz.box", .public), ("http://lan.example.org", .public),
    ]

    @Test("the reach of an address: encrypted, inside a home network or a mesh, or public")
    func theReachOfAnAddress() {
        for (address, reach) in Self.table {
            #expect(CleartextAddress.reach(of: address) == reach, "\(address)")
        }
    }

    @Test("a sign-in asks first exactly at a public http address")
    func asksBeforeSignIn() {
        for (address, reach) in Self.table {
            #expect(CleartextAddress.asksBeforeSignIn(address) == (reach == .public), "\(address)")
        }
    }

}
#endif
