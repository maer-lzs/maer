// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import OSLog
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

    @Test("the surfaces of refused actions say the one refusal with its code", .needsTheSources)
    func theSurfacesSayTheRefusal() throws {
        let files = ["Sources/Views/Music/MusicAlbumView.swift", "Sources/Views/Music/PlaylistCard.swift"]
        var offenders: [String] = []
        var users = 0
        for file in files {
            let text = try FetchAnswerTests.squeezedSource(file)
            if text.contains("actionFailed = true") { offenders.append(file) }
            users += text.components(separatedBy: ".actionFailedAlert($actionRefusal)").count - 1
        }
        #expect(offenders.isEmpty, "a refusal is said without its code: \(offenders)")
        #expect(users == 2, "the alert of a refusal is not on both surfaces: \(users)")
    }

    @Test("the alert's title is the refusal's sentence", .needsTheSources)
    func theAlertSaysTheSentence() throws {
        let alert = try FetchAnswerTests.squeezedSource("Sources/Views/ActionFailedAlert.swift")
        #expect(alert.contains("Text(verbatim: refusal.wrappedValue?.sentence ?? \"\")"))
    }
}
#endif
