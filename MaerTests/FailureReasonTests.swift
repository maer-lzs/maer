// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The reason in a log line names the error, not its class.
///
/// Measured at a device before this existed: `reason=__NSCFError`, five times
/// in eleven minutes, while the same error carried `NSURLErrorDomain` and
/// `-1001` and nobody could read it.
struct FailureReasonTests {
    /// A Swift error whose associated value is an address: it must NEVER
    /// appear in a reason, which is why the last resort stays the type name.
    enum Eigen: Error { case abgewiesen(at: String) }

    @Test("an error from Objective-C names domain and code")
    func aBridgedErrorNamesItsDomainAndCode() {
        // A domain that does NOT bridge to URLError: exactly the kind that
        // stood in the line as `__NSCFError` on the device.
        let error = NSError(domain: NSPOSIXErrorDomain, code: 54)
        #expect(FailureReason.of(error) == "NSPOSIXErrorDomain=54")
        #expect(!FailureReason.of(error).contains("NSError"), "die Klasse ist kein Grund")
        #expect(!FailureReason.of(error).contains("__NSCF"), "die Klasse ist kein Grund")
    }

    /// Why the URLError branch has to stand FIRST: an `NSError` in
    /// `NSURLErrorDomain` bridges to `URLError` by itself, and the short
    /// form is the one the neighbors and the old log lines rest on.
    @Test("an NSError in the URL domain comes out as the short form, not as a domain")
    func anNSErrorInTheURLDomainComesOutShort() {
        #expect(FailureReason.of(NSError(domain: NSURLErrorDomain, code: -1001)) == "urlError=-1001")
    }

    @Test("the underlying error comes along once, because the mechanism is there")
    func theUnderlyingErrorComesAlongOnce() {
        let unten = NSError(domain: NSPOSIXErrorDomain, code: 54)
        let oben = NSError(domain: "kNWErrorDomainPOSIX", code: -1005,
                           userInfo: [NSUnderlyingErrorKey: unten])
        #expect(FailureReason.of(oben) == "kNWErrorDomainPOSIX=-1005 under=NSPOSIXErrorDomain=54")
        // Otherwise a chain grows without limit: exactly one level.
        let ganzUnten = NSError(domain: "A", code: 1, userInfo: [NSUnderlyingErrorKey: unten])
        let dreifach = NSError(domain: "B", code: 2, userInfo: [NSUnderlyingErrorKey: ganzUnten])
        #expect(FailureReason.of(dreifach) == "B=2 under=A=1")
    }

    @Test("a URLError keeps its short form, which the neighbors rest on")
    func aURLErrorKeepsItsShortForm() {
        #expect(FailureReason.of(URLError(.timedOut)) == "urlError=-1001")
        #expect(FailureReason.of(URLError(.cannotConnectToHost)) == "urlError=-1004")
        // The same form that MaerSyncSignIn and ArchiveOrgClient build on.
        #expect(MaerSyncFailure.reason(of: URLError(.timedOut)) == "urlError=-1001")
    }

    @Test("an own error stays its TYPE, so no address slips into a log")
    func anOwnErrorStaysItsTypeSoNoAddressLeaks() {
        let reason = FailureReason.of(Eigen.abgewiesen(at: "https://sync.example.test/v1/doc"))
        #expect(reason == "Eigen", "der Fall selbst gehoert nicht in die Zeile")
        #expect(!reason.contains("sync.example.test"), "eine Adresse steht nie in einem Grund")
        #expect(!reason.contains("https"), "eine Adresse steht nie in einem Grund")
    }

    @Test("the service's own cases keep their name")
    func theServicesOwnCasesKeepTheirName() {
        #expect(MaerSyncFailure.reason(of: MaerSyncFailure.sessionEnded) == "sessionEnded")
        #expect(MaerSyncFailure.reason(of: MaerSyncFailure.status(410)) == "status(410)")
        #expect(MaerSyncFailure.reason(of: NSError(domain: "D", code: 7)) == "D=7",
                "alles andere geht durch die geteilte Regel")
    }

}
#endif
