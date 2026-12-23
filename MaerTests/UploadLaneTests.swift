// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// An upload is bounded only by the wait without movement, never by a
/// total: the API lane's 60 s cap ended a book's upload mid-stream.
struct UploadLaneTests {
    @Test("an upload knows no total limit of the API lane")
    func anUploadHasNoTotalCapOfTheAPILane() throws {
        let upload = HTTP.session(.upload)
        #expect(upload !== HTTP.session(.api), "the upload rides the API lane's session again")
        #expect(upload.configuration.timeoutIntervalForResource >= 86_400,
                "a total cap of \(upload.configuration.timeoutIntervalForResource) s ends a long upload")
        #expect(HTTP.session(.api).configuration.timeoutIntervalForResource <= 60,
                "the precondition: the API lane keeps its short total")
    }
}
#endif
