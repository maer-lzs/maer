// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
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

    @Test("the hotspot of a phone is a network of its own, no Wi-Fi; without a Wi-Fi an expensive network is no hotspot")
    func aHotspotIsNoWiFi() {
        #expect(NetworkStatus.path(usesWiFi: true, isExpensive: true) == .hotspot)
        #expect(NetworkStatus.path(usesWiFi: true, isExpensive: false) == .wiFi)
        #expect(NetworkStatus.path(usesWiFi: false, isExpensive: true) == .other)
        #expect(NetworkStatus.path(usesWiFi: false, isExpensive: false) == .other)
    }

    @Test("the question on a hotspot says that it counts as cellular data; without Wi-Fi it says what it said")
    func theQuestionNamesTheHotspot() {
        #expect(CellularDownload.title(overHotspot: true) == "A hotspot counts as cellular data.")
        #expect(CellularDownload.message(overHotspot: true) == nil, "the question says there is no Wi-Fi on one")
        #expect(CellularDownload.title(overHotspot: false) == "No Wi-Fi Detected")
        #expect(CellularDownload.message(overHotspot: false) == "You're not on Wi-Fi. This download may use cellular data.")
    }

    @Test("the question before a catalog says that a hotspot counts as cellular data, and how much it uses")
    func theCatalogQuestionNamesTheHotspot() {
        func question(_ overHotspot: Bool) -> LocalizedStringResource {
            CatalogStockNotice.question(collection: "Gutenberg", megabytes: 21, overHotspot: overHotspot)
        }
        #expect(question(true).key == "A hotspot counts as cellular data. The download uses about %lld MB.")
        #expect(question(false).key == "%@ is not on Wi-Fi. Indexing it now uses about %lld MB of cellular data.")
        #expect([true, false].allSatisfy { String(localized: question($0)).contains("21") }, "the question names no size")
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
