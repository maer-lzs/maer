// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import OSLog
@testable import Maer

/// „The source did not answer.“ ends with the code the server or the system
/// reported, in brackets, wherever a technical error stands behind it
/// (`ErrorSentence.with`): the catalog pages, CarPlay and the radio tab.
@MainActor
struct NoAnswerCodeTests {
    private static let logger = Logger(subsystem: "test", category: "NoAnswerCode")
    private static var sentence: String { String(localized: "The source did not answer.") }

    private struct Refused: Error, ReportedCode {
        let reportedCode: Int?
    }

    @Test("a failed fetch carries the code its error reported")
    func aFailureCarriesItsCode() async {
        let failed = await FetchAnswer<Int>.of("probe", logger: Self.logger) { throw Refused(reportedCode: 502) }
        #expect(failed.code == 502)
        let answered = await FetchAnswer<Int>.of("probe", logger: Self.logger) { 1 }
        #expect(answered.code == nil)
    }

    @Test("a catalog page says the server's status and the transport code behind the sentence")
    func theCatalogSentenceCarriesTheCode() {
        #expect(FreeCatalog.failureReason(APIError.http(503, "down"), online: true) == Self.sentence + " (503)")
        #expect(FreeCatalog.failureReason(URLError(.timedOut), online: true)
                == Self.sentence + " (\(URLError.Code.timedOut.rawValue))")
    }

    @Test("offline, a gone title and a busy source keep their own sentences")
    func theOtherCatalogSentencesStay() {
        #expect(FreeCatalog.failureReason(URLError(.timedOut), online: false)
                == String(localized: "No internet connection. Please check your network and try again."))
        #expect(FreeCatalog.failureReason(APIError.http(404, "gone"), online: true)
                == String(localized: "No longer available at the source"))
    }

    @Test("the radio tab says the code of the catalog's refusal")
    func theRadioLineCarriesTheCode() {
        #expect(RadioFailureLine.sentence(online: true, code: 500) == Self.sentence + " (500)")
        #expect(RadioFailureLine.sentence(online: true, code: nil) == Self.sentence)
        #expect(RadioFailureLine.sentence(online: false, code: 500) == nil)
    }

    @Test("the car, the radio tab and a refused action say one sentence with its code, and without a code no bracket",
          arguments: [502, URLError.Code.timedOut.rawValue, nil])
    func oneSentenceForEveryPlace(code: Int?) {
        let expected = Self.sentence + (code.map { " (\($0))" } ?? "")
        #expect(ErrorSentence.noAnswer(code: code) == expected)
        #expect(RadioFailureLine.sentence(online: true, code: code) == expected)
        #expect(ActionRefusal(code: code).sentence == expected)
    }
}
#endif
