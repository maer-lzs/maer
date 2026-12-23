// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The per-attempt request policy. A 401 gets exactly one probe retry
/// before it counts, transients back off twice, everything else fails fast.
struct RequestRetryPolicyTests {
    @Test("401 probes once, then fails (logout only after the probe)")
    func unauthorizedProbe() {
        #expect(RequestRetryPolicy.decide(status: 401, urlErrorCode: nil, attempt: 0)
                == .retry(afterMs: 500))
        #expect(RequestRetryPolicy.decide(status: 401, urlErrorCode: nil, attempt: 1) == .fail)
    }

    @Test("transient statuses and URL errors back off twice, then fail")
    func transientBackoff() {
        for status in [429, 500, 502, 503] {
            #expect(RequestRetryPolicy.decide(status: status, urlErrorCode: nil, attempt: 0)
                    == .retry(afterMs: 400))
            #expect(RequestRetryPolicy.decide(status: status, urlErrorCode: nil, attempt: 1)
                    == .retry(afterMs: 1200))
            #expect(RequestRetryPolicy.decide(status: status, urlErrorCode: nil, attempt: 2) == .fail)
        }
        for code in [NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost, NSURLErrorCannotConnectToHost] {
            #expect(RequestRetryPolicy.decide(status: nil, urlErrorCode: code, attempt: 0)
                    == .retry(afterMs: 400))
        }
    }

    @Test("permanent failures never retry")
    func permanentFails() {
        #expect(RequestRetryPolicy.decide(status: 404, urlErrorCode: nil, attempt: 0) == .fail)
        #expect(RequestRetryPolicy.decide(status: 403, urlErrorCode: nil, attempt: 0) == .fail)
        // Real offline (no internet/DNS) is final. The cache fallback is right.
        #expect(RequestRetryPolicy.decide(status: nil, urlErrorCode: NSURLErrorNotConnectedToInternet,
                                          attempt: 0) == .fail)
    }

    /// Subsonic auth codes (200-envelope) ride the SAME 401 probe; every
    /// other API code is final on the spot.
    @Test("subsonic envelope auth codes probe once, other codes fail")
    func subsonicEnvelopeMapping() {
        #expect(RequestRetryPolicy.subsonicDecision(apiCode: 40, attempt: 0) == .retry(afterMs: 500))
        #expect(RequestRetryPolicy.subsonicDecision(apiCode: 40, attempt: 1) == .fail)
        #expect(RequestRetryPolicy.subsonicDecision(apiCode: 41, attempt: 0) == .retry(afterMs: 500))
        #expect(RequestRetryPolicy.subsonicDecision(apiCode: 41, attempt: 1) == .fail)
        // 50 = "not authorized for this operation" (permissions, not
        // credentials), 70 = not found. Both final, no probe.
        #expect(RequestRetryPolicy.subsonicDecision(apiCode: 50, attempt: 0) == .fail)
        #expect(RequestRetryPolicy.subsonicDecision(apiCode: 70, attempt: 0) == .fail)
        #expect(RequestRetryPolicy.subsonicDecision(apiCode: 0, attempt: 0) == .fail)
    }

    @Test("the outer retry repeats nothing the door already repeats")
    func theOuterRetryRepeatsNothingTheDoorRepeats() {
        for code in [NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost, NSURLErrorCannotConnectToHost] {
            let error = NSError(domain: NSURLErrorDomain, code: code)
            #expect(!outerRetries(error), "a request the door tried three times goes three times again: \(code)")
        }
        #expect(!outerRetries(NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)),
                "offline is final, as before")
        #expect(!outerRetries(APIError.http(503, "")), "a status the door repeats, as before")
    }

    /// The door's list and the outer one cannot part: over every code of the
    /// system, what the door repeats is left to it.
    @Test("for every code of a transport failure the outer retry repeats nothing the door's rule repeats")
    func theOuterRetryAsksTheDoor() {
        var repeatedByTheDoor = 0
        for code in -3100...0 {
            guard case .retry = RequestRetryPolicy.decide(status: nil, urlErrorCode: code, attempt: 0) else { continue }
            repeatedByTheDoor += 1
            #expect(!outerRetries(NSError(domain: NSURLErrorDomain, code: code)), "\(code) is repeated above the door too")
        }
        #expect(repeatedByTheDoor >= 3, "the door repeats a timeout, a lost connection and an unreachable host")
    }
}
#endif
