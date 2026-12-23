// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The setting „Warn When Not on Wi-Fi“ holds on every way that starts a
/// download by hand, through one shared question.
struct CellularDownloadTests {
    @Test("the question comes only with the warning on and no Wi-Fi")
    func theRuleAsksOnlyOffWiFi() {
        #expect(CellularDownload.asksFirst(warnOn: true, onWiFi: false))
        #expect(!CellularDownload.asksFirst(warnOn: true, onWiFi: true))
        #expect(!CellularDownload.asksFirst(warnOn: false, onWiFi: false))
        #expect(!CellularDownload.asksFirst(warnOn: false, onWiFi: true))
    }
}

struct CellularDownloadFenceTests {
    private static let shared = "CellularDownload.swift"

    private static func views() throws -> [(name: String, code: String)] {
        try ProjectFileIntegrityTests.sourceFiles()
            .filter { $0.path.contains("/Sources/Views/") }
            .map { ($0.lastPathComponent, SyncContractFenceTests.stripped(try SourceTree.text($0))) }
    }

    private static func count(_ needle: String, in code: String) -> Int {
        code.components(separatedBy: needle).count - 1
    }

}
#endif
