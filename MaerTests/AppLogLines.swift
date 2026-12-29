// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import OSLog
@testable import Maer

/// The lines the app wrote to its own log, for the witnesses that ask a log
/// line: the one reader of the log in the tests.
nonisolated enum AppLogLines {
    /// The app's lines of the category `library` since `moment` that begin
    /// with `prefix`. The store sorts by subsystem and category itself: the
    /// log of the process holds every line of the system's frameworks too,
    /// and handing out each of them takes longer the longer the run lasts.
    static func library(since moment: Date, prefix: String) throws -> [String] {
        try lines(of: "library", since: moment, prefix: prefix)
    }

    /// The same for the category `rss`.
    static func rss(since moment: Date, prefix: String) throws -> [String] {
        try lines(of: "rss", since: moment, prefix: prefix)
    }

    private static func lines(of category: String, since moment: Date, prefix: String) throws -> [String] {
        try entries(of: category, since: moment, prefix: prefix).map(\.composedMessage)
    }

    /// The entries themselves, for a case that asks the level. Each call goes
    /// through the whole log of the process, so a case with several
    /// questions asks for all its lines at once.
    static func entries(of category: String = "library", since moment: Date, prefix: String) throws -> [OSLogEntryLog] {
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        let ofTheApp = NSPredicate(format: "subsystem == %@ AND category == %@", AppLogSubsystem.value, category)
        return try store.getEntries(at: store.position(date: moment), matching: ofTheApp)
            .compactMap { $0 as? OSLogEntryLog }
            .filter { $0.subsystem == AppLogSubsystem.value && $0.category == category && $0.composedMessage.hasPrefix(prefix) }
    }
}
#endif
