// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The setting „Warn When Not on Wi-Fi“ holds on every way that starts a
/// download by hand (decided 13.12.2026), through one shared question.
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

    @Test("Fence: every download a page starts by hand asks through the shared question", .needsTheSources)
    func everyStartAsks() throws {
        var unasked: [String] = []
        for (name, code) in try Self.views() where name != Self.shared {
            let starts = Self.count("startDownload(", in: code) + Self.count("downloadByHand(", in: code)
                + Self.count("startServerImport(", in: code) - Self.count("func startServerImport(", in: code)
            let asked = Self.count("CellularDownload.start(", in: code)
            if starts > asked { unasked.append("\(name) \(starts)>\(asked)") }
        }
        #expect(unasked.isEmpty, "these pages start a download past the question: \(unasked)")
    }

    @Test("Fence: the setting is read and the question is worded in one place", .needsTheSources)
    func oneQuestion() throws {
        let files = try Self.views()
        let readers = files.filter { $0.code.contains("warnCellularDownloadValue") }.map(\.name).sorted()
        #expect(readers == ["CellularDownload.swift", "SettingsView.swift"],
                "a page reads the warning on its own: \(readers)")
        let worded = files.filter { $0.code.contains("\"No Wi-Fi Detected\"") || $0.code.contains("\"Not on Wi-Fi\"") }
            .map(\.name).sorted()
        #expect(worded == [Self.shared], "a page words its own question: \(worded)")
        let app = SyncContractFenceTests.stripped(try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/MaerApp.swift")))
        #expect(app.contains(".cellularDownloadHost()"), "the window has no host for the question, a held download is never asked")
    }
}
#endif
