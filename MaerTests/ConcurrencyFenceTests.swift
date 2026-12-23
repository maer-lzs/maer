// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The concurrency seam. Every escape from structured concurrency is a
/// counted site with a reason on the line itself or in the four lines
/// above it: `@unchecked Sendable` says "unchecked because", a
/// `DispatchQueue` says "queue because" (an API that hands over a queue
/// or wants a synchronous answer), a `Task.detached` says "detached
/// because", a `nonisolated(unsafe)` says "unsafe because". Comment lines
/// do not count. The stocks below are the count, both ways
/// (`StockDrift`); the `Task.sleep` stock is the inventory of the ticks,
/// waits and polls.
struct ConcurrencyFenceTests {

    /// Non-comment lines that name the token.
    nonisolated static func sites(of token: String, in text: String) -> Int {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                return !trimmed.hasPrefix("//") && trimmed.contains(token)
            }.count
    }

    /// Token lines whose reason marker is neither on the line nor within
    /// the four lines above it.
    nonisolated static func unreasoned(token: String, marker: String, in text: String) -> Int {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var count = 0
        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.hasPrefix("//"), trimmed.contains(token) else { continue }
            let window = lines[max(0, index - 4)...index]
            if !window.contains(where: { $0.contains(marker) }) { count += 1 }
        }
        return count
    }

    // STOCK WITHOUT SINGLE REASONS: the reason is AT THE SITE ("unchecked because") and is enforced
    // by the case below; a copy here would be a second place to drift.
    nonisolated static let uncheckedStock: [String: Int] = ["PlayerViewModel.swift": 1]
    // STOCK WITHOUT SINGLE REASONS: the reason is AT THE SITE ("queue because") and is enforced by
    // the case below; a copy here would be a second place to drift.
    nonisolated static let queueStock: [String: Int] = ["PlayerViewModel.swift": 1, "PlayerViewModel+NowPlaying.swift": 1, "NetworkStatus.swift": 1, "NetworkMonitor.swift": 1]
    // STOCK WITHOUT SINGLE REASONS: the reason is AT THE SITE ("detached because") and is enforced by
    // the case below.
    nonisolated static let detachedStock: [String: Int] = ["AppShortcuts.swift": 2, "ImageCache.swift": 5, "LibraryViewModel.swift": 2, "DownloadManager.swift": 1, "PodcastImport.swift": 2, "Lyrics.swift": 2, "GPodderSync.swift": 2, "SubsonicClient.swift": 1, "SearchDoor.swift": 1, "RadioDiagnostics.swift": 1, "ProviderSearch.swift": 1, "PodcastSections.swift": 1, "LocalProvider.swift": 1, "ListeningStats.swift": 1, "LibriVoxImporter.swift": 1, "JellyfinClient.swift": 1, "APIClient.swift": 1, "ListenHistory.swift": 2]
    // STOCK WITHOUT SINGLE REASONS: the reason is AT THE SITE ("unsafe because") and is enforced by
    // the case below; measured on 27.09.2026, 18 sites in 8 files, since
    // `ServerTimestamp` 15 in 6, since the per-stock listener 13 in 6.
    nonisolated static let unsafeStock: [String: Int] = ["PlayerViewModel.swift": 5, "ListeningStore.swift": 2, "FileDownloader.swift": 3, "ForeignMarks.swift": 1, "PodcastRefreshService.swift": 1, "SQLiteConnection.swift": 1]
    // STOCK WITHOUT SINGLE REASONS: a plain inventory of the ticks, waits and polls across 30
    // files; there is no marker at the site here, and 30 copied
    // sentences would be 30 places to drift. Raised twice, by one
    // each: `PlayerViewModel+Sync.swift` waits between the further tries of
    // a start's reconcile that did not answer (`keepAskingUntilAnswered`).
    // `PlayerViewModel.swift` waits between the asks whether the access of
    // a stream that stands still holds (`watchTheWait`), and between the looks
    // whether the place of a stream that says it plays moves (`watchThePlace`):
    // no event says either.
    nonisolated static let sleepStock: [String: Int] = ["PlayerViewModel.swift": 2, "Retry.swift": 2, "HostCourtesy.swift": 1, "LibraryView.swift": 2, "BottomBarState.swift": 3, "UITestSeed.swift": 2, "PodcastsView.swift": 2, "PlayerViewModel+Sync.swift": 3, "WaitWindow.swift": 1, "PlaybackNotices.swift": 1, "SubsonicClient.swift": 1, "SourceBudget.swift": 1, "SearchModels.swift": 1, "TileDwell.swift": 1, "PodcastSubscriptions.swift": 1, "PodcastSourceView.swift": 1, "PodcastShowView.swift": 1, "PodcastServerSave.swift": 1, "StandCarrier.swift": 1, "PlayerViewModel+SleepTimer.swift": 1, "PlayerCoordinator.swift": 2, "NavigationBarNudge.swift": 1, "MusicViewModel.swift": 1, "MusicView.swift": 1, "MusicPageBody.swift": 1, "GPodderClient.swift": 1, "GlobalSearchModel.swift": 1, "DriveMode.swift": 1, "Artwork.swift": 1, "AuthViewModel.swift": 1, "JamendoLoader.swift": 1, "FileDownloader.swift": 1, "JellyfinQuickConnect.swift": 2, "CatalogStockFetch.swift": 1]

    /// Every file against a stock: no file may hold more sites than the
    /// stock names, and each site carries its marker.
    static func offenders(token: String, marker: String?, stock: [String: Int]) throws -> [String] {
        var out: [String] = []
        var seen: Set<String> = []
        var counts: [String: Int] = [:]
        for file in ProjectFileIntegrityTests.sourceFiles() {
            seen.insert(file.lastPathComponent)
            let text = try SourceTree.text(file)
            counts[file.lastPathComponent, default: 0] += Self.sites(of: token, in: text)
            if let marker, Self.unreasoned(token: token, marker: marker, in: text) > 0 {
                out.append("\(file.lastPathComponent): without \"\(marker)\"")
            }
        }
        out += StockDrift.findings(counts: counts, stock: stock)
        // A stock entry for a file that is gone is a claim about nothing and
        // stayed green when the file left (17.09.2026).
        for ghost in stock.keys.filter({ !seen.contains($0) }).sorted() {
            out.append("\(ghost): named in the stock, but gone")
        }
        return out
    }

    /// Every stock of this fence says above itself why it carries no reason
    /// per entry, the same for all: a stock of one entry too, since it
    /// grows into one of two without anyone writing the comment then.
    @Test("every stock of this fence stands under its marker", .needsTheTests)
    func everyStockStandsUnderItsMarker() throws {
        let text = try SourceTree.text(SourceTree.root.appendingPathComponent("MaerTests/ConcurrencyFenceTests.swift"))
        let lines = text.components(separatedBy: "\n")
        var bare: [String] = []
        for (index, line) in lines.enumerated()
        where line.trimmingCharacters(in: .whitespaces).hasPrefix("nonisolated static let ") && line.contains("Stock: [String: Int]") {
            // The comment block right above the stock, however long it is.
            var start = index
            while start > 0, lines[start - 1].trimmingCharacters(in: .whitespaces).hasPrefix("//") { start -= 1 }
            if !lines[start..<index].contains(where: { $0.contains(StockReasonFenceTests.marker) }) {
                bare.append(line.trimmingCharacters(in: .whitespaces).components(separatedBy: ":").first ?? line)
            }
        }
        #expect(bare.isEmpty, "a stock without its marker: \(bare)")
    }

    /// The tests keep stand-ins of their own (counters, clocks, wires), so
    /// there is no stock there; each one still says why it is unchecked,
    /// on its line or in the four above, the sentence may start a comment.
    @Test("@unchecked Sendable in the tests only with a reason", .needsTheSources)
    func uncheckedInTheTestsCarriesItsReason() {
        var unreasoned: [String] = []
        var sites = 0
        for (file, text) in ProjectFileIntegrityTests.sourceTexts(in: ["MaerTests"]) where file != "ConcurrencyFenceTests.swift" {
            sites += Self.sites(of: "@unchecked Sendable", in: text)
            if Self.unreasoned(token: "@unchecked sendable", marker: "unchecked because", in: text.lowercased()) > 0 {
                unreasoned.append(file)
            }
        }
        #expect(sites > 10, "the precondition: the tests were read, \(sites) sites")
        #expect(unreasoned.isEmpty, "a stand-in in the tests says not why it is unchecked: \(unreasoned.sorted())")
    }

    // STOCK WITHOUT SINGLE REASONS: the reason is AT THE SITE ("unchecked because") and is enforced
    // by the case below, as for the app.
    nonisolated static let toolsUncheckedStock: [String: Int] = ["Probes.swift": 1]

    /// The tools beside the app (the watch probe) are code of this repo too:
    /// each `@unchecked Sendable` there says why, and stands in its stock.
    @Test("@unchecked Sendable in the tools only with a reason and only in the stock", .needsTheSources)
    func uncheckedInTheToolsIsCountedAndReasoned() {
        var counts: [String: Int] = [:]
        var unreasoned: [String] = []
        let texts = ProjectFileIntegrityTests.sourceTexts(in: ["tools"])
        for (file, text) in texts {
            counts[file, default: 0] += Self.sites(of: "@unchecked Sendable", in: text)
            if Self.unreasoned(token: "@unchecked Sendable", marker: "unchecked because", in: text) > 0 {
                unreasoned.append(file)
            }
        }
        #expect(texts.contains { $0.name == "Probes.swift" }, "the precondition: the tools were read")
        #expect(unreasoned.isEmpty, "a tool says not why it is unchecked: \(unreasoned.sorted())")
        #expect(StockDrift.findings(counts: counts, stock: Self.toolsUncheckedStock).isEmpty, "the stock is not the count: \(counts.filter { $0.value > 0 })")
    }

    @Test("@unchecked Sendable only with a reason and only in the stock", .needsTheSources)
    func uncheckedSendableIsCountedAndReasoned() throws {
        let offenders = try Self.offenders(token: "@unchecked Sendable", marker: "unchecked because", stock: Self.uncheckedStock)
        #expect(offenders.isEmpty, "unchecked past the fence: \(offenders)")
        #expect(Self.sites(of: "@unchecked Sendable", in: "// not @unchecked Sendable\nfinal class A: @unchecked Sendable {}") == 1)
        #expect(Self.unreasoned(token: "@unchecked Sendable", marker: "unchecked because", in: "final class A: @unchecked Sendable {}") == 1)
        #expect(Self.unreasoned(token: "@unchecked Sendable", marker: "unchecked because", in: "/// unchecked because one lock guards it\n///\n///\n///\nfinal class A: @unchecked Sendable {}") == 0)
        #expect(Self.unreasoned(token: "@unchecked Sendable", marker: "unchecked because", in: "/// unchecked because far above\n///\n///\n///\n///\nfinal class A: @unchecked Sendable {}") == 1)
    }

    @Test("DispatchQueue only where an API wants a queue, with a reason and in the stock", .needsTheSources)
    func dispatchQueueIsCountedAndReasoned() throws {
        let offenders = try Self.offenders(token: "DispatchQueue", marker: "queue because", stock: Self.queueStock)
        #expect(offenders.isEmpty, "DispatchQueue past the fence: \(offenders)")
        #expect(Self.unreasoned(token: "DispatchQueue", marker: "queue because", in: "DispatchQueue.main.async { work() }") == 1)
        #expect(Self.unreasoned(token: "DispatchQueue", marker: "queue because", in: "// queue because the API wants one\nmonitor.start(queue: DispatchQueue.global())") == 0)
    }

    @Test("Task.detached carries a reason, and the stock may only fall", .needsTheSources)
    func detachedIsCountedAndReasoned() throws {
        let offenders = try Self.offenders(token: "Task.detached", marker: "detached because", stock: Self.detachedStock)
        #expect(offenders.isEmpty, "detached past the fence: \(offenders)")
        #expect(Self.unreasoned(token: "Task.detached", marker: "detached because", in: "Task.detached { work() }") == 1)
        #expect(Self.unreasoned(token: "Task.detached", marker: "detached because", in: "// detached because the write must finish\nTask.detached { work() }") == 0)
    }

    @Test("nonisolated(unsafe) carries a reason, and the stock may only fall", .needsTheSources)
    func unsafeIsCountedAndReasoned() throws {
        let offenders = try Self.offenders(token: "nonisolated(unsafe)", marker: "unsafe because", stock: Self.unsafeStock)
        #expect(offenders.isEmpty, "nonisolated(unsafe) past the fence: \(offenders)")
        #expect(Self.unreasoned(token: "nonisolated(unsafe)", marker: "unsafe because",
                                in: "nonisolated(unsafe) static var hook: (() -> Void)?") == 1)
        #expect(Self.unreasoned(token: "nonisolated(unsafe)", marker: "unsafe because",
                                in: "// unsafe because set once at start\nnonisolated(unsafe) static var hook: (() -> Void)?") == 0)
        #expect(Self.sites(of: "nonisolated(unsafe)", in: "/// `nonisolated(unsafe)` in a doc comment\nlet x = 1") == 0,
                "a comment that names it is no site")
    }

    @Test("Task.sleep sites (ticks, waits, polls) are inventoried and only get fewer", .needsTheSources)
    func sleepSitesOnlyShrink() throws {
        let offenders = try Self.offenders(token: "Task.sleep", marker: nil, stock: Self.sleepStock)
        #expect(offenders.isEmpty, "sleep sites past the inventory: \(offenders)")
        #expect(Self.sites(of: "Task.sleep", in: "try? await Task.sleep(for: .seconds(1))\n// Task.sleep in a comment") == 1)
    }

    /// Guards that check a flag the file sets to `true` and wait in the
    /// same condition. Between the check and the set a second caller finds
    /// the flag still down; only the approachable-concurrency setting kept
    /// the door from suspending there.
    ///
    /// The bound, measured: the second shape (check, then an `await` of its
    /// own, then set or act) is not read. Taken at its form it found twelve
    /// sites, all of them flags that say a run ENDED (`reachedEnd`,
    /// `shelvesLoaded`, `fellBack`), each beside an in-flight flag set
    /// before the first suspension; the form does not tell the two kinds
    /// apart. A check on state the function does not set is not read either;
    /// the fence knows no such site, and the one known by hand, the cached
    /// render (`entries.isEmpty`), asks after its last suspension whether a
    /// load of this process began (`loadsBegun == 0`), witnessed in
    /// `ColdStartCacheTests` for all three orders.
    nonisolated static func flagChecksAcrossAwait(in text: String) throws -> [String] {
        let code = SyncContractFenceTests.stripped(text)
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        let whole = NSRange(code.startIndex..., in: code)
        let setter = try NSRegularExpression(pattern: "([A-Za-z_][A-Za-z0-9_]*) = true")
        let flags = Set(setter.matches(in: code, range: whole).compactMap {
            Range($0.range(at: 1), in: code).map { String(code[$0]) }
        })
        let guards = try NSRegularExpression(pattern: "guard ([^{}]*?) else \\{")
        var found: [String] = []
        for match in guards.matches(in: code, range: whole) {
            guard let range = Range(match.range(at: 1), in: code) else { continue }
            let condition = String(code[range])
            guard condition.contains("await ") else { continue }
            for flag in flags.sorted()
            where condition.range(of: "!(self\\.)?\(flag)(?![A-Za-z0-9_])", options: .regularExpression) != nil {
                found.append(flag)
            }
        }
        return found
    }

    @Test("no flag is checked while the same condition waits", .needsTheSources)
    func noFlagIsCheckedAcrossAnAwait() throws {
        var offenders: [String] = []
        var read = 0
        for file in ProjectFileIntegrityTests.sourceFiles() {
            read += 1
            let text = try SourceTree.text(file)
            for flag in try Self.flagChecksAcrossAwait(in: text) {
                offenders.append("\(file.lastPathComponent): \(flag)")
            }
        }
        #expect(read > 0, "the fence read no source")
        #expect(offenders.isEmpty, "a flag checked across an await: \(offenders)")
        // The calibration lines: the old form is found, also over lines and
        // with a receiver; the healed form and a flag the file never sets are not.
        let old = "guard !loaded, !loading, await Reachability.isConnected() else { return }\nloading = true"
        #expect(try Self.flagChecksAcrossAwait(in: old) == ["loading"])
        let spread = "guard\n  !self.isLoading,\n  await ready()\nelse { return }\nself.isLoading = true"
        #expect(try Self.flagChecksAcrossAwait(in: spread) == ["isLoading"])
        let healed = "guard !loaded, !loading else { return }\nloading = true\nguard await Reachability.isConnected() else { return }"
        #expect(try Self.flagChecksAcrossAwait(in: healed).isEmpty)
        #expect(try Self.flagChecksAcrossAwait(in: "guard !done, await ready() else { return }").isEmpty)
    }
}
#endif
