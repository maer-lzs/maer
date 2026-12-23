// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The count lines of a sync say what went to the server and what came from
/// it. "Up", "down", "in" and "out" read as moving a row in a list ("Position
/// hoch", "vers le haut"); sent and received do not.
struct SyncCountLinesTests {
    /// Each line takes the sentence of its own counter, in the language the
    /// tests run in; what the sentences say per language is held below and
    /// by `SyncWordFenceTests` over the catalog.
    @Test("the page of the history and the report of gpodder say sent for what went out and received for what came")
    func theCountersTakeSentAndReceived() {
        let page = SyncHistoryView.summary([.init(key: .subscriptionsUp, value: 2), .init(key: .subscriptionsDown, value: 3),
                                            .init(key: .positionsUp, value: 4), .init(key: .positionsDown, value: 5)])
        #expect(page == [String(localized: "\(2) subscriptions sent"), String(localized: "\(3) subscriptions received"),
                         String(localized: "\(4) positions sent"), String(localized: "\(5) positions received")].joined(separator: ", "))
        var report = GPodderSync.Report()
        report.historyPulled = 6
        #expect(report.countsLine == String(localized: "\(6) positions received"))
        report.historyPulled = 0
        report.historyPushed = 7
        #expect(report.countsLine == String(localized: "\(7) positions sent"))
    }

    private func localized(_ resource: LocalizedStringResource, _ language: String) -> String {
        var resource = resource
        resource.locale = Locale(identifier: language)
        return String(localized: resource)
    }

    @Test("German says sent and received, for one and for more")
    func germanSaysSentAndReceived() {
        #expect(localized("\(1) positions sent", "de") == "1 Hörstand gesendet")
        #expect(localized("\(2) positions received", "de") == "2 Hörstände empfangen")
        #expect(localized("\(1) subscriptions received", "de") == "1 Abo empfangen")
        #expect(localized("\(3) subscriptions sent", "de") == "3 Abos gesendet")
    }
}
#endif
