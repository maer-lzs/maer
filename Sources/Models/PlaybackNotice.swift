// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A short notice about playback: where the current state comes from, how
/// it is saved, or why playback stopped. Fixed, checked labels instead of
/// free text. Every notice goes into the log; which ones show as the pill,
/// and for how long, says `NoticeRule`.
nonisolated enum PlaybackNotice: Equatable, Sendable {
    case saved
    case serverAdopted
    case localUsed
    case queued
    case offline
    case conflict
    case trackFailed
    case streamFailed
    /// The playing item could not be loaded; the cause picks the symbol.
    case loadFailed(NoticeCause)
    /// A downloaded file could not be read; the track plays on from the server.
    case downloadUnreadable
    /// A downloaded file could not be read and nothing can take over.
    case downloadUnreadableOffline
    /// Saving the position failed for another reason than the network
    /// (an expired sign-in, a server error).
    case syncFailed
    /// A title could not be opened; the sentence says why, the cause picks
    /// the symbol.
    case openFailed(String, NoticeCause)
    /// The player holds a title it cannot play (no track, not loadable, no
    /// audio session); the sentence says which.
    case cannotPlay(String)
    /// Playback waits on a stream that stopped delivering; it stands while
    /// the wait lasts.
    case waitingForNetwork
    /// The server refused a bookmark made on this device for good; it
    /// stays on the device and is not sent again.
    case bookmarkRefused
    /// A song could not be reached and was left out; playback goes on.
    case songSkipped

    /// The case without its payload, so a table can name every case and a
    /// new one without a row is caught.
    enum Kind: String, CaseIterable, Sendable, Codable {
        case saved, serverAdopted, localUsed, queued, offline, conflict
        case trackFailed, streamFailed, loadFailed, downloadUnreadable, downloadUnreadableOffline
        case syncFailed, openFailed, cannotPlay, waitingForNetwork, bookmarkRefused, songSkipped
    }

    var kind: Kind {
        switch self {
        case .saved: return .saved
        case .serverAdopted: return .serverAdopted
        case .localUsed: return .localUsed
        case .queued: return .queued
        case .offline: return .offline
        case .conflict: return .conflict
        case .trackFailed: return .trackFailed
        case .streamFailed: return .streamFailed
        case .loadFailed: return .loadFailed
        case .downloadUnreadable: return .downloadUnreadable
        case .downloadUnreadableOffline: return .downloadUnreadableOffline
        case .syncFailed: return .syncFailed
        case .openFailed: return .openFailed
        case .cannotPlay: return .cannotPlay
        case .waitingForNetwork: return .waitingForNetwork
        case .bookmarkRefused: return .bookmarkRefused
        case .songSkipped: return .songSkipped
        }
    }

    var label: String {
        switch self {
        case .saved: return String(localized: "Progress saved")
        case .serverAdopted: return String(localized: "Adopted server position")
        case .localUsed: return String(localized: "Using local position")
        case .queued: return String(localized: "Offline: queued for sync")
        case .offline: return String(localized: "Offline: progress saved locally")
        case .conflict: return String(localized: "You were further along")
        case .trackFailed: return String(localized: "Playback error: track unavailable")
        case .songSkipped: return String(localized: "A song could not be reached and was skipped.")
        case .streamFailed: return String(localized: "Stream unavailable: the station could not be reached")
        case .loadFailed(.network): return String(localized: "No connection. Tap play once you are online again.")
        case .loadFailed(.lostSongs): return String(localized: "Three songs could not be reached. Tap play to try again.")
        case .loadFailed: return String(localized: "Could not load. Tap play to try again.")
        case .downloadUnreadable: return String(localized: "Download unreadable, playing from the server")
        case .downloadUnreadableOffline: return String(localized: "Download unreadable. Online it plays from the server.")
        case .syncFailed: return String(localized: "Progress is not being saved")
        case .openFailed(let sentence, _): return sentence
        case .cannotPlay(let sentence): return sentence
        case .waitingForNetwork: return String(localized: "Waiting for the network…")
        case .bookmarkRefused:
            return String(localized: "The server refused a bookmark made on this device. It stays on this device and is not sent again.")
        }
    }

    /// Whether a tap on the pill leads to a decision instead of the log: a
    /// conflict holds every write of its title until the person decides,
    /// and the question stands in the full player.
    var leadsToDecision: Bool { self == .conflict }

    /// Whether a tap on the pill leads to the switches of the sources: the
    /// title did not open because its source is off.
    var leadsToSources: Bool {
        guard case .openFailed(let sentence, _) = self else { return false }
        return FreeCatalog.SourceSwitchedOff.isSaid(by: sentence)
    }

    /// The few words a held error says on the playback bar's second line,
    /// in place of the time, once its pill is gone. Nil for every notice
    /// that is no held error.
    var barWords: String? {
        switch self {
        case .trackFailed: return String(localized: "track unavailable")
        case .streamFailed: return String(localized: "not reachable")
        case .loadFailed: return String(localized: "not loaded")
        case .downloadUnreadableOffline: return String(localized: "download unreadable")
        case .cannotPlay: return String(localized: "cannot play")
        case .saved, .serverAdopted, .localUsed, .queued, .offline, .conflict, .downloadUnreadable,
             .syncFailed, .openFailed, .waitingForNetwork, .bookmarkRefused, .songSkipped:
            return nil
        }
    }

    var icon: String {
        switch self {
        case .saved: return "checkmark.icloud"
        case .serverAdopted: return "arrow.down.circle"
        case .localUsed: return "internaldrive"
        case .queued: return "icloud.and.arrow.up"
        case .offline: return "icloud.slash"
        case .conflict: return "exclamationmark.triangle"
        case .trackFailed: return "exclamationmark.triangle"
        case .streamFailed: return "exclamationmark.triangle"
        case .loadFailed(let cause): return cause.icon
        case .downloadUnreadable: return "icloud.and.arrow.down"
        case .downloadUnreadableOffline: return "exclamationmark.triangle"
        case .syncFailed: return "exclamationmark.icloud"
        case .openFailed(_, let cause): return cause.icon
        case .cannotPlay: return "exclamationmark.triangle"
        case .waitingForNetwork: return "wifi.exclamationmark"
        case .bookmarkRefused: return "bookmark.slash"
        case .songSkipped: return "forward.end"
        }
    }
}

/// Why an item could not be loaded, as far as its error tells. Only a cause
/// that is surely the network gets the network symbol; a server, a file and
/// an error nobody can read get the warning triangle, because not knowing
/// is not the network. A device that has played nothing yet is no fault and
/// gets the info symbol.
nonisolated enum NoticeCause: String, Equatable, Sendable, Codable {
    case network
    /// The device may be online: nobody knows the name of the server, as
    /// that of a home server while its VPN is off.
    case nameNotFound
    case server
    case file
    case unknown
    case nothingYet
    /// Three songs in a row could not be reached (`FailedLoad.lostSongLimit`).
    case lostSongs

    var icon: String {
        switch self {
        case .network, .nameNotFound: "wifi.exclamationmark"
        case .nothingYet: "info.circle"
        case .server, .file, .unknown, .lostSongs: "exclamationmark.triangle"
        }
    }

    /// URL loading codes that mean this device has no way out.
    private static let offlineCodes: Set<Int> = [
        NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorDataNotAllowed,
        NSURLErrorInternationalRoamingOff,
    ]
    private static let nameCodes: Set<Int> = [NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed]
    /// URL loading codes AVFoundation sets when the host answered and
    /// refused (measured: 401 is -1013, 404 is -1100, 500 and 503 are
    /// -1008), or when nothing listens at a reachable address (-1004).
    private static let serverCodes: Set<Int> = [
        NSURLErrorUserAuthenticationRequired, NSURLErrorFileDoesNotExist, NSURLErrorResourceUnavailable,
        NSURLErrorBadServerResponse, NSURLErrorCannotConnectToHost, NSURLErrorUserCancelledAuthentication,
    ]
    /// The status AVFoundation puts under a local file it cannot find
    /// (measured: `AVFoundationErrorDomain -11800` over this code).
    private static let missingFileStatus = -17913

    /// Whether every song fails alike: none is left out, and a stop names
    /// this cause.
    var concernsEverySong: Bool { self == .network || self == .nameNotFound }

    /// The cause of a load failure. Without the network, it is the network,
    /// whatever the error says.
    static func of(_ error: Error?, online: Bool) -> NoticeCause {
        guard online else { return .network }
        guard let error = error as NSError? else { return .unknown }
        if error.domain == NSURLErrorDomain {
            if offlineCodes.contains(error.code) { return .network }
            if nameCodes.contains(error.code) { return .nameNotFound }
            if serverCodes.contains(error.code) { return .server }
            return .unknown
        }
        if error.domain == NSCocoaErrorDomain, (NSFileNoSuchFileError...NSFileReadUnknownError).contains(error.code) {
            return .file
        }
        let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError
        if error.domain == "AVFoundationErrorDomain", underlying?.code == missingFileStatus {
            return .file
        }
        return .unknown
    }
}

/// Where a held error stands: in the pill while the pill shows it and has
/// room, else on a line of its own, so a title that cannot start says why
/// exactly once in every position, never twice and never not at all. The
/// full player puts the line under its controls, the playback bar puts it
/// on its second line. Pure: the channel hands in what the pill shows and
/// the error it holds, the overlay whether the pill has room.
nonisolated enum NoticePlacement {
    /// The held error that the pill does not say: its time is up, a short
    /// notice lies over it, or the pill has no room.
    static func heldOutsidePill(shown: PlaybackNotice?, held: PlaybackNotice?, pillHasRoom: Bool = true) -> PlaybackNotice? {
        guard let held, NoticeRule.answer(held.kind).isError else { return nil }
        return pillHasRoom && shown == held ? nil : held
    }

    static func lineUnderControls(shown: PlaybackNotice?, held: PlaybackNotice?, pillHasRoom: Bool) -> String? {
        heldOutsidePill(shown: shown, held: held, pillHasRoom: pillHasRoom)?.label
    }

    /// Every line under the controls: the notice placed there, then the
    /// failure that lasts beyond the pill. Two failures can map to the same
    /// sentence (`ErrorSentence.of`); a sentence shows once, so it is never
    /// said twice and the lines keep distinct identities.
    static func linesUnderControls(shown: PlaybackNotice?, held: PlaybackNotice?, pillHasRoom: Bool,
                                   error: String?) -> [String] {
        var lines: [String] = []
        for line in [lineUnderControls(shown: shown, held: held, pillHasRoom: pillHasRoom), error].compactMap({ $0 })
        where !lines.contains(line) {
            lines.append(line)
        }
        return lines
    }
}

/// Which notice shows as the pill and for how long. Pure: the channel feeds
/// it the events and keeps the state.
nonisolated enum NoticeRule {
    struct Answer: Equatable, Sendable {
        /// Shows as the pill. Otherwise the notice only goes into the log.
        let pops: Bool
        /// Is held until the next start of playback, because it describes
        /// a state (playback stopped), not a moment.
        let holdsUntilPlay: Bool
        /// An error pushes any notice aside; an info pushes no error aside.
        let isError: Bool

        /// The pill goes after the short time. Only the wait keeps it; a
        /// held error stays held behind it and stands on a line of its own
        /// (`NoticePlacement.heldOutsidePill`).
        var pillExpires: Bool { pops && (!holdsUntilPlay || isError) }
    }

    static func answer(_ kind: PlaybackNotice.Kind) -> Answer {
        switch kind {
        case .saved, .queued, .offline:
            return Answer(pops: false, holdsUntilPlay: false, isError: false)
        case .bookmarkRefused:
            // Said once per refusal under Notices; it is about a bookmark,
            // not about what plays now, so no pill over playback.
            return Answer(pops: false, holdsUntilPlay: false, isError: false)
        case .serverAdopted, .localUsed, .songSkipped:
            return Answer(pops: true, holdsUntilPlay: false, isError: false)
        case .conflict, .downloadUnreadable, .syncFailed, .openFailed:
            return Answer(pops: true, holdsUntilPlay: false, isError: true)
        case .trackFailed, .streamFailed, .loadFailed, .downloadUnreadableOffline, .cannotPlay:
            return Answer(pops: true, holdsUntilPlay: true, isError: true)
        case .waitingForNetwork:
            // It describes a state, the wait, so it holds; it is no error,
            // so it pushes no error aside. The stream running again ends it.
            return Answer(pops: true, holdsUntilPlay: true, isError: false)
        }
    }

    /// What the pill shows, and the held notice: a stopping error, which
    /// outlasts its pill, or the wait.
    struct State: Equatable, Sendable {
        var shown: PlaybackNotice?
        var held: PlaybackNotice?
    }

    enum Event: Equatable, Sendable {
        case show(PlaybackNotice)
        /// The short notice's time is up.
        case expired(PlaybackNotice)
        /// Playback started: a stopping error no longer describes the state.
        case played
        /// Another title took over: the old one's error is not its error.
        case titleChanged
        /// The stream delivers again, or the wait ended otherwise: the wait
        /// no longer describes the state; a stopping error stays.
        case streamResumed
    }

    static func next(_ state: State, _ event: Event) -> State {
        var state = state
        switch event {
        case .show(let notice):
            let incoming = answer(notice.kind)
            guard incoming.pops else { return state }
            // Playback goes on behind the song: a stopping error is over.
            if notice == .songSkipped { state = next(state, .played) }
            // An info pushes aside no error, neither the pill nor the held
            // one whose pill is gone.
            let errorStands = [state.shown, state.held].contains { $0.map { answer($0.kind).isError } ?? false }
            if errorStands, !incoming.isError { return state }
            state.shown = notice
            if incoming.holdsUntilPlay { state.held = notice }
        case .expired(let notice):
            // A held wait comes back after a short notice laid itself over
            // it; a held error stays held without its pill.
            guard state.shown == notice, answer(notice.kind).pillExpires else { return state }
            state.shown = state.held.flatMap { answer($0.kind).isError ? nil : $0 }
        case .played, .titleChanged:
            if let held = state.held, state.shown == held { state.shown = nil }
            state.held = nil
        case .streamResumed:
            guard state.held == .waitingForNetwork else { return state }
            if state.shown == .waitingForNetwork { state.shown = nil }
            state.held = nil
        }
        return state
    }
}

/// When a stalled stream says so. Pure: the channel asks it when its timer
/// fires, with how long the player has waited on the stream. A wait never
/// stops playback: AVFoundation fetches a stalled stream again by itself
/// (measured after about 60 s, then every 4 to 30 s) and plays on, and a
/// stop would turn that into a start by hand.
nonisolated enum StallRule {
    /// Waiting this long on the stream shows `waitingForNetwork`.
    static let hintAfterSeconds: Double = 5

    static func hints(waitedSeconds: Double, hintAfter: Double = hintAfterSeconds) -> Bool {
        waitedSeconds >= hintAfter
    }
}

/// One line of the notice log: the notice as it was said, when, and for
/// which title. Local only; nothing carries it to another device.
nonisolated struct NoticeLogEntry: Codable, Equatable, Sendable, Identifiable {
    let id: UUID
    let at: Double
    let kind: PlaybackNotice.Kind
    let label: String
    let icon: String
    let title: String?
    /// The title the line is about, or the namespace alone for a draw of a
    /// whole catalogue; nil for none, and in a line of a build that did not
    /// note it.
    var itemId: String?
    /// The account at Audiobookshelf the line waits for: another person is
    /// signed in there. Nil for a line that shows.
    var heldFor: AccountStamp?

    /// The log keeps at most `limit` lines and none older than `maxAge`
    /// seconds, newest last.
    static let limit = 200
    static let maxAge: Double = 7 * 24 * 3600

    static func trimmed(_ entries: [NoticeLogEntry], now: Double) -> [NoticeLogEntry] {
        Array(young(entries, now: now).suffix(limit))
    }

    /// Lines that wait for somebody go by their age alone: the lines of who
    /// is signed in now push none of them out.
    static func young(_ entries: [NoticeLogEntry], now: Double) -> [NoticeLogEntry] {
        entries.filter { now - $0.at <= maxAge }
    }

    /// The line as it waits for `account`; one that waits already, or names
    /// no title of Audiobookshelf's, as it is.
    func held(for account: AccountStamp) -> NoticeLogEntry {
        guard heldFor == nil, namesATitleOfAudiobookshelf else { return self }
        var line = self
        line.heldFor = account
        return line
    }

    /// Whether the line names a title of Audiobookshelf's. One that names a
    /// title without its id may, so it counts.
    var namesATitleOfAudiobookshelf: Bool { itemId.map(ItemNamespace.isAudiobookshelf) ?? (title != nil) }
}

/// The notice log as it lies on disk, read line by line: a line this build
/// cannot read (a kind a later build wrote) drops alone, the lines around it
/// stay. Before, one such line made the whole document unreadable, and the
/// log started empty. The dropped line is not carried on for a later build,
/// as other stores carry what they cannot read: the log stays on this
/// device (its document is in no carrier), so no other device loses a
/// line, and it keeps a week at most.
nonisolated struct NoticeLogLines: Decodable, Sendable {
    let lines: [NoticeLogEntry]

    init(from decoder: Decoder) throws {
        var list = try decoder.unkeyedContainer()
        var read: [NoticeLogEntry] = []
        while !list.isAtEnd {
            if let line = try list.decode(KeptLine.self).line { read.append(line) }
        }
        lines = read
    }

    /// One line, or none when it does not read in this build.
    private struct KeptLine: Decodable {
        let line: NoticeLogEntry?
        init(from decoder: Decoder) throws {
            // bearable, because a line of another form is one line, not the log
            line = try? NoticeLogEntry(from: decoder)
        }
    }
}
