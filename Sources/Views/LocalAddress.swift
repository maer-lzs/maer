// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import OSLog
import UIKit

/// An address the app builds itself and hands to the system: the app's page
/// in Settings, and a file the app exported to share. Every other address
/// from data goes through `OpenableLink`.
enum LocalAddress {
    /// The app's page in Settings.
    static var settings: URL? { URL(string: UIApplication.openSettingsURLString) }

    /// The folder the app writes its exports into, to share them.
    nonisolated static var exportsFolder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("exports", isDirectory: true)
    }

    /// The name of today's export in that folder. The name a build before
    /// the folder wrote is `oldExportName`, a literal of its own: it must not
    /// move when this one changes (`ExportNameFenceTests`).
    nonisolated static let exportName = "maer-subscriptions.opml"

    /// Writes an export of the subscriptions into `folder`, the one place a
    /// share takes a file from: the file, or the sentence of a write that
    /// failed.
    nonisolated static func export(_ document: String, folder: URL = exportsFolder) -> (file: URL?, sentence: String?) {
        let url = folder.appendingPathComponent(exportName)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try document.write(to: url, atomically: true, encoding: .utf8)
            return (url, nil)
        } catch {
            Logger.rss.error("OPML export failed: \(String(describing: error), privacy: .public)")
            return (nil, ErrorSentence.exportFailed(error))
        }
    }

    /// An exported file that may be shared: a file in `folder`, its path
    /// read with `..` resolved, so no step leads out of it.
    nonisolated static func exportedFile(_ url: URL, folder: URL = exportsFolder) -> URL? {
        guard url.isFileURL else { return nil }
        let inside = folder.standardizedFileURL.path
        let base = inside.hasSuffix("/") ? inside : inside + "/"
        guard url.standardizedFileURL.path.hasPrefix(base) else { return nil }
        return url
    }

    /// An export that was shared goes: it may carry the access of a private
    /// feed. Only a file in the folder of exports; anything else stays.
    nonisolated static func discardExport(_ url: URL, folder: URL = exportsFolder) {
        guard let file = exportedFile(url, folder: folder) else {
            Logger.library.error("EXPORT not discarded: the file lies outside the folder of exports")
            return
        }
        do {
            try FileManager.default.removeItem(at: file)
            Logger.library.notice("EXPORT discarded after its share")
        } catch CocoaError.fileNoSuchFile {
            // Gone already: nothing left to carry.
        } catch {
            Logger.library.error("EXPORT not discarded: \(FailureReason.of(error), privacy: .public)")
        }
    }

    /// The start's clearing, off the main actor: `@concurrent` on purpose,
    /// a plain `nonisolated async` function would run on its caller's
    /// executor, and the caller is the start on the main actor.
    @concurrent nonisolated static func clearExportsAtStart() async { clearExports() }

    /// The one export a build before the folder of exports wrote, straight
    /// into the folder above it; it may carry the access of a private feed.
    nonisolated static let oldExportName = "maer-subscriptions.opml"

    /// Every export left from a run that ended before its share closed goes,
    /// and at every start the export of a build before the folder of exports
    /// (`oldExportName`, beside the folder), nothing else there.
    /// It reads and deletes files: the start runs it off the main thread.
    nonisolated static func clearExports(folder: URL = exportsFolder) {
        let old = folder.deletingLastPathComponent().appendingPathComponent(oldExportName)
        do {
            try FileManager.default.removeItem(at: old)
            Logger.library.notice("EXPORT of an earlier build cleared at the start")
        } catch CocoaError.fileNoSuchFile {
            // None left: the usual case.
        } catch {
            Logger.library.error("EXPORT of an earlier build not cleared: \(FailureReason.of(error), privacy: .public)")
        }
        let left: [URL]
        do {
            left = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        } catch CocoaError.fileReadNoSuchFile {
            return
        } catch {
            Logger.library.error("EXPORT folder not read: \(FailureReason.of(error), privacy: .public)")
            return
        }
        for file in left { discardExport(file, folder: folder) }
        if !left.isEmpty { Logger.library.notice("EXPORT cleared at the start: files=\(left.count)") }
    }
}
