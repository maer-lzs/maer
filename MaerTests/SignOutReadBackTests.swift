// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import OSLog
import Testing
@testable import Maer

/// The two suites that sign out through the real keychain and read the
/// sign-out lines back from the one log window. They run one after the
/// other, never side by side: the line carries no mark of its sign-out,
/// so a witness running beside another could pass on the other's line.
@Suite(.serialized)
struct SignOutSuites {}

/// The sign-in suite under its own name, for the witnesses that put the
/// keychain back with its `Stand`.
typealias ABSSignInSwitchTests = SignOutSuites.ABSSignInSwitchTests

extension SignOutSuites {
/// A sign-out deletes each key once, through the one seam, and reads both
/// back after: a token the seam left standing is named in the log, never
/// deleted a second time behind the seam's back. A token left without an
/// address goes to no host after a restart, and no new sign-in takes it.
@MainActor
@Suite(.serialized)
struct SignOutReadBackTests {
    /// A model whose sign-in fails on the way back (the address before is
    /// not put back), so it signs out leaving no pair; every delete it asks
    /// is written down, and the keys in `keeps` stay in the keychain.
    static func signingOut(keeping keeps: Set<String>, deletes: @escaping (String) -> Void) -> AuthViewModel {
        var saves = 0
        return AuthViewModel(read: { key in
            switch key {
            case KeychainKey.serverURL: return .value("https://abs.a.example")
            case KeychainKey.apiToken: return .value("token-of-a")
            default: return .missing
            }
        }, saveAddress: { address in
            saves += 1
            if saves == 1 { KeychainStore.save(address, forKey: KeychainKey.serverURL); return true }
            return false
        }, storeToken: { _ in .old }, deleteKey: { key in
            deletes(key)
            if !keeps.contains(key) { KeychainStore.delete(forKey: key) }
        })
    }

    /// The read-back lines of the sign-outs since `since`.
    static func readBackLines(since: Date) throws -> [String] {
        let logStore = try OSLogStore(scope: .currentProcessIdentifier)
        return try logStore.getEntries(at: logStore.position(date: since)).compactMap { $0 as? OSLogEntryLog }
            .filter { $0.subsystem == AppLogSubsystem.value && $0.category == "library" }
            .map(\.composedMessage).filter { $0.hasPrefix("AUTH sign-out read back") }
    }

    /// One sign-out through `signingOut` with address and token of a server
    /// before, the keys in `keeps` left standing; answers its read-back
    /// lines. The suites of `SignOutSuites` run one after the other, so no
    /// other sign-out of theirs writes into the window.
    static func readBackOfSignOut(keeping keeps: Set<String>) async throws -> [String] {
        KeychainStore.save("https://abs.a.example", forKey: KeychainKey.serverURL)
        KeychainStore.save("token-of-a", forKey: KeychainKey.apiToken)
        let server = try await ABSLoopback.start(login: .accept("token-of-b"), libraries: .accept)
        defer { server.stop() }
        let since = Date()
        let auth = signingOut(keeping: keeps, deletes: { _ in })
        auth.serverURLString = server.address
        auth.loginMode = .password
        auth.username = "hoerer"
        auth.password = "passwort-fuer-b"
        await auth.connect()
        #expect(!auth.isLoggedIn, "the precondition: the sign-in ended in a sign-out")
        return try readBackLines(since: since)
    }

    @Test("a token the seam leaves standing on the way out is read back as standing")
    func aTokenThatDoesNotGoIsReadBack() async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let lines = try await Self.readBackOfSignOut(keeping: [KeychainKey.apiToken])
        #expect(lines.contains { $0.contains("address=gone") && $0.contains("token=stands") }, "the line: \(lines)")
    }

    @Test("logout deletes the token through the seam and never behind it")
    func logoutDeletesTheTokenThroughTheSeam() {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        KeychainStore.save("token-kept", forKey: KeychainKey.apiToken)
        var asked: [String] = []
        let auth = AuthViewModel(read: { _ in .missing }, deleteKey: { asked.append($0) })
        auth.logout()
        #expect(asked == [KeychainKey.apiToken], "\(asked)")
        #expect(KeychainStore.load(forKey: KeychainKey.apiToken) == "token-kept", "logout deleted the token behind the seam")
    }

    @Test("a sign-out leaving no pair asks the seam for each key once")
    func aSignOutDeletesEachKeyOnce() async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        KeychainStore.save("https://abs.a.example", forKey: KeychainKey.serverURL)
        KeychainStore.save("token-of-a", forKey: KeychainKey.apiToken)
        let server = try await ABSLoopback.start(login: .accept("token-of-b"), libraries: .accept)
        defer { server.stop() }
        var asked: [String] = []
        let auth = Self.signingOut(keeping: [], deletes: { asked.append($0) })
        auth.serverURLString = server.address
        auth.loginMode = .password
        auth.username = "hoerer"
        auth.password = "passwort-fuer-b"
        await auth.connect()
        #expect(!auth.isLoggedIn)
        #expect(asked.sorted() == [KeychainKey.apiToken, KeychainKey.serverURL].sorted(), "\(asked)")
    }

    @Test("Fence: the token leaves the keychain only through the seam", .needsTheSources)
    func theTokenGoesOnlyThroughTheSeam() throws {
        let source = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/AuthViewModel.swift"))
        #expect(!source.contains("KeychainStore.delete(forKey: KeychainKey.apiToken)"), "a delete of the token behind the seam")
    }

    @Test("a token left without an address goes to no host after a restart, and no new sign-in takes it")
    func aTokenLeftWithoutAddressGoesNowhere() async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        KeychainStore.delete(forKey: KeychainKey.serverURL)
        KeychainStore.save("token-left", forKey: KeychainKey.apiToken)
        // The start after the restart reads the keychain as it stands.
        let auth = AuthViewModel()
        #expect(!auth.isLoggedIn)
        #expect(auth.apiClient.token == nil, "the client holds a token without an address: \(auth.apiClient.token ?? "-")")
        #expect(!auth.apiClient.isAvailable)
        let server = try await ABSLoopback.start(login: .accept("token-of-b"), libraries: .accept)
        defer { server.stop() }
        auth.serverURLString = server.address
        auth.loginMode = .password
        auth.username = "hoerer"
        auth.password = "passwort-fuer-b"
        await auth.connect()
        #expect(auth.isLoggedIn)
        #expect(auth.apiClient.token == "token-of-b")
        #expect(server.requests.allSatisfy { !($0.authorization ?? "").contains("token-left") },
                "a request carried the token left behind: \(server.requests.map(\.path))")
    }

    final class Unlock { var open = false }

    @Test("a token left without an address stays out of the client on the read after the first unlock")
    func aTokenLeftWithoutAddressStaysOutOnTheReread() {
        let unlock = Unlock()
        let auth = AuthViewModel(read: { key in
            guard unlock.open else { return .unreadable }
            return key == KeychainKey.apiToken ? .value("token-left") : .missing
        })
        // The precondition: the start could not read the keychain.
        #expect(auth.accessUnknown)
        unlock.open = true
        #expect(!auth.rereadIfUnknown(), "a token without an address reads as signed in")
        #expect(auth.apiClient.token == nil, "the re-read handed the client a token without an address: \(auth.apiClient.token ?? "-")")
        #expect(!auth.apiClient.isAvailable)
    }
}
}
#endif
