// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A status is an answer, on the sign-in and on the test button alike: a
/// 502 of the proxy is no "did not answer", and neither is an answer that
/// did not read. Only a throw of the transport is silence.
@MainActor
struct MaerSyncStatusAnswerTests {
    let steps: [MaerSyncSignIn.Step] = [.signInSalt, .signInToken, .changeSalt, .change]
    let answers = [404, 500, 502, 503]

    @Test("a status is an answer on the sign-in, on every step")
    func aStatusIsAnAnswerOnSignIn() {
        for status in answers {
            for step in steps {
                let outcome = MaerSyncSignIn.outcome(forSignInError: MaerSyncFailure.status(status), host: "h", step: step)
                #expect(outcome == .answeredWithError(status: status), "\(status) on \(step.rawValue): \(outcome)")
            }
        }
    }

    @Test("the statuses with their own name keep their way")
    func theNamedStatusesKeepTheirWay() {
        func outcome(_ failure: MaerSyncFailure) -> MaerSyncSignIn.Outcome {
            MaerSyncSignIn.outcome(forSignInError: failure, host: nil, step: .signInToken)
        }
        #expect(outcome(.unauthorized) == .refused)
        #expect(outcome(.passwordChanged) == .refused)
        #expect(outcome(.operatorSetPassword) == .needsNewPassword)
        #expect(outcome(.tooManyAttempts(retryAfter: 30)) == .tooManyAttempts(retryAfter: 30))
        #expect(outcome(.status(403)) == .blockedHere)
        #expect(outcome(.serviceIsOlder) == .serviceIsOlder)
    }

    @Test("a throw of the transport stays silence, and the platform's refusal keeps its name")
    func aThrowStaysSilence() async {
        let timedOut = MaerSyncSignIn.outcome(forSignInError: URLError(.timedOut), host: nil, step: .signInSalt)
        #expect(timedOut == .unreachable(MaerSyncFailure.reason(of: URLError(.timedOut))), "\(timedOut)")
        #expect(MaerSyncSignIn.outcome(forSignInError: URLError(.appTransportSecurityRequiresSecureConnection),
                                       host: nil, step: .signInSalt) == .plainAddressRefused)
        let transport = MaerSyncCarrierTests.FakeTransport()
        transport.lineLost = true
        #expect(await MaerSyncSignIn.test(address: "https://sync.example.test", transport: transport) == .silent)
    }

    @Test("a status is an answer on the test button")
    func aStatusIsAnAnswerOnTheTest() async {
        for status in [404, 500, 502] {
            #expect(MaerSyncSignIn.reach(forStatus: status) == .answeredWithError(status: status), "\(status)")
        }
        #expect(MaerSyncSignIn.reach(forStatus: 200) == .reached)
        #expect(MaerSyncSignIn.reach(forStatus: 403) == .blockedHere)
        #expect(MaerSyncSignIn.reach(forStatus: nil) == .silent)
        let transport = MaerSyncCarrierTests.FakeTransport()
        transport.healthStatus = 502
        #expect(await MaerSyncSignIn.test(address: "https://sync.example.test", transport: transport) == .answeredWithError(status: 502))
    }

    @Test("the sentence of both buttons names the status, from one place")
    func theSentenceNamesTheStatus() {
        for status in answers where status != 404 {
            #expect(MaerSyncSignIn.sentence(answeredWithError: status)
                    == ErrorSentence.with(String(localized: "The service answered with an error."), code: status))
        }
    }

    /// The usual 404 is an address where no Mär Sync runs; the sentence
    /// leads to checking the address, with the status behind it.
    @Test("a 404 says that no Mär Sync service answers at this address, with the status")
    func aNotFoundSaysTheAddress() {
        #expect(MaerSyncSignIn.sentence(answeredWithError: 404)
                == ErrorSentence.with(String(localized: "No Mär Sync service answers at this address."), code: 404))
    }

    @Test("the failure reports its status to the one place, and only a status")
    func theFailureReportsItsStatus() {
        #expect(ErrorSentence.code(of: MaerSyncFailure.status(502)) == 502)
        #expect(ErrorSentence.code(of: MaerSyncFailure.unauthorized) == nil)
        #expect(ErrorSentence.code(of: MaerSyncFailure.unreadable) == nil)
    }

    @Test("an answer that did not read is no silence, on both buttons, with the app's sentence and no bracket")
    func anUnreadableAnswerIsNoSilence() async {
        for step in steps {
            let outcome = MaerSyncSignIn.outcome(forSignInError: MaerSyncFailure.unreadable, host: nil, step: step)
            #expect(outcome == .answerUnreadable, "\(step.rawValue): \(outcome)")
        }
        let transport = MaerSyncCarrierTests.FakeTransport()
        transport.healthFailure = MaerSyncFailure.unreadable
        #expect(await MaerSyncSignIn.test(address: "https://sync.example.test", transport: transport) == .answerUnreadable)
        #expect(MaerSyncSignIn.sentenceForUnreadableAnswer() == String(localized: "The server response could not be read."))
    }
}
#endif
