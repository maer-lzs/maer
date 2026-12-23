// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import OSLog
import SwiftUI
import UIKit
@testable import Maer

/// The alert of a refused action ends with the code the server or the
/// system reported, in brackets, like every message backed by a technical
/// error (`ErrorSentence.with`); without a code, the sentence alone.
@MainActor
struct ActionRefusalTests {
    private static let logger = Logger(subsystem: "test", category: "ActionRefusal")

    private struct Refused: Error, ReportedCode {
        let reportedCode: Int?
    }

    @Test("a refusal with a code says it in brackets behind the sentence")
    func theCodeStandsBehindTheSentence() {
        #expect(ActionRefusal(code: 404).sentence == String(localized: "The source did not answer.") + " (404)")
    }

    @Test("a refusal without a code says the sentence alone")
    func noCodeNoBracket() {
        #expect(ActionRefusal(code: nil).sentence == String(localized: "The source did not answer."))
    }

    @Test("the refusal carries the code the error reported")
    func theRefusalCarriesTheReportedCode() async {
        let refusal = await ActionRefusal.of("probe", logger: Self.logger) { throw Refused(reportedCode: 403) }
        #expect(refusal == ActionRefusal(code: 403))
    }

    @Test("a taken action and a cancellation are no refusal")
    func noRefusalWithoutAFailure() async {
        let taken = await ActionRefusal.of("probe", logger: Self.logger) {}
        #expect(taken == nil)
        let cancelled = await ActionRefusal.of("probe", logger: Self.logger) { throw CancellationError() }
        #expect(cancelled == nil)
    }

    @Test("the alert on the screen says the refusal's sentence with its code")
    func theAlertSaysTheSentence() async {
        let refusal = ActionRefusal(code: 404)
        let hosted = HostedView(Color.clear.actionFailedAlert(.constant(refusal)))
        defer { hosted.close() }
        await eventually("the alert is on the screen") { hosted.alert != nil }
        #expect(hosted.alert?.title == refusal.sentence)
    }
}
#endif
