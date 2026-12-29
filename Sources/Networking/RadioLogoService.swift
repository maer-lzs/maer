// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import UIKit
import OSLog

/// The radio-logo fallback chain BEHIND the gated favicon.
/// Wikidata P154 first, then the homepage apple-touch-icon, then nothing
/// (placeholder). Reuses the portrait chain's manners: identifying UA,
/// ~1 req/s politeness, session cache INCLUDING negatives (a no-hit never
/// re-asks), opt-out on the network-services page (`radioLogoChainEnabled`).
/// Images ride the shared ImageCache (persistent).
actor RadioLogoService {
    static let shared = RadioLogoService()

    /// The wire the chain fetches over and the store its results live in.
    /// Both are handed in so a witness can run the WHOLE chain against a
    /// fake host and read the store afterwards; the app passes nothing.
    /// The store comes as a suite name, opened here: a `UserDefaults`
    /// cannot be sent into an actor, and the suite is the same object for
    /// whoever opens it.
    typealias Wire = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse?)
    private let wire: Wire
    private let defaults: UserDefaults

    /// The switch of Wikidata and Wikimedia, asked at every question.
    private let switchOn: @Sendable () -> Bool
    /// The switch of the station catalog, asked before every search in it.
    private let catalogOn: @Sendable () -> Bool

    init(wire: @escaping Wire = { try await HTTP.data(for: $0, lane: .stream, still: RadioLogoService.still($0.url)) },
         suite: String? = nil,
         switchOn: @escaping @Sendable () -> Bool = { AppStorageKeys.radioLogoChainEnabledValue },
         catalogOn: @escaping @Sendable () -> Bool = { ExternalSources.isAllowed(ExternalSources.radioBrowser) }) {
        self.wire = wire
        self.switchOn = switchOn
        self.catalogOn = catalogOn
        self.defaults = suite.flatMap { UserDefaults(suiteName: $0) } ?? AppStorageKeys.store
    }

    /// The question for a request of the chain that waits at the door: the
    /// switch of Wikimedia, and at a server of Radio Browser that of the
    /// station catalog as well.
    nonisolated static func still(_ url: URL?) -> StillAllowed {
        guard let host = url?.host()?.lowercased(), ExternalSources.radioBrowser.hosts.contains(host) else {
            return ExternalSources.still(ExternalSources.wikimedia)
        }
        return ExternalSources.still(ExternalSources.wikimedia, ExternalSources.radioBrowser)
    }

    private var cache: [String: URL?] = [:]   // stationID → resolved logo URL (nil = negative)

    /// Resolved chain results PERSIST, in the door's one directory under
    /// `radio|<station id>`. The chain runs ONCE per station, not once per
    /// session. Negatives carry a span (14 days) so a station
    /// that gains a logo is retried eventually; a found logo never expires.
    private static let memoPrefix = "radio|"
    private static let commonsValuePrefix = "commons:"
    private static let negativeTTL: TimeInterval = 14 * 24 * 3600
    private var persistedLoaded = false
    /// Stations whose chain FAILED in this session. Not persisted. A failed
    /// run says nothing about the station. But the diagnosis needs
    /// it, because a failure and an unfinished run both leave the store empty.
    private(set) var failedThisSession: Set<String> = []

    /// The one Commons render width. The URL is built at READ time from the
    /// persisted FILE NAME, so the next width change needs no migration.
    nonisolated static let commonsWidth = 800

    /// The rule the poisoning broke, as a pure decision: a run that
    /// FAILED says nothing about the station and must not be written down.
    /// Neither as a negative nor at all. Only a clean run may be booked,
    /// with its hit or as a clean no-hit. The chain books through this
    /// answer and nothing else.
    nonisolated static func booking(_ outcome: ChainOutcome) -> Booking {
        switch outcome {
        case .hit(let url, let commonsFile, _): return .store(url, commonsFile: commonsFile)
        case .noHit: return .store(nil, commonsFile: nil)
        case .unaddressed: return .keep
        case .failed(let stage), .unsure(let stage): return .skip(stage: stage)
        }
    }

    /// What a finished run writes down: a hit or a clean no-hit, or nothing.
    /// `keep` writes nothing and counts nothing: the run asked what it
    /// could, and its no holds for no rule.
    nonisolated enum Booking: Equatable, Sendable {
        case store(URL?, commonsFile: String?)
        case skip(stage: String)
        case keep
    }

    /// Family stage of the TABLE: an exact entry first; else the longest
    /// curated name that starts the folded name at a word boundary ("bigFM
    /// NRW" carries the bigFM mark). Measured: 12 of 122 initial-showing core
    /// stations covered by exactly this rule, 0 false heads. An OWN entry
    /// always wins (order, not
    /// luck). And truncated catalog heads ("…") never match a prefix.
    ///
    /// The table is keyed by name alone, and two countries can have a
    /// station of one name. A station whose country is known takes only the
    /// mark of a name listed in that country (`curatedHomes`).
    nonisolated static func curatedFile(forName name: String, countryCode: String? = nil) -> String? {
        let country = countryCode?.trimmingCharacters(in: .whitespaces).uppercased() ?? ""
        func isAtHome(_ key: String) -> Bool {
            guard !country.isEmpty, let homes = curatedHomes[key] else { return true }
            return homes.contains(country)
        }
        if let file = RadioLogoData.commonsFile(forName: name), isAtHome(name) { return file }
        let lowered = name.lowercased()
        var best: (key: String, file: String)?
        for (key, file) in RadioLogoData.commonsFiles where key.count >= 4 {
            let head = key.lowercased()
            guard lowered.count > head.count, lowered.hasPrefix(head), isAtHome(key) else { continue }
            let next = lowered[lowered.index(lowered.startIndex, offsetBy: head.count)]
            guard !next.isLetter, !next.isNumber else { continue }
            if best == nil || key.count > best!.key.count { best = (key, file) }
        }
        return best?.file
    }

    /// The countries whose station lists carry a name of the logo table. The
    /// table was made from these lists, so they say where its names are at
    /// home; a name in none of them is absent here and holds everywhere.
    nonisolated private static let curatedHomes: [String: Set<String>] = {
        var lists = RadioWikidataCores.tables
        for code in ["DE", "AT", "CH"] {
            lists[code, default: []] += RadioListenerCores.everyName(countryCode: code)
                + RadioListenerCores.resolutionAliases(countryCode: code).values.flatMap { $0 }
        }
        var homes: [String: Set<String>] = [:]
        for (code, names) in lists {
            for name in names where RadioLogoData.commonsFile(forName: name) != nil {
                homes[name, default: []].insert(code)
            }
        }
        return homes
    }()

    /// The picture the catalog names for a station, as far as it may be
    /// loaded (`mayLoad`): the address for a surface that loads it itself.
    @MainActor static func catalogIcon(of station: RadioStation) -> URL? {
        station.faviconURL.flatMap { URL(string: $0) }.flatMap { mayLoad($0) ? $0 : nil }
    }

    /// Whether a station's picture at this address may be loaded. With the
    /// switch of Wikidata and Wikimedia off their hosts are asked for
    /// nothing: only a picture already on this device is shown. An address
    /// elsewhere (the station's own site) is not theirs to hold.
    @MainActor static func mayLoad(_ url: URL, switchOn: Bool = AppStorageKeys.radioLogoChainEnabledValue) -> Bool {
        switchOn || !isWikimedia(url) || Artwork.holds(url)
    }

    nonisolated static func isWikimedia(_ url: URL) -> Bool {
        url.host.map { ExternalSources.wikimedia.hosts.contains($0.lowercased()) } ?? false
    }

    /// What the chain has STORED per station. For the diagnosis surface, which
    /// must read the state without re-running anything.
    ///
    /// `resolvedAt` is part of the answer, not decoration: a result stored
    /// weeks ago says only that the station was resolved SOMETIME, which is a
    /// different claim from "the display resolved it just now". Without the age
    /// the report cannot tell a fresh success from an old one, and a diagnosis
    /// that cannot separate those answers the wrong question.
    nonisolated static func storedOutcomes(defaults: UserDefaults = AppStorageKeys.store)
        -> [String: (hasLogo: Bool, attempted: Bool, resolvedAt: Double)] {
        Artwork.Memo.entries(prefix: memoPrefix, defaults: defaults)
            .mapValues { (hasLogo: $0.value != nil, attempted: true, resolvedAt: $0.resolvedAt) }
    }

    /// The URL a stored entry answers with today. For the diagnosis, which has
    /// to report what the tile ACTUALLY tries to load, not what was resolved.
    nonisolated static func storedURLs(defaults: UserDefaults = AppStorageKeys.store) -> [String: URL] {
        Artwork.Memo.entries(prefix: memoPrefix, defaults: defaults)
            .compactMapValues { storedURL($0.value) }
    }

    /// The current gate signature. Deliberately DERIVED from the thresholds
    /// instead of a hand-counted version: nobody has to remember to bump it.
    /// That is exactly the trap the 400→800 width fell into.
    nonisolated static var gateSignature: String {
        "\(RadioFaviconGate.minSide)-\(RadioFaviconGate.touchIconMinSide)-no:\(noRule)"
    }

    /// The rule of a stored no, read off the booking itself: the kinds of
    /// outcome that `booking` writes down as a no. A no holds only under the
    /// rule that made it, so a change of which outcomes book one changes the
    /// signature without a hand-kept counter.
    nonisolated static var noRule: String {
        OutcomeKind.allCases
            .filter { booking($0.sample) == .store(nil, commonsFile: nil) }
            .map(\.rawValue)
            .joined(separator: "+")
    }

    /// The kinds of a run's outcome, one sample each. `ChainOutcome.kind`
    /// switches over every outcome, so a new outcome needs its kind here.
    nonisolated enum OutcomeKind: String, CaseIterable, Sendable {
        case hit, noHit, failed, unsure, unaddressed

        var sample: ChainOutcome {
            switch self {
            case .hit: return .hit(URL(fileURLWithPath: "/"), commonsFile: nil, stage: "sample")
            case .noHit: return .noHit
            case .failed: return .failed("sample")
            case .unsure: return .unsure("sample")
            case .unaddressed: return .unaddressed
            }
        }
    }

    /// The URL a stored value answers TODAY. A Commons file renders at the
    /// current width, a touch icon keeps its stored address.
    nonisolated static func storedURL(_ value: String?) -> URL? {
        guard let value else { return nil }
        if value.hasPrefix(commonsValuePrefix) {
            return ArtistPortraitLookup.commonsThumbURL(
                fileName: String(value.dropFirst(commonsValuePrefix.count)), width: commonsWidth)
        }
        return URL(string: value)
    }

    private func loadPersistedIfNeeded() {
        guard !persistedLoaded else { return }
        persistedLoaded = true
        // The directory applies the span and the gate rule: an expired no
        // and a no made under other thresholds are open again, a yes stays.
        for (id, answer) in Artwork.Memo.answers(prefix: Self.memoPrefix, under: Self.gateSignature,
                                                 defaults: defaults) {
            switch answer {
            case .found(let value): cache[id] = Self.storedURL(value)
            case .missing: cache[id] = URL?.none
            }
        }
    }

    // A stored positive never expires. So a result whose picture
    // stopped serving (frontend version paths) or whose size today's gates
    // would refuse (the 57-px stock) showed letters forever. The DISPLAY is
    // the witness: it re-opens the decision, it never books a negative.
    private static let displayFailsKey = "radioLogoDisplayFails"
    private static let displayFailsBeforeDiscard = 2

    /// The names of the chain's first stage: its hit, and its silence.
    private static let tableStage = "tabelle"
    private static let tableRender = "tabelle-render"

    /// The strikes of a file of the curated table stand beside those of the
    /// stations, under the file's name: a table that names another file
    /// starts without them.
    nonisolated private static func tableKey(_ file: String) -> String { "table|" + file }

    /// Whether a file of the table did not load often enough to be passed
    /// over. The chain then asks the file again as its first stage, so one
    /// that serves again comes back.
    nonisolated private static func isStruck(tableFile file: String, defaults: UserDefaults) -> Bool {
        let fails = defaults.dictionary(forKey: displayFailsKey) as? [String: Int] ?? [:]
        return (fails[tableKey(file)] ?? 0) >= displayFailsBeforeDiscard
    }

    nonisolated private static func strike(tableFile file: String, by count: Int, defaults: UserDefaults) {
        var fails = defaults.dictionary(forKey: displayFailsKey) as? [String: Int] ?? [:]
        CorruptStore.setAsideUnlessTable(of: Int.self, defaultsKey: displayFailsKey, defaults: defaults, label: "RADIO logo strikes")
        fails[tableKey(file)] = min((fails[tableKey(file)] ?? 0) + count, displayFailsBeforeDiscard)
        defaults.set(fails, forKey: displayFailsKey)
    }

    /// Drops the stored result so the chain re-decides. Deliberately NOT a
    /// stored no-hit: clearing opens the question again.
    /// The persist halves are nonisolated statics (UserDefaults is not
    /// Sendable across the actor hop); the actor wrappers below add the
    /// session-cache half.
    @discardableResult
    nonisolated static func discardStoredEntry(stationID: String,
                                               defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        guard Artwork.Memo.forget(memoPrefix + stationID, defaults: defaults) else { return false }
        clearDisplayStrikes(stationID: stationID, defaults: defaults)
        return true
    }

    /// A load failure WITH network up. Counted persistently (one failure per
    /// session is the 0nlineradio shape). The second discards. A single
    /// failure is never a verdict, so nothing happens on the first.
    /// Returns true when the entry was discarded.
    nonisolated static func registerDisplayFailure(stationID: String,
                                                   defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        var fails = defaults.dictionary(forKey: displayFailsKey) as? [String: Int] ?? [:]
        CorruptStore.setAsideUnlessTable(of: Int.self, defaultsKey: displayFailsKey, defaults: defaults, label: "RADIO logo strikes")
        let count = (fails[stationID] ?? 0) + 1
        if count >= displayFailsBeforeDiscard {
            fails.removeValue(forKey: stationID)
            defaults.set(fails, forKey: displayFailsKey)
            return discardStoredEntry(stationID: stationID, defaults: defaults)
        }
        fails[stationID] = count
        defaults.set(fails, forKey: displayFailsKey)
        return false
    }

    /// A successful display load clears the strike. Two failures must be
    /// consecutive, or flaky transport would erode healthy results.
    nonisolated static func clearDisplayStrikes(stationID: String,
                                                defaults: UserDefaults = AppStorageKeys.store) {
        var fails = defaults.dictionary(forKey: displayFailsKey) as? [String: Int] ?? [:]
        guard fails.removeValue(forKey: stationID) != nil else { return }
        CorruptStore.setAsideUnlessTable(of: Int.self, defaultsKey: displayFailsKey, defaults: defaults, label: "RADIO logo strikes")
        defaults.set(fails, forKey: displayFailsKey)
    }

    /// Which file of the table an address handed out belongs to.
    private var tableFiles: [URL: String] = [:]

    /// Counts a picture of the table that did not serve against its file. A
    /// result stored with that same picture goes with it, or it would answer
    /// in the table's place. False when the address did not come from the
    /// table.
    private func strikeTable(_ shown: URL?, stationID: String, by count: Int) -> Bool {
        guard let shown, let file = tableFiles[shown] else { return false }
        Self.strike(tableFile: file, by: count, defaults: defaults)
        if Self.isStruck(tableFile: file, defaults: defaults) {
            cache = cache.filter { $0.value != shown }
            givenUpThisSession.remove(stationID)
            if Self.storedURLs(defaults: defaults)[stationID] == shown {
                Self.discardStoredEntry(stationID: stationID, defaults: defaults)
            }
            Logger.library.notice("RADIO table logo passed over, it does not serve: \(file, privacy: .private)")
        }
        return true
    }

    /// Actor half: also clears the session cache so the chain runs again.
    /// `shown` is the address whose picture was judged.
    func discardStored(stationID: String, shown: URL? = nil, reason: String) {
        if strikeTable(shown, stationID: stationID, by: Self.displayFailsBeforeDiscard) { return }
        cache.removeValue(forKey: stationID)
        givenUpThisSession.remove(stationID)
        guard Self.discardStoredEntry(stationID: stationID, defaults: defaults) else { return }
        Logger.library.notice("RADIO stored result discarded (\(reason, privacy: .public)): \(LogId.of(stationID), privacy: .public) — chain re-decides")
    }

    func noteDisplayFailure(stationID: String, shown: URL? = nil) {
        if strikeTable(shown, stationID: stationID, by: 1) { return }
        if Self.registerDisplayFailure(stationID: stationID, defaults: defaults) {
            cache.removeValue(forKey: stationID)
            givenUpThisSession.remove(stationID)
            Logger.library.notice("RADIO stored result discarded (did not load twice): \(LogId.of(stationID), privacy: .public) — chain re-decides")
        }
    }

    /// The picture at this address was shown: only failures in a row count.
    func noteDisplayed(stationID: String, shown: URL) {
        Self.clearDisplayStrikes(stationID: stationID, defaults: defaults)
        if let file = tableFiles[shown] { Self.clearDisplayStrikes(stationID: Self.tableKey(file), defaults: defaults) }
    }

    private func persistResult(stationID: String, url: URL?, commonsFile: String?) {
        // Commons: the file name is the durable fact, the URL only today's
        // rendering of it. Touch icons have no file and keep their URL. A
        // found logo never expires; a clean no counts 14 days, under the
        // gate it was made under.
        let value = commonsFile.map { Self.commonsValuePrefix + $0 } ?? url?.absoluteString
        let now = Date().timeIntervalSince1970
        Artwork.Memo.remember(Self.memoPrefix + stationID, value: value,
                              until: value == nil ? now + Self.negativeTTL : nil,
                              under: Self.gateSignature, now: now, defaults: defaults)
    }

    /// A fetch has THREE outcomes, and collapsing them into `nil`
    /// is what poisoned the cache. A transport error looked exactly like
    /// "this station has no logo" and got written down for 14 days.
    enum FetchResult: Equatable {
        case data(Data)
        /// Reached the server, and there is nothing there: an empty body,
        /// or a status that says "not here" (404, 410).
        case empty
        /// No answer that says anything about the station: transport, a
        /// server error, or a REFUSAL (401, 403, 429).
        case failed
    }

    /// Which of the outcomes a non-2xx status is. Only a real "not there"
    /// is a clean no; a refusal and a server error say nothing about the
    /// station and must never be booked. Before this rule everything below
    /// 500 counted as a clean no, so a throttled or blocking host took a
    /// station's logo away for the whole negative span. The stream lane
    /// has no retry ladder by design, so the meaning is final here.
    nonisolated static func fetchResult(forStatus status: Int) -> FetchResult {
        StatusMeaning.from(status: status).isAbsence ? .empty : .failed
    }

    private func fetch(_ url: URL) async -> FetchResult {
        await fetchAnswer(url).result
    }

    /// The outcome with the status it came with; nil when no answer came.
    private func fetchAnswer(_ url: URL) async -> (result: FetchResult, status: Int?) {
        // Asked here too: the switch may go off while a run is under way.
        if Self.isWikimedia(url), !switchOn() { return (.failed, nil) }
        // No spacing of its own: the host courtesy runs the Wikimedia hosts
        // one after the other and caps every other host.
        let request = URLRequest(url: url, timeoutInterval: 15)
        do {
            // The stream lane: no retry, a logo host that stalls gets one try.
            let (data, http) = try await wire(request)
            if let http, !(200...299).contains(http.statusCode) {
                return (Self.fetchResult(forStatus: http.statusCode), http.statusCode)
            }
            return (data.isEmpty ? .empty : .data(data), http?.statusCode)
        } catch {
            return (.failed, nil)
        }
    }

    /// Resolving must SURVIVE the caller. A tile's `.task` is
    /// cancelled the moment it scrolls off screen. With the queue in front
    /// of it, the work was thrown away just before it finished, over and
    /// over, and nothing was ever written down. The chain therefore runs in
    /// its own task; the caller may go, the result stays.
    private var inFlight: [String: Task<URL?, Never>] = [:]

    /// Resolve the logos of a whole ROW, in the background, as soon as its data
    /// is in hand. Instead of waiting for each tile to become visible.
    ///
    /// This is the fix for "letters until I play a station once": the chain was
    /// only ever started by a VISIBLE tile, so a station one never looked at
    /// long enough never got a stored result, and the next visit started from
    /// zero again. The row has the stations before the tiles exist; kicking the
    /// resolution off there means the result is persisted regardless of scroll
    /// position, and the second visit is instant.
    ///
    /// Deliberately fire-and-forget: nothing awaits it, the polite spacing
    /// still applies, and a station already resolved returns from the cache
    /// without a request.
    func warm(_ stations: [(id: String, name: String, countryCode: String?, homepage: String?, stream: String?)]) {
        for station in stations {
            guard cache[station.id] == nil, inFlight[station.id] == nil,
                  !rests(station.id) else { continue }
            Task { _ = await logoURL(stationID: station.id, name: station.name, countryCode: station.countryCode,
                                     homepage: station.homepage, stream: station.stream) }
        }
    }

    /// The session's live answer for the diagnosis: a station with
    /// nothing stored is in one of THREE states, and they are different
    /// causes. Still waiting for its turn, tried-and-transport-failed, or
    /// given up for the session. Stored state cannot tell them apart.
    func sessionState() -> (waiting: Set<String>, failed: Set<String>, gaveUp: Set<String>) {
        (waiting: Set(inFlight.keys), failed: failedThisSession,
         gaveUp: catalogOn() ? givenUpThisSession : givenUpThisSession.union(ranWithoutCatalog))
    }

    /// The audit's window into the chain. Runs the REAL resolve
    /// (same stages, same guards) but books NOTHING: no cache, no persist,
    /// no session sets. A measurement may not change what it measures.
    func auditChain(name: String, countryCode: String? = nil, homepage: String?, stream: String?) async -> String {
        let folded = RadioMapping.displayName(name)
        switch await resolve(name: folded, countryCode: countryCode, homepage: homepage, stream: stream) {
        case .hit(let url, let commonsFile, let stage):
            return "TREFFER stufe=\(stage) datei=\(commonsFile ?? url.absoluteString)"
        case .noHit:
            return "KEIN TREFFER (alle Stufen sauber durchlaufen)"
        case .failed(let stage), .unsure(let stage):
            return "FEHLSCHLAG stufe=\(stage)"
        case .unaddressed:
            return "OHNE ADRESSE (Homepage und Stream fehlen)"
        }
    }

    /// Stations whose chain failed REPEATEDLY in this session. A failed run is
    /// never booked. Which is right for a network hiccup and wrong
    /// for a homepage that is simply gone: without a stop those stations retry
    /// on every render, and because the queue is serialised they eat the turns
    /// of stations that WOULD resolve. Session-scoped, so the next start tries
    /// again. A permanent verdict still may not be written down.
    private var failureCount: [String: Int] = [:]
    private var givenUpThisSession: Set<String> = []
    private static let failuresBeforeGivingUp = 2
    /// Stations whose run found nothing while the catalog was switched off:
    /// they rest until it is on again.
    private var ranWithoutCatalog: Set<String> = []
    private static let catalogOff = "catalog-off"

    /// Whether the chain does not run again for this station for now.
    private func rests(_ stationID: String) -> Bool {
        givenUpThisSession.contains(stationID) || (ranWithoutCatalog.contains(stationID) && !catalogOn())
    }

    /// The resolved logo URL for a station, chain order fixed; every outcome
    /// (incl. nil) is session-cached.
    func logoURL(stationID: String, name: String, countryCode: String? = nil,
                 homepage: String?, stream: String?) async -> URL? {
        loadPersistedIfNeeded()
        // Measured on the device: a catalog entry named
        // "Deutschlandfunk | DLF | AAC 192k". The raw
        // name misses the table and falls through to the chain, which serves
        // the wordmark. The FOLD comes first (the same displayName cut the
        // rows already use), so a table entry covers every name variant of
        // its station instead of exactly one.
        let name = RadioMapping.displayName(name)
        // The curated table comes BEFORE every stored result.
        //
        // Measured on the user's device: the DLF card kept the wordmark on a
        // build whose table carries the 1:1 mark. And clearing the IMAGE
        // cache brought the wordmark back, freshly fetched. The reason was
        // this method's order: a persisted positive never expires, so the
        // chain (whose stage 0 asks the table) never ran again for a station
        // that resolved once. Every table update reached only stations
        // without a stored result.
        //
        // The table is local data. One dictionary lookup, no network, no
        // budget. Asking it FIRST costs nothing and makes every future table
        // update reach every surface immediately, with no migration and no
        // stored generation to invalidate.
        //
        // An address is handed out to be loaded, so both the table's and a
        // stored one pass the switch first (`mayLoad`). A file of the table
        // that did not load twice is passed over until the chain, whose
        // first stage asks it again, has seen it serve.
        if let file = Self.curatedFile(forName: name, countryCode: countryCode),
           !Self.isStruck(tableFile: file, defaults: defaults),
           let thumb = ArtistPortraitLookup.commonsThumbURL(fileName: file,
                                                            width: Self.commonsWidth),
           await Self.mayLoad(thumb, switchOn: switchOn()) {
            if tableFiles.updateValue(file, forKey: thumb) == nil {
                Logger.library.notice("RADIO logo source=curated-table file=\(file, privacy: .private)")
            }
            return thumb
        }
        if let cached = cache[stationID] {
            guard let held = cached, await Self.mayLoad(held, switchOn: switchOn()) else { return nil }
            return held
        }
        if let running = inFlight[stationID] { return await running.value }
        guard switchOn() else { return nil }
        // Stations given up this session are skipped. They would only take
        // turns away from the ones that can still resolve.
        guard !rests(stationID) else { return nil }
        // Offline ⇒ do not run the chain at all. No result, no
        // booking. Otherwise a flight-mode session burns every station in.
        guard await Reachability.isConnected() else { return nil }
        // A tile stays a moment before the chain runs (`TileDwell`), in
        // the tile's own task: a tile that left starts no chain.
        guard await TileDwell.stood(TileDwell.lookup) else { return nil }
        // The actor gave way at both waits: a second tile of the station may
        // have started its chain or found the answer meanwhile.
        if let cached = cache[stationID] { return cached }
        if let running = inFlight[stationID] { return await running.value }
        let task = Task { [weak self] () -> URL? in
            guard let self else { return nil }
            return await self.runChain(stationID: stationID, name: name, countryCode: countryCode,
                                       homepage: homepage, stream: stream)
        }
        inFlight[stationID] = task
        let result = await task.value
        inFlight[stationID] = nil
        return result
    }

    /// The chain proper. Deliberately NOT cancellable from the outside.
    private func runChain(stationID: String, name: String, countryCode: String?,
                          homepage: String?, stream: String?) async -> URL? {
        let began = (switchOn: switchOn(), catalogOn: catalogOn())
        let outcome = await resolve(name: name, countryCode: countryCode, homepage: homepage, stream: stream)
        // The table's file served, or gave no answer: only one that is gone
        // or no usable picture stays passed over.
        if let file = Self.curatedFile(forName: name, countryCode: countryCode) {
            switch outcome {
            case .hit(_, _, Self.tableStage), .failed(Self.tableRender):
                Self.clearDisplayStrikes(stationID: Self.tableKey(file), defaults: defaults)
            default: break
            }
        }
        switch Self.booking(outcome) {
        case .store(let url, let commonsFile):
            // A hit, or every stage ran cleanly and found nothing. Both may be booked.
            cache[stationID] = url
            persistResult(stationID: stationID, url: url, commonsFile: commonsFile)
            if url == nil {
                Logger.library.notice("RADIO logo chain: no-hit for \(name, privacy: .private)")
            }
            return url
        case .skip(let stage):
            // A run a switch cut short says nothing about the station: it
            // leaves no strike, and the station is asked with the switch on.
            if (began.switchOn && !switchOn()) || (began.catalogOn && !catalogOn()) {
                Logger.library.notice("RADIO logo chain: switched off at stage=\(stage, privacy: .public) for \(name, privacy: .private)")
                return nil
            }
            // Nothing is stored. Not even in the session cache, so a later
            // appearance may try again (`rests`). But the DIAGNOSIS has to be able
            // to tell this apart from "never got its turn": both look like
            // "nothing stored", and they are different causes. Kept for the
            // session only, exactly like the retry it allows.
            failedThisSession.insert(stationID)
            switch outcome {
            case .unsure(Self.catalogOff): ranWithoutCatalog.insert(stationID)
            case .unsure: givenUpThisSession.insert(stationID)
            default:
                failureCount[stationID, default: 0] += 1
                if failureCount[stationID, default: 0] >= Self.failuresBeforeGivingUp {
                    givenUpThisSession.insert(stationID)
                }
            }
            Logger.library.notice("RADIO logo chain: fetch-failed stage=\(stage, privacy: .public) for \(name, privacy: .private)")
            return nil
        case .keep:
            // Not in the session cache either: a surface that holds the
            // station's addresses asks again and may book.
            Logger.library.notice("RADIO logo chain: no address for \(name, privacy: .private), nothing booked")
            return nil
        }
    }

    /// The chain's outcome, kept apart on purpose.
    nonisolated enum ChainOutcome: Sendable {
        // Every hit NAMES its stage. The audit and the diagnosis
        // must be able to say WHICH rung answered, not just that one did.
        case hit(URL, commonsFile: String?, stage: String)
        case noHit
        case failed(String)
        /// The run went to its end and found nothing, but the named stage
        /// gave no answer: no clean no, and nothing another run would mend.
        case unsure(String)
        /// Neither homepage nor stream: the stages that need an address
        /// did not run, so there is no clean no to write down.
        case unaddressed

        var kind: OutcomeKind {
            switch self {
            case .hit: return .hit
            case .noHit: return .noHit
            case .failed: return .failed
            case .unsure: return .unsure
            case .unaddressed: return .unaddressed
            }
        }
    }

    /// What the catalog search lends a station without a homepage.
    private enum Lent {
        case homepage(String)
        case none
        case failed
        case catalogOff
    }

    /// The server the chain searches the station catalog on; nil while the
    /// catalog is switched off, so no name leaves for it.
    private var catalogServer: String? { catalogOn() ? RadioBrowserClient.mirrors.first : nil }

    /// A search of the catalog, asked once per run of the chain: the step
    /// that lends a homepage and the sibling stage ask the same terms.
    private func search(_ url: URL, searched: inout [URL: FetchResult]) async -> FetchResult {
        if let known = searched[url] { return known }
        let answer = await fetch(url)
        searched[url] = answer
        return answer
    }

    /// The homepage of a kin entry whose site carries the stream
    /// (`RadioLogoLookup.siblingHomepage`), searched with the terms of the
    /// sibling stage. Without a stream nothing is searched; a search that
    /// does not answer says nothing about the station.
    private func lentHomepage(name: String, stream: String?,
                              searched: inout [URL: FetchResult]) async -> Lent {
        guard let stream, !stream.isEmpty else { return .none }
        var terms = [RadioLogoLookup.brandStem(of: name)]
        if let family = RadioLogoLookup.familyStem(of: name), !terms.contains(family) { terms.append(family) }
        for term in terms {
            guard let mirror = catalogServer else { return .catalogOff }
            guard let searchURL = RadioLogoLookup.siblingSearchURL(name: term, mirror: mirror) else { continue }
            let answer = await search(searchURL, searched: &searched)
            if case .failed = answer { return .failed }
            guard case .data(let data) = answer else { continue }
            do {
                if let lent = try RadioLogoLookup.siblingHomepage(fromSearchData: data, stationName: name,
                                                                  stream: stream) {
                    Logger.library.notice("RADIO logo chain: homepage of a kin entry for \(name, privacy: .private)")
                    return .homepage(lent)
                }
            } catch {
                // An answer that cannot be read says nothing about the
                // station: no finding, nothing booked.
                Logger.library.notice("RADIO logo chain: unreadable search answer for \(name, privacy: .private)")
                return .failed
            }
        }
        return .none
    }

    /// The usable icon the root page of the station's host declares, for a
    /// page that refused or names nothing: a hit, a clean no-hit when the
    /// page is the root itself or the root gives no usable icon, or a
    /// failure when the root or its icon did not answer.
    private func rootIcon(of pageURL: URL) async -> ChainOutcome {
        guard let rootURL = RadioLogoLookup.rootPageURL(of: pageURL) else { return .noHit }
        let page = await fetch(rootURL)
        if case .failed = page { return .failed("root") }
        guard case .data(let data) = page, let html = RadioLogoLookup.pageText(data),
              let icon = RadioLogoLookup.extractTouchIcon(html: html, baseURL: rootURL) else { return .noHit }
        switch await fetch(icon) {
        case .data(let body) where RadioLogoLookup.usableLogo(body): return .hit(icon, commonsFile: nil, stage: "wurzel")
        case .failed: return .failed("root-icon")
        default: return .noHit
        }
    }

    /// The chain now REPORTS a failure instead of swallowing it.
    /// Rule: a `.noHit` may only be returned when every stage that ran
    /// answered cleanly, so nothing gets written down on the strength of a
    /// broken network. A stage without an answer either ends the run with
    /// `.failed`, or the stages behind it still look for a logo; a hit
    /// counts, and a run that then finds none is `.unsure`.
    private func resolve(name: String, countryCode: String?, homepage: String?, stream: String?) async -> ChainOutcome {
        var unsure: String?
        let outcome = await resolve(name: name, countryCode: countryCode, homepage: homepage, stream: stream,
                                    unsure: &unsure)
        guard let unsure, case .noHit = outcome else { return outcome }
        return .unsure(unsure)
    }

    private func resolve(name: String, countryCode: String?, homepage: String?, stream: String?,
                         unsure: inout String?) async -> ChainOutcome {
        // The GENERATED data first. For the core stations the
        // answer is already known (P154 plus the Commons file search, run
        // tool-side). This spares the device the whole chain for exactly the
        // stations everyone sees; the runtime chain below stays the fallback
        // for the long tail. Only the FILE NAME is stored, the width is
        // applied at read time.
        if let file = Self.curatedFile(forName: name, countryCode: countryCode),
           let thumb = ArtistPortraitLookup.commonsThumbURL(fileName: file,
                                                            width: Self.commonsWidth) {
            // Booked only if the render actually serves. The table was
            // proven at generation time, but a Commons file can move or
            // stop rastering afterwards; an unusable render falls through
            // to the runtime chain instead of sticking as a dead positive.
            switch await fetch(thumb) {
            case .data(let body) where RadioLogoLookup.usableLogo(body):
                return .hit(thumb, commonsFile: file, stage: Self.tableStage)
            case .failed:
                return .failed(Self.tableRender)
            default:
                break
            }
        }
        // Stage 1: Wikidata P154. Term variants (full name de/en, brand
        // stem) because the de full-name search missed real entries
        // ("90s90s"); the conservative fold-match guards each hit.
        // A station of the same name in another country is passed over, and the
        // next hit is asked.
        var abroad = Set<String>()
        for term in RadioLogoLookup.searchTerms(for: name) {
            languages: for language in ["de", "en"] {
                guard let searchURL = RadioLogoLookup.wikidataSearchURL(name: term, language: language)
                else { continue }
                let search = await fetch(searchURL)
                if case .failed = search { return .failed("wikidata-search") }
                guard case .data(let searchData) = search else { continue }
                guard RadioLogoLookup.isReadable(searchData) else {
                    Logger.library.notice("RADIO logo chain: unreadable Wikidata search answer")
                    unsure = "wikidata-search"
                    continue
                }
                while let match = RadioLogoLookup.matchedEntity(fromSearchData: searchData, stationName: name, excluding: abroad) {
                    let entity = match.id
                    guard let entityURL = ArtistPortraitLookup.wikidataEntityURL(entity) else { break languages }
                    let entityResult = await fetch(entityURL)
                    if case .failed = entityResult { return .failed("wikidata-entity") }
                    if case .data(let entityData) = entityResult, !RadioLogoLookup.isReadable(entityData) {
                        Logger.library.notice("RADIO logo chain: unreadable Wikidata entity answer")
                        unsure = "wikidata-entity"
                        break languages
                    }
                    if case .data(let entityData) = entityResult,
                       RadioLogoLookup.isAbroad(entityData: entityData, entity: entity, countryCode: countryCode) {
                        abroad.insert(entity)
                        continue
                    }
                    if case .data(let entityData) = entityResult,
                       let fileName = RadioLogoLookup.p154FileName(fromEntityData: entityData, entity: entity),
                       // This stage PERSISTS, so it carries the
                       // generator's name guard. A file answering for a
                       // different house must fall through, not stick forever.
                       RadioLogoLookup.fileCarriesLabel(fileName, label: match.label),
                       // width 800, not the portrait default of 400: station
                       // logos are often WIDE wordmarks (DLF Kultur measures
                       // 960×110. At 400 the render's short side lands at ~46 px
                       // and the quality gate would reject the very source this
                       // stage is for; at 800 it clears 64 px with room).
                       let thumb = ArtistPortraitLookup.commonsThumbURL(fileName: fileName, width: Self.commonsWidth) {
                        // The render must serve before it counts; single
                        // files fail MediaWiki's rasterisation while their
                        // siblings pass, and a booked dead render showed
                        // letters until the display had failed twice.
                        switch await fetch(thumb) {
                        case .data(let body) where RadioLogoLookup.usableLogo(body):
                            return .hit(thumb, commonsFile: fileName, stage: "wikidata")
                        case .failed:
                            return .failed("wikidata-render")
                        default:
                            break
                        }
                    }
                    break languages   // entity found but no P154 → deeper terms won't help this language pair
                }
            }
        }
        // Stage 2: homepage apple-touch-icon (first-party).
        // The funnel raises the catalog's homepage to https. An http
        // request would be dropped by ATS before it leaves the device (the
        // stage was dead for half the German catalog, measured).
        // A station without a homepage borrows the one of a kin entry whose
        // site carries its stream, and the stages below run on it.
        var homepage = homepage
        var searched: [URL: FetchResult] = [:]
        if RadioLogoLookup.httpsPageURL(homepage) == nil {
            switch await lentHomepage(name: name, stream: stream, searched: &searched) {
            case .homepage(let lent): homepage = lent
            // With a stream the search ran and lent nothing: a clean no.
            // Without one no stage that needs an address could run.
            case .none:
                let streams = !(stream ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                return streams ? .noHit : .unaddressed
            case .failed: return .failed("lent-homepage")
            case .catalogOff: return .unsure(Self.catalogOff)
            }
        }
        guard let pageURL = RadioLogoLookup.httpsPageURL(homepage) else { return .noHit }
        let (page, status) = await fetchAnswer(pageURL)
        // The root of the same host often answers where a deep page refuses
        // or names nothing, and its icon is the site's own mark
        // (`RadioLogoLookup.asksRoot`). A refusing page says nothing about
        // the station, so without the root nothing is booked from here.
        if RadioLogoLookup.asksRoot(afterPageStatus: status) {
            let root = await rootIcon(of: pageURL)
            if case .hit = root { return root }
            if case .failed(let stage) = root { unsure = stage }
        }
        if case .failed = page { return .failed("homepage") }
        if case .data(let data) = page, let html = RadioLogoLookup.pageText(data),
           let icon = RadioLogoLookup.extractTouchIcon(html: html, baseURL: pageURL) {
            // Declared is not delivered: sites carry the tag while the
            // address behind it serves a dead frontend-version path. An
            // unusable answer falls through to the sibling stage rather
            // than ending the chain on the strength of a tag.
            switch await fetch(icon) {
            case .data(let body) where RadioLogoLookup.usableLogo(body):
                return .hit(icon, commonsFile: nil, stage: "homepage")
            case .failed:
                return .failed("homepage-icon")
            default:
                break
            }
        }
        // Stage 3: the SIBLING entries of the same station. The
        // catalog carries a station several times, and the entry with the most
        // votes is not always the one with a picture. bigFM Deutschland has
        // 497 votes and an empty favicon while its 88-vote sibling carries a
        // 600×600 image. Measured: this rescues 24 % of the favicon-less
        // stations in the DE/CH/AT top 200.
        //
        // It sits BEHIND Wikidata and the homepage on purpose: those are
        // curated or first-party, while a sibling's favicon was chosen by a
        // stranger for a DIFFERENT entry. And it sits AHEAD of the convention
        // URL, because it is a real image someone published rather than a
        // guess at a path.
        // Two search terms. The declared stem first, then the
        // family stem for members without a separator ("bigFM Deutsch
        // Rap" → "bigFM" finds the head whose sibling carries the real
        // mark). Acceptance is identical for both (domain + kinship).
        var terms = [RadioLogoLookup.brandStem(of: name)]
        if let family = RadioLogoLookup.familyStem(of: name),
           !terms.contains(family) { terms.append(family) }
        for term in terms {
            guard let mirror = catalogServer else {
                unsure = Self.catalogOff
                break
            }
            guard let searchURL = RadioLogoLookup.siblingSearchURL(name: term, mirror: mirror) else { continue }
            let siblings = await search(searchURL, searched: &searched)
            if case .failed = siblings { return .failed("siblings") }
            guard case .data(let data) = siblings else { continue }
            let found: URL?
            do {
                found = try RadioLogoLookup.siblingFaviconURL(fromSearchData: data, stationName: name,
                                                              homepage: homepage)
            } catch {
                Logger.library.notice("RADIO logo chain: unreadable sibling answer for \(name, privacy: .private)")
                return .failed("siblings")
            }
            if let favicon = found {
                // Verified before it counts, with the shared booking
                // probe: reachable is not usable, and a stranger's
                // favicon can be an error page or a stamp.
                let answer = await fetch(favicon)
                if case .data(let body) = answer, RadioLogoLookup.usableLogo(body) {
                    Logger.library.notice("RADIO logo chain: sibling favicon for \(name, privacy: .private)")
                    return .hit(favicon, commonsFile: nil, stage: "geschwister")
                }
                if case .failed = answer { unsure = "sibling-icon" }
            }
        }
        // The convention URL is a GUESS (`https://<host>/apple-touch-icon.png`),
        // and a guess must not be booked as a finding: a station whose site has
        // no such file got a stored "logo" that answers 404 forever, and a
        // positive never expires. So the tile showed letters and never asked
        // again. It is checked before it counts.
        if let convention = RadioLogoLookup.conventionTouchIconURL(homepage: pageURL) {
            switch await fetch(convention) {
            case .data(let body) where RadioLogoLookup.usableLogo(body):
                return .hit(convention, commonsFile: nil, stage: "konvention")
            case .data, .empty:
                // The host answered, and what lies there is no usable
                // logo: nothing, an error page with status 200, or a
                // stamp below the gate. A clean no-hit. Bookable, and it
                // stops the guess being retried.
                return .noHit
            case .failed:
                // No answer says nothing about the station: not a
                // no-hit either, so nothing is written down.
                return .failed("convention-icon")
            }
        }
        return .noHit
    }
}
