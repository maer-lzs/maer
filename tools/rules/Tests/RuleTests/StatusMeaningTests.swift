// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
@testable import Maer

/// The pattern of a rule's test here: values in, a value out, no settings of
/// the machine, no clock, no network.
@Suite struct StatusMeaningTests {
    @Test("a status means the same everywhere: a refusal, an absence, a pause, or the host's own trouble", arguments: [
        (401, StatusMeaning.signIn), (403, .signIn), (404, .notFound), (410, .notFound), (429, .throttled), (418, .server), (500, .server), (503, .server),
    ])
    func theMeaning(status: Int, meaning: StatusMeaning) {
        #expect(StatusMeaning.from(status: status) == meaning)
        #expect(StatusMeaning.from(status: status).isAbsence == (meaning == .notFound))
    }

    @Test("only the clean answer that there is none marks a catalog item as gone")
    func onlyAnAbsenceIsDead() {
        #expect(DeadCatalogItems.liveness(httpStatus: 404, body: nil) == .dead)
        #expect(DeadCatalogItems.liveness(httpStatus: 503, body: nil) == .unknown)
        #expect(DeadCatalogItems.liveness(httpStatus: nil, body: nil) == .unknown)
        #expect(DeadCatalogItems.liveness(httpStatus: 200, body: Data(#"{"error": "gone"}"#.utf8)) == .dead)
        #expect(DeadCatalogItems.liveness(httpStatus: 200, body: Data(#"{"files": [1]}"#.utf8)) == .alive)
        #expect(DeadCatalogItems.liveness(httpStatus: 200, body: Data("<html>".utf8)) == .unknown)
    }
}
