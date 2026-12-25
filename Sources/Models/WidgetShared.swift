// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import AppIntents
import Foundation
import OSLog
import WidgetKit

@available(iOS 26.0, *)
extension AppIntent {
    /// Brings the app to the front without asking: the one way every command
    /// of the app comes to the front. True once it is there.
    @MainActor
    func bringsAppToFront() async throws -> Bool {
        try await continueInForeground(nil, alwaysConfirm: false)
        return true
    }
}

/// The command behind the play button of the wide widget, the round widget
/// and the control: continue the last played title without opening the
/// app, or the title a row of the large or medium widget names. As an audio
/// command it runs in the app's process, which the system starts in the
/// background when it is not running; the app gives the command its work
/// (`handler`) when it starts. Without it, in the widget's process, the
/// command writes a line and does nothing. When the app finds nothing to
/// continue, the command asks the system to bring the app to the front
/// (from iOS 26 on) and the app says so (`saysNothing`); before iOS 26 it
/// writes a line.
struct ResumeListeningIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Continue Listening"
    static let description = IntentDescription("Continues the last played title.")
    /// Not listed in Shortcuts or the search: Siri's "Continue Listening"
    /// (`ContinueListeningIntent`) is the one action of that name there.
    static let isDiscoverable = false

    /// The title a widget row names; nil continues the last played title.
    @Parameter(title: "Title")
    var itemId: String?

    init() {}

    init(itemId: String?) {
        self.itemId = itemId
    }

    /// Runs in the background; comes to the front only when it must say
    /// that there is nothing to continue.
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    /// The app's work; says whether it found something to continue.
    @MainActor static var handler: (@MainActor (String?) async -> Bool)?
    /// The app's sentence for nothing found, said once the app is in front.
    @MainActor static var saysNothing: (@MainActor () -> Void)?
    /// Brings the app to the front; a witness stands in for the system.
    @MainActor static var opensApp: (@MainActor (ResumeListeningIntent) async throws -> Bool) = { intent in
        guard #available(iOS 26.0, *) else { return false }
        return try await intent.bringsAppToFront()
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await Self.run(itemId: itemId) { try await Self.opensApp(self) }
        return .result()
    }

    /// The work of every command that continues through the app's door
    /// (this one and Siri's `playAudio`): the app's handler with the title,
    /// and when it finds nothing, the app in front to say so. `bringsAppToFront`
    /// is the running intent's own way to the front. A witness hands in its
    /// own handler and sentence.
    @MainActor
    static func run(itemId: String?, handler: (@MainActor (String?) async -> Bool)? = ResumeListeningIntent.handler,
                    saysNothing: (@MainActor () -> Void)? = ResumeListeningIntent.saysNothing,
                    bringsAppToFront: @MainActor () async throws -> Bool) async throws {
        guard let handler else {
            WidgetLog.logger.notice("RESUME command without the app's handler")
            return
        }
        let found = await handler(itemId)
        guard !found else { return }
        guard try await bringsAppToFront() else {
            WidgetLog.logger.notice("RESUME command found nothing; the system cannot bring the app to the front")
            return
        }
        saysNothing?()
    }
}

/// The link a widget opens the app with to continue listening:
/// `maer://resume`, with the title a row names as its path. Built and read
/// only here, by the widget and the app. The path, not a query, because a
/// query is set only in `QueryValues`, which the widget does not build.
nonisolated enum ResumeLink {
    static let scheme = "maer"
    static let host = "resume"

    static func url(itemId: String?) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        if let itemId { components.path = "/" + itemId }
        return components.url ?? URL(string: "\(scheme)://\(host)")!
    }

    /// Every link of the app's scheme asks to continue listening.
    static func asksToResume(_ url: URL) -> Bool {
        url.scheme == scheme
    }

    /// The title the link names; nil for none or an empty one.
    static func itemId(in url: URL) -> String? {
        guard asksToResume(url),
              let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.path else { return nil }
        let id = path.hasPrefix("/") ? String(path.dropFirst()) : path
        return id.isEmpty ? nil : id
    }
}

/// App Group. Shared container of app and widget extension.
/// Forks: adapt to your own bundle structure (also change it in the
/// .entitlements files of BOTH targets).
nonisolated enum AppGroup {
    // The app's own group since the identity move completed; the old
    // bridge-era group died with the bridge app. The widget snapshot
    // regenerates on the next playback write.
    static let identifier = "group.fm.maer.app"

    /// The container of one task and every task it starts, where a witness
    /// keeps the shared files to itself; nil in the app and the widget.
    @TaskLocal static var ownContainer: URL?

    static var containerURL: URL? {
        ownContainer ?? FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
    }
}

/// The heading of "Continue" for the view of the type colours: the app's
/// debug switch writes the variant, the widget reads it; neutral without it.
nonisolated enum WidgetHeadingPreview {
    static var url: URL? { AppGroup.containerURL?.appendingPathComponent("widget-heading-variant.txt") }

    static func read() -> SurfaceTint.HeadingVariant {
        guard let url, let text = try? String(contentsOf: url, encoding: .utf8) else { return .neutral }
        return SurfaceTint.HeadingVariant(rawValue: text.trimmingCharacters(in: .whitespacesAndNewlines)) ?? .neutral
    }

    static func write(_ variant: SurfaceTint.HeadingVariant) {
        guard let url else { return }
        try? variant.rawValue.write(to: url, atomically: true, encoding: .utf8)
    }
}

/// Last-played book for the home-screen widget: the app writes (see
/// PlayerViewModel+Widget), the widget reads. Separate process, hence via the
/// App Group container. File belongs to BOTH targets.
nonisolated struct WidgetSnapshot: Codable {
    var itemId: String
    var title: String
    var author: String?
    /// 0…1 book progress at write time.
    var fraction: Double
    var remainingText: String?
    var isPlaying: Bool
    /// While playing: what the widget shows minute by minute from `savedAt`
    /// on, computed by the app, so the widget runs on by itself instead of
    /// the app reloading it every minute. Optional: a snapshot written
    /// before shows its saved values.
    var steps: [Step]?
    var savedAt: Double?
    /// The symbol of the title's kind, written by the app, which knows the
    /// kinds (`MediaFamily.placeholderSymbol`). Nil in a snapshot that
    /// does not carry it.
    var kindSymbol: String?
    /// A live station: it has no end, so no progress and no time left.
    /// Nil in a snapshot that does not carry it.
    var isLive: Bool?
    /// The title's source, written by the app, which knows the tabs
    /// (`ContinueBySource.source`). Nil in a snapshot that does not carry
    /// it; the title then joins no row of the large and medium widget.
    var source: WidgetSource?
    /// When the title's position was last written on this device, in
    /// milliseconds: by listening, by a sync of positions from another
    /// device, or by marking it heard. A write of the snapshot without any
    /// of them (a restore at start, a change of speed) leaves it.
    var heardAtMs: Double?
    /// The colour of the cover's bottom edge as RGBA, computed by the app
    /// when it writes the cover (`CoverColorLoader.bottomComponents`); the
    /// widget's gradient under the text ends in it. Nil in a snapshot that
    /// does not carry it.
    var coverTint: [Double]?

    /// The moment the title counts as heard: while it plays, the later of
    /// its position's moment and this write (playing starts before the
    /// first position is written, and a station has none); stopped, its
    /// position's moment alone. Nil for a title without a position here
    /// that is not playing.
    var heardMs: Double? {
        let playingMs = isPlaying ? savedAt.map { $0 * 1000 } : nil
        switch (heardAtMs, playingMs) {
        case let (position?, playing?): return max(position, playing)
        default: return heardAtMs ?? playingMs
        }
    }

    struct Step: Codable, Equatable {
        var fraction: Double
        var remainingText: String?
    }

    /// One step per minute from `position`, at `rate`, for `minutes`
    /// minutes; the first is the position itself.
    static func steps(position: Double, duration: Double, rate: Double, minutes: Int,
                      remaining text: (Double) -> String?) -> [Step] {
        guard duration > 0 else { return [] }
        return (0...minutes).map { minute in
            let at = min(position + Double(minute) * 60 * rate, duration)
            return Step(fraction: min(max(at / duration, 0), 1), remainingText: text(max(duration - at, 0)))
        }
    }

    /// The snapshot the app writes for its current title, nil while there
    /// is nothing to show (a title whose length is not known yet). A live
    /// station has no length: it is written as live, without progress and
    /// time left, whatever its position says.
    static func of(itemId: String, title: String, author: String?, kindSymbol: String, isLive: Bool,
                   source: WidgetSource? = nil, heardAtMs: Double? = nil,
                   position: Double, duration: Double, rate: Double, isPlaying: Bool, now: Double,
                   minutesAhead: Int, remaining text: (Double) -> String?) -> WidgetSnapshot? {
        if isLive {
            return WidgetSnapshot(itemId: itemId, title: title, author: author, fraction: 0, remainingText: nil,
                                  isPlaying: isPlaying, steps: nil, savedAt: now, kindSymbol: kindSymbol, isLive: true,
                                  source: source, heardAtMs: heardAtMs)
        }
        guard duration > 0 else { return nil }
        return WidgetSnapshot(
            itemId: itemId, title: title, author: author,
            fraction: min(max(position / duration, 0), 1),
            remainingText: text(max(duration - position, 0)),
            isPlaying: isPlaying,
            steps: isPlaying
                ? steps(position: position, duration: duration, rate: rate, minutes: minutesAhead, remaining: text)
                : nil,
            savedAt: now, kindSymbol: kindSymbol, isLive: false, source: source, heardAtMs: heardAtMs)
    }

    /// What the widget shows at `date`: the step of the minute since the
    /// write while playing, else the saved values.
    func shown(at date: Date) -> Step {
        guard isPlaying, let steps, !steps.isEmpty, let savedAt else {
            return Step(fraction: fraction, remainingText: remainingText)
        }
        // A saved time the device cannot count shows the saved values.
        guard let minute = WholeNumber.of(max(date.timeIntervalSince1970 - savedAt, 0) / 60) else {
            return Step(fraction: fraction, remainingText: remainingText)
        }
        return steps[min(minute, steps.count - 1)]
    }

    /// The snapshot of a playback that ended with the app: the step shown at
    /// `date`, paused, without steps, so the widget does not run on by
    /// itself. Pure.
    func stopped(at date: Date) -> WidgetSnapshot {
        let reached = shown(at: date)
        var stopped = self
        stopped.fraction = reached.fraction
        stopped.remainingText = reached.remainingText
        stopped.isPlaying = false
        stopped.steps = nil
        stopped.savedAt = date.timeIntervalSince1970
        return stopped
    }

    /// Whether a snapshot written while playing at `savedAt` must be written
    /// anew at `now`: `margin` minutes before its `minutesAhead` steps run
    /// out, so the widget never stands on the last one. Nil (not written
    /// while playing) never.
    static func needsRenewal(savedAt: Double?, now: Double, minutesAhead: Int, margin: Int = 5) -> Bool {
        guard let savedAt else { return false }
        return now - savedAt >= Double(max(minutesAhead - margin, 1)) * 60
    }

    static var snapshotURL: URL? {
        AppGroup.containerURL?.appendingPathComponent("widget-snapshot.json")
    }
    /// Cover thumbnail as PNG next to the snapshot.
    static var coverURL: URL? {
        AppGroup.containerURL?.appendingPathComponent("widget-cover.png")
    }

    static func load() -> WidgetSnapshot? {
        if case .value(let snapshot) = AppGroupFile.readFile(WidgetSnapshot.self, at: snapshotURL, label: "snapshot") {
            return snapshot
        }
        return nil
    }

    func save() {
        guard let url = Self.snapshotURL else {
            WidgetLog.logger.error("WIDGET snapshot not written: no app group container")
            return
        }
        do {
            try JSONEncoder().encode(self).write(to: url, options: .atomic)
        } catch {
            WidgetLog.logger.error("WIDGET snapshot not written: \(String(describing: error), privacy: .public)")
        }
    }

    /// Removes the snapshot and its cover, so every size shows that nothing
    /// was played yet until the player writes again. A file already gone
    /// is no error.
    static func remove() {
        for url in [snapshotURL, coverURL].compactMap({ $0 }) where FileManager.default.fileExists(atPath: url.path) {
            do {
                try FileManager.default.removeItem(at: url)
            } catch {
                WidgetLog.logger.error("WIDGET snapshot not removed: \(String(describing: error), privacy: .public)")
            }
        }
    }
}

/// The log of the shared widget files, in app and widget alike; each
/// process names its own subsystem by its bundle.
nonisolated enum WidgetLog {
    static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "fm.maer.app", category: "widget")
}

/// What a widget shows of a snapshot at a moment, the same for every
/// family: the kind's symbol, the title, and either the progress with the
/// time left or the mark of a live station.
nonisolated struct WidgetLine: Equatable {
    var symbol: String
    var title: String
    /// 0…1; nil for a live station.
    var fraction: Double?
    /// Nil for a live station or when not known.
    var remainingText: String?
    var isLive: Bool

    /// The symbol of a snapshot that carries none, the same one the app
    /// gives a title of no known kind.
    static let unknownKindSymbol = "waveform"

    static func of(_ snapshot: WidgetSnapshot, at date: Date) -> WidgetLine {
        let symbol = snapshot.kindSymbol ?? unknownKindSymbol
        if snapshot.isLive == true {
            return WidgetLine(symbol: symbol, title: snapshot.title, fraction: nil, remainingText: nil, isLive: true)
        }
        let shown = snapshot.shown(at: date)
        return WidgetLine(symbol: symbol, title: snapshot.title, fraction: shown.fraction,
                          remainingText: shown.remainingText, isLive: false)
    }
}

/// The sources the large and medium "Continue" have a row for: the app's
/// tabs. The raw values are the tabs' (`MediaType`), so the app hands a
/// title's tab over as its source and never assigns sources a second way.
nonisolated enum WidgetSource: String, Codable, CaseIterable, Sendable, AppEnum {
    case audiobooks
    case podcasts
    case music
    case radio

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Source"
    static let caseDisplayRepresentations: [WidgetSource: DisplayRepresentation] = [
        .audiobooks: "Audiobooks", .podcasts: "Podcasts", .music: "Music", .radio: "Radio",
    ]
}

/// One title of the large and medium "Continue", written by the app.
nonisolated struct WidgetSourceRow: Codable, Equatable, Sendable {
    var source: WidgetSource
    var itemId: String
    var title: String
    var subtitle: String?
    /// 0…1; nil for a live station.
    var fraction: Double?
    var remainingText: String?
    var isLive: Bool
    var kindSymbol: String
    /// The row's cover file in the app group; nil while there is none.
    var cover: String?
    /// When the title was last heard, in milliseconds.
    var playedAt: Double

    /// Whether the row shows a bar and the time left: only for a title
    /// somebody started. Without progress, or at 0, the row names who made
    /// it instead, like any other title without progress.
    var showsProgress: Bool { !isLive && (fraction ?? 0) > 0 }

    /// The line under the row's title: who, and how long or live. Compact,
    /// a title somebody started, or a live one, says only how long or live;
    /// one nobody started names who made it at every size. A time that
    /// stands nowhere is empty.
    func detail(compact: Bool) -> (subtitle: String?, time: String) {
        let started = isLive || showsProgress
        let time = isLive ? String(localized: "Live") : showsProgress ? (remainingText ?? "") : ""
        return (compact && started ? nil : subtitle.flatMap { $0.isEmpty ? nil : $0 }, time)
    }

    /// The kind the row's mark shows before its title: its tab, whose symbol
    /// and name are the ones the app's mark of a mixed row (`KindGlyph`)
    /// draws and reads.
    var kind: MediaType? { MediaType(rawValue: source.rawValue) }
}

/// Which rows a large or medium "Continue" shows, from its settings and
/// the type size. Pure, the same for the widget and its witnesses.
nonisolated enum WidgetRows {
    /// How much of the height the cover takes above the band of the small
    /// widget and the playing half: three quarters, at an accessibility size
    /// less, so the larger title has room.
    static func bandCoverFraction(accessibilitySize: Bool) -> Double { accessibilitySize ? 0.6 : 0.75 }
    /// The lines of the title in the band: one, at an accessibility size two.
    static func bandTitleLines(accessibilitySize: Bool) -> Int { accessibilitySize ? 2 : 1 }

    enum Layout: Equatable, Sendable {
        /// The newest title of every source that is switched on, in the
        /// order of the app's tabs.
        case large(Set<WidgetSource>)
        /// The two titles heard last, from any source.
        case mediumRecent
        /// The newest title of each of two chosen sources, in that order.
        case mediumSources(WidgetSource, WidgetSource)
    }

    /// How many whole rows fit. The system caps the type of a widget well
    /// below the app's, so the large size holds four rows at every type
    /// size: measured with the tallest rows (three bars and a station) at
    /// the accessibility sizes on an iPhone 16, an iPhone 13 mini and an
    /// iPhone SE, the smallest large widget of iOS 27. The medium size
    /// keeps one row there: two started rows push its heading out at the
    /// largest size.
    static func limit(large: Bool, accessibilitySize: Bool) -> Int {
        switch (large, accessibilitySize) {
        case (true, _): return 4
        case (false, false): return 2
        case (false, true): return 1
        }
    }

    /// How many titles the medium widget shows when it shows the titles
    /// heard last; the rows keep at least that many besides the newest of
    /// each source.
    static let recentKept = 2

    /// The rows with `row` in them: its title once, and of the rest only
    /// what a widget can still show, the newest title of every source and
    /// the `recentKept` titles heard last.
    static func merged(_ row: WidgetSourceRow, into rows: [WidgetSourceRow]) -> [WidgetSourceRow] {
        let others: [WidgetSourceRow] = rows.filter { $0.itemId != row.itemId }
        let all = (others + [row]).sorted(by: heardLater)
        var seen = Set<WidgetSource>()
        var result: [WidgetSourceRow] = []
        for (index, candidate) in all.enumerated() {
            let newestOfSource = seen.insert(candidate.source).inserted
            if newestOfSource || index < recentKept { result.append(candidate) }
        }
        return result
    }

    /// The rows a widget shows: the rows the app's home pass wrote
    /// (`ContinueRows`, at `passAtMs`), with the title of the player's
    /// snapshot in the row of its source. Each comes from its own writer, so
    /// neither can take the other's write away. The snapshot's title joins
    /// when the pass shows it or it was heard after the pass
    /// (`WidgetSnapshot.heardMs`, never the moment of the write: a restore
    /// at start writes without listening); a title the pass left out after
    /// it was heard (finished, hidden, its server or account gone) stays
    /// out, and a row of the pass newer than the hearing stands as it is. A
    /// snapshot without a source joins no row.
    static func withTitle(of snapshot: WidgetSnapshot?, at date: Date, in rows: [WidgetSourceRow],
                          passAtMs: Double?) -> [WidgetSourceRow] {
        guard let snapshot, let source = snapshot.source else { return rows }
        let shownByPass = rows.first { $0.itemId == snapshot.itemId }
        let heardMs = snapshot.heardMs
        if let shownByPass, shownByPass.playedAt > (heardMs ?? -.infinity) { return rows }
        guard shownByPass != nil || (heardMs ?? -.infinity) > (passAtMs ?? -.infinity) else { return rows }
        let line = WidgetLine.of(snapshot, at: date)
        let row = WidgetSourceRow(source: source, itemId: snapshot.itemId, title: snapshot.title,
                                  subtitle: snapshot.author, fraction: line.fraction,
                                  remainingText: line.remainingText, isLive: line.isLive,
                                  kindSymbol: line.symbol, cover: nil,
                                  playedAt: heardMs ?? shownByPass?.playedAt ?? 0)
        return merged(row, into: rows)
    }

    /// Whether a pass whose rows did not change still changes what a
    /// widget shows: the snapshot's title was heard after the earlier pass
    /// and not after the new one, so it now stays out.
    static func passMovesTitle(oldPassAtMs: Double?, newPassAtMs: Double, snapshot: WidgetSnapshot?) -> Bool {
        guard let heard = snapshot?.heardMs else { return false }
        return heard > (oldPassAtMs ?? -.infinity) && heard <= newPassAtMs
    }

    /// The order of the rows: heard last first, ties by id, so the same
    /// rows always come out the same way.
    static func heardLater(_ lhs: WidgetSourceRow, _ rhs: WidgetSourceRow) -> Bool {
        lhs.playedAt != rhs.playedAt ? lhs.playedAt > rhs.playedAt : lhs.itemId < rhs.itemId
    }

    static func shown(_ rows: [WidgetSourceRow], layout: Layout, accessibilitySize: Bool) -> [WidgetSourceRow] {
        let newestFirst = rows.sorted(by: heardLater)
        let newest = { (source: WidgetSource) in newestFirst.first { $0.source == source } }
        switch layout {
        case .large(let switchedOn):
            let picked = WidgetSource.allCases.filter { switchedOn.contains($0) }.compactMap(newest)
            return Array(picked.prefix(limit(large: true, accessibilitySize: accessibilitySize)))
        case .mediumRecent:
            return Array(newestFirst.prefix(limit(large: false, accessibilitySize: accessibilitySize)))
        case .mediumSources(let first, let second):
            let picked = (first == second ? [first] : [first, second]).compactMap(newest)
            return Array(picked.prefix(limit(large: false, accessibilitySize: accessibilitySize)))
        }
    }

    /// The height of each row when the rows share the space under the
    /// heading, each the same, with `spacing` between them.
    static func rowHeight(available: CGFloat, rows: Int, spacing: CGFloat) -> CGFloat {
        guard rows > 0 else { return 0 }
        return max(0, (available - spacing * CGFloat(rows - 1)) / CGFloat(rows))
    }

    /// The side of a row's square cover: as high as the row, with a limit
    /// that leaves a single row's title its room; none beside the playing
    /// title and none in the accessibility sizes.
    static func rowCoverSide(rowHeight: CGFloat, isLarge: Bool, covers: Bool, accessibilitySize: Bool) -> CGFloat? {
        covers && !accessibilitySize ? min(rowHeight, isLarge ? 140 : 96) : nil
    }

    /// The rows of the medium widget's right half while a title plays: the
    /// settings' rows without the playing title.
    static func besidePlaying(_ rows: [WidgetSourceRow], playing itemId: String,
                              layout: Layout, accessibilitySize: Bool) -> [WidgetSourceRow] {
        shown(rows.filter { $0.itemId != itemId }, layout: layout, accessibilitySize: accessibilitySize)
    }

    /// Whether the medium widget splits in half while a title plays: the
    /// title on its cover at the left, the rows beside it at the right. Only
    /// when a row stands beside it; the accessibility sizes keep the whole
    /// width for the rows.
    static func splitsWhilePlaying(isMedium: Bool, isPlaying: Bool, accessibilitySize: Bool,
                                   besideCount: Int) -> Bool {
        isMedium && isPlaying && !accessibilitySize && besideCount > 0
    }
}

/// The rows of the large and medium "Continue", in their own file in the
/// app group, written by the app's home pass alone. The player writes only
/// its snapshot; the widget lays the snapshot's title into the rows when it
/// reads (`WidgetRows.withTitle`).
nonisolated struct ContinueRows: Codable, Equatable {
    var rows: [WidgetSourceRow]
    /// When the pass that wrote the rows ran, in milliseconds; nil in a
    /// file that does not carry it.
    var passAtMs: Double?

    init(rows: [WidgetSourceRow], passAtMs: Double?) {
        self.rows = rows
        self.passAtMs = passAtMs
    }

    /// A row of another form (a field it lacks, a source this build does
    /// not know) is left out, the other rows still read; the next home pass
    /// writes the whole file anew.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        rows = (try container.decodeIfPresent([LenientRow].self, forKey: .rows) ?? []).compactMap(\.row)
        passAtMs = try container.decodeIfPresent(Double.self, forKey: .passAtMs)
    }

    private struct LenientRow: Decodable {
        let row: WidgetSourceRow?

        init(from decoder: Decoder) throws {
            // bearable, because a row that does not read is one title fewer until the next pass
            row = try? WidgetSourceRow(from: decoder)
        }
    }

    static var url: URL? {
        AppGroup.containerURL?.appendingPathComponent("continue-rows.json")
    }

    /// Nil without a file, which is no error (the app has not written yet);
    /// a file that does not read says why in the log.
    static func load() -> ContinueRows? {
        if case .rows(let rows) = readFile() { return rows }
        return nil
    }

    /// What reading the file found: no file, a file that does not read, or
    /// its rows.
    enum Read: Equatable {
        case absent
        case unreadable
        case rows(ContinueRows)
    }

    /// The reading of the file's bytes (`Data(contentsOf:)` in `readFile`);
    /// nil bytes is no file. Pure.
    static func read(data: Data?) -> Read {
        Self.rows(AppGroupFile.read(ContinueRows.self, data: data))
    }

    /// The reading of the file: no file, a file that does not read (also
    /// one the system does not open), or its rows.
    static func readFile() -> Read {
        Self.rows(AppGroupFile.readFile(ContinueRows.self, at: url, label: "continue rows"))
    }

    private static func rows(_ read: AppGroupFile.Read<ContinueRows>) -> Read {
        switch read {
        case .absent: .absent
        case .unreadable: .unreadable
        case .value(let rows): .rows(rows)
        }
    }

    /// Whether a cut of the stored rows may write: a file that is there and
    /// does not read is no empty list, and the cut leaves it. Pure.
    static func mayCut(_ read: Read) -> Bool {
        read != .unreadable
    }

    /// Says whether the file was written; only `ContinueRowsWriter` calls it.
    func save() -> Bool {
        guard let url = Self.url, let data = try? JSONEncoder().encode(self) else { return false }
        return (try? data.write(to: url, options: .atomic)) != nil
    }
}

/// What a "Continue" widget shows: its rows (large and medium, when it has
/// any), else the one last played title, and only without any snapshot
/// that nothing was played yet.
nonisolated enum ContinueFace: Equatable, Sendable {
    case rows
    case oneTitle
    case nothingYet

    static func of(showsRowsAtThisSize: Bool, hasRows: Bool, hasSnapshot: Bool) -> ContinueFace {
        if showsRowsAtThisSize, hasRows { return .rows }
        return hasSnapshot ? .oneTitle : .nothingYet
    }
}

/// What lies behind a "Continue" widget, to its every edge: the cover in
/// both home sizes while it shows its one title, nothing on the lock screen,
/// which draws its own material and carries no cover in one tone.
nonisolated enum ContinueGround: Equatable, Sendable {
    case clear, cover, system

    static func of(_ family: WidgetFamily, face: ContinueFace) -> ContinueGround {
        if family == .accessoryRectangular || family == .accessoryCircular { return .clear }
        return face == .oneTitle ? .cover : .system
    }
}

/// What the medium "Continue" shows.
nonisolated enum ContinueMediumContent: String, Sendable, AppEnum {
    case lastHeard
    case twoSources

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Content"
    static let caseDisplayRepresentations: [ContinueMediumContent: DisplayRepresentation] = [
        .lastHeard: "Last Heard", .twoSources: "Two Sources",
    ]
}

/// The settings of the "Continue" widget, each size its own: the large one
/// switches sources on and off, the medium one shows the titles heard last
/// or the newest title of two chosen sources; the other sizes have none.
struct ContinueWidgetSettings: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Continue Listening"
    /// Settings of a widget, not an action: not listed in Shortcuts.
    static let isDiscoverable = false

    @Parameter(title: "Audiobooks", default: true)
    var audiobooks: Bool
    @Parameter(title: "Podcasts", default: true)
    var podcasts: Bool
    @Parameter(title: "Music", default: true)
    var music: Bool
    @Parameter(title: "Radio", default: true)
    var radio: Bool
    @Parameter(title: "Content", default: .lastHeard)
    var mediumContent: ContinueMediumContent
    @Parameter(title: "First Source", default: .audiobooks)
    var firstSource: WidgetSource
    @Parameter(title: "Second Source", default: .podcasts)
    var secondSource: WidgetSource

    static var parameterSummary: some ParameterSummary {
        When(widgetFamily: .equalTo, .systemLarge) {
            Summary {
                \.$audiobooks
                \.$podcasts
                \.$music
                \.$radio
            }
        } otherwise: {
            When(widgetFamily: .equalTo, .systemMedium) {
                When(\.$mediumContent, .equalTo, .twoSources) {
                    Summary {
                        \.$mediumContent
                        \.$firstSource
                        \.$secondSource
                    }
                } otherwise: {
                    Summary {
                        \.$mediumContent
                    }
                }
            } otherwise: {
                Summary()
            }
        }
    }

    /// The rows these settings ask for; `large` is the widget's size.
    func layout(large: Bool) -> WidgetRows.Layout {
        if large {
            let switchedOn: [WidgetSource: Bool] = [.audiobooks: audiobooks, .podcasts: podcasts, .music: music, .radio: radio]
            return .large(Set(WidgetSource.allCases.filter { switchedOn[$0] == true }))
        }
        return mediumContent == .twoSources ? .mediumSources(firstSource, secondSource) : .mediumRecent
    }
}

/// The one reading of a file the app leaves in the app group for a widget.
nonisolated enum AppGroupFile {
    /// What reading the file found: no file, a file that does not read, or
    /// its value.
    enum Read<Value> {
        case absent
        case unreadable
        case value(Value)
    }

    /// The reading of the file's bytes; nil bytes is no file. Pure.
    static func read<Value: Decodable>(_ type: Value.Type, data: Data?) -> Read<Value> {
        guard let data else { return .absent }
        do {
            return .value(try JSONDecoder().decode(type, from: data))
        } catch {
            return .unreadable
        }
    }

    /// The reading of the file at `url`: no file, a file that does not read
    /// (also one the system does not open, said with its domain and code,
    /// which carry no path of the container), or its value.
    static func readFile<Value: Decodable>(_ type: Value.Type, at url: URL?, label: String) -> Read<Value> {
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return .absent }
        do {
            let found = read(type, data: try Data(contentsOf: url))
            if case .unreadable = found {
                WidgetLog.logger.error("WIDGET \(label, privacy: .public) not read: the file does not decode")
            }
            return found
        } catch {
            let failure = error as NSError
            WidgetLog.logger.error("WIDGET \(label, privacy: .public) not opened: \(failure.domain, privacy: .public) \(failure.code, privacy: .public)")
            return .unreadable
        }
    }
}

/// The cover thumbnails a widget reads from the app group, which loads
/// nothing from the network: one store per widget, told apart by the
/// prefix of its files, so one widget's clean-up never takes another's
/// covers.
nonisolated struct WidgetCoverStore: Sendable {
    let prefix: String
    /// The thumbnail's longest side in pixels.
    let pixel: CGFloat

    /// "Up Next": the cover stands 26 pt high in the widget, at three
    /// pixels per point with room to spare.
    static let upNext = WidgetCoverStore(prefix: "upnext-cover-", pixel: 96)
    /// The rows of the large and medium "Continue": the cover stands up
    /// to 44 pt high, at three pixels per point.
    static let continueRows = WidgetCoverStore(prefix: "continue-cover-", pixel: 132)

    /// The thumbnail file of a title: a stable name from its id (FNV-1a),
    /// so a list that only reorders keeps its files.
    func name(for id: String) -> String {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in id.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return prefix + String(hash, radix: 16) + ".png"
    }

    func url(named name: String) -> URL? {
        AppGroup.containerURL?.appendingPathComponent(name)
    }

    /// The cover files to remove: every thumbnail of this store the
    /// widget's snapshot no longer names.
    func stale(in names: [String], keeping kept: Set<String>) -> [String] {
        names.filter { $0.hasPrefix(prefix) && !kept.contains($0) }.sorted()
    }

    func write(_ data: Data, named name: String) -> Bool {
        guard let url = url(named: name) else {
            WidgetLog.logger.error("WIDGET cover not saved: no app group container")
            return false
        }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            let failure = error as NSError
            WidgetLog.logger.error("WIDGET cover not saved: \(failure.domain, privacy: .public) \(failure.code, privacy: .public)")
            return false
        }
    }
}

/// Preview of the podcast "Up Next" queue for the home-screen widget. The app
/// writes on every queue change (see `PlayQueue.save`), the widget reads.
/// Via the App Group container, since it is a separate process.
nonisolated struct PodcastQueueSnapshot: Codable {
    struct Item: Codable {
        var title: String
        var show: String?
        /// The file of the entry's cover thumbnail in the app group
        /// (`WidgetCoverStore.upNext`); the medium widget shows it when it
        /// is there.
        var cover: String?
        /// The app's placeholder symbol for the entry's kind, shown while
        /// there is no cover.
        var placeholder: String?
    }
    var items: [Item]

    /// How many entries the medium widget lists with their covers; the app
    /// leaves a thumbnail for each of them.
    static let coveredCount = 4

    static var url: URL? {
        AppGroup.containerURL?.appendingPathComponent("podcast-queue-snapshot.json")
    }

    static func load() -> PodcastQueueSnapshot? {
        if case .value(let snapshot) = AppGroupFile.readFile(PodcastQueueSnapshot.self, at: url, label: "up next") {
            return snapshot
        }
        return nil
    }

    func save() {
        guard let url = Self.url else {
            WidgetLog.logger.error("WIDGET queue snapshot not saved: no app group container")
            return
        }
        // The step that failed, in fixed words: the widget has no FailureReason,
        // and the stock of free descriptions holds only the two lines above.
        let data: Data
        do {
            data = try JSONEncoder().encode(self)
        } catch {
            WidgetLog.logger.error("WIDGET queue snapshot not saved: it does not encode")
            return
        }
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            WidgetLog.logger.error("WIDGET queue snapshot not saved: the file does not write")
        }
    }
}
