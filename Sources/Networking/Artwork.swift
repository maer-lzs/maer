// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import UIKit
import OSLog

/// THE door for pictures. Every surface that shows, colours, persists or
/// sweeps a cover asks here; nothing outside this file, the cache behind it
/// and the byte probe decodes image bytes or calls the cover lane itself.
///
/// Behind the door: the three cache tiers (memory, purgeable disk,
/// persistent disk) with the downsample rule in `ImageCache`, the one
/// network path with the coalescer (one fetch per address at a time), the
/// service-placeholder gate, the cover trace, and the sweep. Bytes travel
/// only over the cover lane of the HTTP door.
@MainActor
enum Artwork {
    /// One answer of the picture question: the display image and the pot
    /// it came from (the tile marker names it: memo, thumb, full, kept, net, net2).
    struct Answer {
        let image: UIImage
        let pot: String
    }

    /// What the door knows about a picture after asking: it has one, the
    /// address names none (a 404 or 410, or the archive's service
    /// placeholder), or nothing was learned (offline, a transport failure,
    /// a resting host, a status that is no answer, bytes that are no
    /// picture, a tile that left before asking). Only `absent` may be
    /// remembered as "no picture"; `unanswered` is asked again next time.
    enum Verdict {
        case picture(Answer)
        case absent
        case unanswered
    }

    /// The network's answer, coalesced per address.
    enum Fetched: Sendable {
        case picture(UIImage)
        case absent
        case unanswered
    }

    // MARK: - Reading

    /// The picture for an address, at thumbnail size when `thumbnail` names
    /// one, else the full image: memory or disk first, the network second
    /// (coalesced with every other caller of the same address, one automatic
    /// second attempt), and every exit says which pot answered.
    static func image(for url: URL, thumbnail maxPixel: CGFloat? = nil,
                      attempt known: Int? = nil) async -> Answer? {
        if case .picture(let answer) = await verdict(for: url, thumbnail: maxPixel, attempt: known) {
            return answer
        }
        return nil
    }

    /// The picture question with its verdict, for a caller that remembers
    /// "no picture": only an absence may be written down.
    static func verdict(for url: URL, thumbnail maxPixel: CGFloat? = nil,
                        attempt known: Int? = nil) async -> Verdict {
        let attempt = known ?? CoverTraceLog.attempt(for: url)
        // A cover already recognised as a service placeholder, or a
        // catalogue cover that answered none, stays the app placeholder; no
        // re-download per appearance or per session, for 30 days.
        if AbsentCovers.contains(url) {
            CoverTraceLog.note(pot: .memo, outcome: .servicePlaceholder, attempt: attempt, url: url)
            return .absent
        }
        // This gate goes to the network next, so an invalidated address's
        // kept copy does not answer here; it answers after a failed load.
        if let maxPixel {
            if let thumb = await tiers.thumbnail(for: url, maxPixelSize: maxPixel, allowKept: false) {
                CoverTraceLog.note(pot: .thumbnail, outcome: .hit, attempt: attempt, url: url)
                return .picture(Answer(image: thumb, pot: "thumb"))
            }
        } else if let cached = await tiers.image(for: url, allowKept: false) {
            CoverTraceLog.note(pot: .full, outcome: .hit, attempt: attempt, url: url)
            return .picture(Answer(image: cached, pot: "full"))
        }
        // Not on disk yet: a tile stays a moment first (`TileDwell`), and a
        // tile that left asks nothing. Then the network fills the disk
        // cache; the next display finds the thumbnail there.
        guard await TileDwell.stood(TileDwell.cover) else { return .unanswered }
        switch await CoverFetchCoalescer.fetch(url, work: {
            await fetch(url, retryDelay: nil, attempt: attempt)
        }) {
        case .picture(let image): return .picture(Answer(image: await sized(image, maxPixel), pot: "net"))
        // A catalogue's cover that is not there leaves browsing (`CatalogCoverRule`).
        case .absent: AbsentCovers.noteAbsent(url); return .absent
        case .unanswered: break
        }
        // An automatic second attempt after a short pause covers most brief
        // network dropouts without the person doing anything. Not after an
        // absence: the address names nothing, asking twice changes nothing.
        // Nor for a tile that left: its first answer was the cancellation.
        if Task.isCancelled { return .unanswered }
        switch await CoverFetchCoalescer.fetch(url, work: {
            await fetch(url, retryDelay: retryPause, attempt: attempt)
        }) {
        case .picture(let image): return .picture(Answer(image: await sized(image, maxPixel), pot: "net2"))
        case .absent: AbsentCovers.noteAbsent(url); return .absent
        case .unanswered:
            // An invalidated downloaded cover whose fresh picture did not
            // come: the old one stays on screen, the next display asks again.
            let kept = if let maxPixel { await tiers.thumbnail(for: url, maxPixelSize: maxPixel) }
                       else { await tiers.image(for: url) }
            if let kept {
                CoverTraceLog.note(pot: .full, outcome: .hit, attempt: attempt, url: url)
                return .picture(Answer(image: kept, pot: "kept"))
            }
            return .unanswered
        }
    }

    /// Fetched bytes as a picture: what UIKit reads, otherwise what ImageIO
    /// reads (a station's `.ico`). The decode of a loaded cover, off the
    /// main actor the door lives on.
    @concurrent nonisolated static func pictureOffMain(_ data: Data) async -> UIImage? {
        OffMainProbe.note("pictureOffMain")
        return UIImage(data: data) ?? ImageCache.decoded(data)
    }

    /// The thumbnail from memory or disk, never the network.
    static func thumbnail(for url: URL, maxPixel: CGFloat? = nil) async -> UIImage? {
        if let maxPixel { return await tiers.thumbnail(for: url, maxPixelSize: maxPixel) }
        return await tiers.thumbnail(for: url)
    }

    /// Synchronous warm peek: a display-ready thumbnail for the first frame.
    static func cachedThumbnail(for url: URL, maxPixel: CGFloat? = nil) -> UIImage? {
        tiers.cachedThumbnail(for: url, maxPixelSize: maxPixel)
    }

    /// The full image from memory or disk, never the network.
    static func full(for url: URL) async -> UIImage? {
        await tiers.image(for: url)
    }

    /// The picture that stands in for an address until its own comes, or
    /// when it does not: the same cover under another address, from this
    /// device alone. None where the address's own picture stands here.
    static func standIn(for url: URL, held other: URL?) async -> UIImage? {
        guard let other, !holds(url) else { return nil }
        return await thumbnail(for: other)
    }

    /// Whether the picture stands on this device, so showing it asks no host.
    static func holds(_ url: URL) -> Bool { tiers.isCached(url) }

    /// The picture WITH the size it arrived in, cache first, network second:
    /// the radio quality gate judges the source, not the thumbnail.
    static func loaded(for url: URL, maxPixel: CGFloat? = nil)
        async -> (image: UIImage, sourcePixels: CGSize)? {
        await tiers.loadedImage(for: url, maxPixelSize: maxPixel)
    }

    /// A picture as a file for a caller that hands it on whole (the
    /// LibriVox import sends the cover with the upload): streamed over the
    /// cover lane to a temporary file the caller moves. Not cached; an
    /// import package is not a display.
    static func file(for url: URL) async throws -> URL {
        let (downloaded, _) = try await HTTP.download(from: url, lane: .cover)
        return downloaded
    }

    /// Fetch a cover into the cache ahead of its first display.
    static func preload(_ url: URL) async {
        await tiers.preload(url)
    }

    // MARK: - Keeping and forgetting

    /// The one grip on the cache: every way through this door reaches it
    /// here, so the coupling to the singleton stands on one line.
    private static var tiers: ImageCache {
        #if DEBUG
        if let testTiers { return testTiers }
        #endif
        return ImageCache.shared
    }

    #if DEBUG
    /// Test seam: the cache of a witness's own in place of the app's, for
    /// the task that set it and the tasks that task starts.
    @TaskLocal static var testTiers: ImageCache?
    /// Test seam: the pause before the second attempt, for the same tasks.
    @TaskLocal static var testRetryPause: UInt64?
    /// Test seam: what the network answers for an address, for the same tasks.
    @TaskLocal static var testAnswer: (@Sendable (URL) -> Fetched)?
    /// Test seam: the access a server's picture is asked with, in place of
    /// the signed-in servers', for the same tasks.
    @TaskLocal static var testAuthorization: (@MainActor @Sendable (URL) -> String?)?
    #endif

    /// The pause before the automatic second attempt, in nanoseconds.
    private static var retryPause: UInt64 {
        #if DEBUG
        if let testRetryPause { return testRetryPause }
        #endif
        return 800_000_000
    }

    /// A downloaded item's cover leaves the purgeable tier for the
    /// persistent one (moved, or fetched once).
    static func persist(_ url: URL?) async {
        await tiers.makePersistent(coverURL: url)
    }

    /// The write half with the bytes in hand.
    static func persist(_ url: URL, data: Data) async {
        await tiers.makePersistent(coverURL: url, data: data)
    }

    /// The earlier address of a cover (`CoverAddressHistory`); a witness
    /// hands in its own through `testFormerAddress`.
    private static func formerAddress(of url: URL) -> URL? {
        #if DEBUG
        if let testFormerAddress { return testFormerAddress(url) }
        #endif
        return CoverAddressHistory.formerAddress(of: url)
    }

    #if DEBUG
    /// Test seam: the earlier address of a cover in place of
    /// `CoverAddressHistory`, so a local stand can stand in for the source,
    /// for the task that set it and the tasks that task starts.
    @TaskLocal static var testFormerAddress: (@Sendable (URL) -> URL?)?

    /// A generated cover placed for the test mode, synchronously and before
    /// the first render, where a tile's fetch would leave it.
    @discardableResult
    static func placeSeedCover(_ data: Data, for url: URL) -> Bool {
        tiers.testPlaceInCache(data, for: url)
    }
    #endif

    /// The persistent copy goes back to the purgeable tier.
    static func forget(_ url: URL?) {
        tiers.removePersistent(coverURL: url)
    }

    /// The persistent copy takes a new address (a download moved to a new id).
    static func rename(from old: URL?, to new: URL?) {
        tiers.renamePersistent(from: old, to: new)
    }

    /// Returns once every rename, like every other disk work, queued so far
    /// has moved its files.
    static func settleDisk() async {
        await tiers.settleDisk()
    }

    /// Every cached representation of an address is dropped: the server may
    /// have replaced the artwork behind an unchanged id.
    static func invalidate(_ url: URL) {
        tiers.invalidate(url: url)
    }

    // MARK: - Sweeping

    /// The sweep: orphaned persistent covers back to the cache, files over
    /// the TTL and over the cap out; measured in the log. It also writes the
    /// session's new service placeholders, at start and on going to the
    /// background.
    static func sweep() {
        startPass(onlyWhenOverCap: false)
        AbsentCovers.flush()
    }

    /// The extra pass on returning to the app, for a session that has run
    /// far past the cap. It decides INSIDE the sweep's own background task
    /// whether there is anything to do, because the deciding question is a
    /// full directory enumeration and used to be asked on the main actor.
    static func sweepIfOverCap() {
        startPass(onlyWhenOverCap: true)
    }

    private static func startPass(onlyWhenOverCap: Bool) {
        Task { await sweep(over: DownloadManager.shared, onlyWhenOverCap: onlyWhenOverCap) }
    }

    /// The pass itself, awaitable. The active covers come from the downloads
    /// after their scan; when the answer is incomplete (a download whose
    /// cover address cannot be built now), the pass demotes and drops
    /// nothing, because a cover it cannot name may be one it must keep.
    static func sweep(over downloads: DownloadManager, onlyWhenOverCap: Bool) async {
        let signpost = PerfSignpost.startStep(.artworkSweep)
        defer { signpost.end() }
        let covers = await downloads.activeCovers()
        if !covers.knowsAll {
            Logger.library.notice("COVERCACHE tiers hold: unresolved=\(covers.unresolved) idMovePending=\(covers.movePending) unreadable=\(covers.unreadable), nothing demoted, no old name moved")
        }
        await tiers.performMaintenance(activeCoverURLs: covers.urls, knowsAll: covers.knowsAll,
                                       onlyWhenOverCap: onlyWhenOverCap).value
    }

    static func cacheSizeBytes() -> Int64 {
        tiers.cacheSizeBytes()
    }

    static func clearCache() {
        tiers.clearCache()
        AbsentCovers.forgetAll()
    }

    /// The purgeable covers of a kind of server that left the device.
    static func forgetServerCovers(of kind: ImageCache.ServerImageKind) {
        tiers.forgetCovers(of: kind)
    }

    // MARK: - The one network path

    /// A picture fresh from the network, at the size the cell asked for: a
    /// cell that asked for a thumbnail gets a thumbnail, not the cover at
    /// display size. Not kept in memory here; the next display reads the
    /// thumbnail from the disk the fetch wrote.
    private static func sized(_ image: UIImage, _ maxPixel: CGFloat?) async -> UIImage {
        guard let maxPixel else { return image }
        return await ImageCache.reduced(image, maxPixelSize: maxPixel)
    }

    /// The bytes of an answer that may be taken as a picture, the one rule
    /// for every way that fetches a cover: an answer outside 2xx is no
    /// picture, even where its body decodes, and neither is the archive's
    /// placeholder or anything but a picture from a host that was asked
    /// without the sign-in. A drawn cover has no answer and is taken. `fetch`
    /// below reads the same two questions, with its own trace for each.
    nonisolated static func accepted(data: Data, response: HTTPURLResponse?, url: URL) -> Data? {
        if let status = response?.statusCode, !(200...299).contains(status) { return nil }
        if SignInReach.answeredElsewhere(asked: url, by: response?.url), response?.mimeType?.lowercased().hasPrefix("image/") != true { return nil }
        if ArchiveServicePlaceholder.isPlaceholder(data: data, url: url) { return nil }
        return data
    }

    /// The servers that refused a picture without the access and gave it with
    /// it, for this session: they are asked with the access at once.
    private static var serversWantingAccess: Set<String> = []

    /// A cover over the network. Audiobookshelf and Jellyfin give their
    /// pictures to everyone, so one is asked without the access, also where
    /// a kept address still holds it. Only a refusal by the signed-in server
    /// itself asks once more, with the access in the `Authorization` header;
    /// that request follows no redirect. The headers the person entered for
    /// a server go along with both (`ServerHeaders`).
    private static func fetched(_ url: URL) async throws -> (Data, HTTPURLResponse?) {
        let server = ServerPicturePath.server(of: url)
        func ask(_ access: String? = nil) async throws -> (Data, HTTPURLResponse?) {
            var request = URLRequest(url: ServerPicturePath.withoutAccess(url))
            request.setValue(access, forHTTPHeaderField: "Authorization")
            return try await HTTP.data(for: request, lane: .cover, retry: access == nil, probesRefusal: server == nil,
                                       redirects: access == nil ? nil : .followingNone(),
                                       still: stillAllowed(url))
        }
        if let server, serversWantingAccess.contains(server), let access = authorization(for: url) { return try await ask(access) }
        let open = try await ask()
        guard let server, refuses(open.1), let answered = open.1?.url, ServerPicturePath.server(of: answered) == server,
              let access = authorization(for: url) else { return open }
        let signedIn = try await ask(access)
        if let status = signedIn.1?.statusCode, (200...299).contains(status) { serversWantingAccess.insert(server) }
        return signedIn
    }

    /// The question for a cover that waits at the door: the Cover Art Archive
    /// and the portraits and logos of Wikimedia speak only while their source
    /// is on. Every other cover belongs to a title or a station on the screen
    /// and hangs on no switch here.
    static func stillAllowed(_ url: URL) -> StillAllowed? {
        guard let host = url.host()?.lowercased(),
              let source = [ExternalSources.musicBrainz, ExternalSources.wikimedia].first(where: { $0.hosts.contains(host) })
        else { return nil }
        return ExternalSources.still(source)
    }

    private static func refuses(_ response: HTTPURLResponse?) -> Bool {
        response.map { StatusMeaning.from(status: $0.statusCode) == .signIn } ?? false
    }

    private static func authorization(for url: URL) -> String? {
        #if DEBUG
        if let testAuthorization { return testAuthorization(url) }
        #endif
        return AppSession.shared.pictureAuthorization(for: url)
    }

    /// The bytes behind a cover's address, the one way a cover arrives: a
    /// drawn cover (`DrawnCover`) is rendered here, every other address
    /// comes through the HTTP door. So a drawn cover is a cover on every
    /// surface that loads covers by their address.
    /// `draw`: a witness hands in a renderer that gives no picture.
    static func bytes(from url: URL, draw: @MainActor (URL) -> Data? = { DrawnCoverRenderer.jpeg(for: $0) })
        async throws -> (Data, HTTPURLResponse?) {
        if let parts = DrawnCover.parts(of: url) {
            guard let data = draw(url) else {
                // The callers swallow the throw; without this line a drawn
                // cover that does not render leaves no trace.
                Logger.library.error("COVER drawn not rendered: title=\(parts.title, privacy: .public)")
                throw URLError(.cannotDecodeContentData)
            }
            // Drawn anew: the same cover under a former version of the
            // drawing does not stay beside it.
            tiers.forget(DrawnCover.formerURLs(of: url))
            return (data, nil)
        }
        return try await fetched(url)
    }

    /// Whether the bytes are a service's placeholder; then the address is
    /// remembered as "none here".
    static func notesPlaceholder(data: Data, url: URL, defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        guard ArchiveServicePlaceholder.isPlaceholder(data: data, url: url) else { return false }
        AbsentCovers.insert(url, defaults: defaults)
        return true
    }

    /// `storedAs`: the address the picture is kept under when `url` is the
    /// earlier address a larger cover fell back to (`CoverAddressHistory`).
    private static func fetch(_ url: URL, retryDelay: UInt64?, attempt: Int,
                              storedAs asked: URL? = nil) async -> Fetched {
        #if DEBUG
        if let testAnswer { return testAnswer(url) }
        #endif
        let target = asked ?? url
        // Offline there is nothing to fetch. Per-cell attempts during
        // scrolling would only burn cycles. A drawn cover needs no network.
        let drawn = DrawnCover.parts(of: url) != nil
        let connected = drawn ? true : await Reachability.isConnected()
        guard connected else {
            CoverTraceLog.note(pot: .network, outcome: .offline, attempt: attempt, url: url)
            return .unanswered
        }
        if let retryDelay {
            // bearable, because a cancelled sleep only drops the second attempt
            try? await Task.sleep(nanoseconds: retryDelay)
        }
        // The invalidation count when this request leaves; `set` keeps the
        // answer only when no invalidation came in between.
        let startedAt = tiers.invalidationCount(for: target)
        // bearable, because the HTTP door logs the failure with its reason and the trace names it as transport
        guard let (data, http) = try? await bytes(from: url) else {
            CoverTraceLog.note(pot: .network, outcome: .transport, attempt: attempt, url: url)
            return .unanswered
        }
        // The status is read BEFORE the bytes: a 404 body is JSON at the
        // Cover Art Archive and an HTML page elsewhere, and neither is
        // "bytes that do not decode". Only an absence says the address
        // names no picture; every other status says nothing about it.
        if let status = http?.statusCode, !(200...299).contains(status) {
            let absent = StatusMeaning.from(status: status).isAbsence && !SignInReach.answeredElsewhere(asked: url, by: http?.url)
            CoverTraceLog.note(pot: .network, outcome: absent ? .absent : .status, attempt: attempt,
                               url: url, bytes: data.count)
            // A larger cover that is not there falls back to its earlier,
            // smaller address once, kept under the larger one's name.
            if absent, asked == nil, let former = formerAddress(of: url) {
                return await fetch(former, retryDelay: nil, attempt: attempt, storedAs: url)
            }
            return absent ? .absent : .unanswered
        }
        // The archive item-image service never says "no picture"; it
        // answers with its pillar logo or a waveform strip. Recognised here,
        // where the bytes already are, never cached as a picture, and
        // remembered as "none" for good.
        if notesPlaceholder(data: data, url: url) {
            CoverTraceLog.note(pot: .network, outcome: .servicePlaceholder, attempt: attempt, url: url)
            return .absent
        }
        // A server can answer a cover address with a JSON error body under
        // a 2xx (Funkwhale). `UIImage(data:)` reads what UIKit knows;
        // ImageIO reads more, among them the `.ico` a station's own site
        // serves as its icon. Bytes that are no picture say nothing about
        // the picture, and nothing non-image is ever cached.
        guard let image = await Self.pictureOffMain(data) else {
            CoverTraceLog.note(pot: .network, outcome: .undecodable, attempt: attempt,
                               url: url, bytes: data.count)
            return .unanswered
        }
        // Held and handed on at display size only, reduced off the main
        // actor: the original of a large cover is never decoded in full.
        // Bytes ImageIO cannot reduce (a station's `.ico`) stay as they came;
        // a fetch that every waiting tile left (`CoverFetchCoalescer`) learns
        // nothing and stores nothing.
        let reduced: (UIImage, Data)?
        do { reduced = try await ImageCache.displaySized(data, maxPixelSize: tiers.displayPixelSize) } catch { return .unanswered }
        let (shown, kept) = reduced ?? (image, data)
        tiers.set(shown, data: kept, for: target, startedAt: startedAt)
        CoverTraceLog.note(pot: .network, outcome: .hit, attempt: attempt, url: url)
        return .picture(shown)
    }
}

/// Cover addresses that answered "none here": a service placeholder
/// (archive's pillar logo, a derived waveform strip) from any address, and
/// a 404 or 410 from a catalogue's cover address (`noteAbsent`), kept across
/// sessions like a found picture. Measured on a scroll run: 94 of 229 cover
/// fetches at archive.org came back as such a placeholder, the same items
/// many times over, because the memory lasted one session. Browsing the
/// catalogues leaves such a title out (`CatalogCoverRule.browsable`).
///
/// Every entry carries the moment it was noted and holds 30 days
/// (`CatalogCoverRule.stillAbsent`): archive.org often makes a picture
/// later, and then the address is asked again. An entry of a list written
/// before the dates counts from the start that reads it.
///
/// The list grows with every archive title scrolled past, so it has a cap
/// and drops its oldest entries past it. It lives under a key of its own,
/// written as ONE list under the rule stamp: a list made under another
/// rule is not read and goes with the next write. An entry costs a set
/// insert on the main actor; the list is written only where the app
/// already tidies up (the sweep at start and on going to the background),
/// never per entry. A session that ends without either loses its new
/// entries, which costs one more question each. Measured on a Mac for 2000
/// addresses: 133 kB, 0.55 ms to encode, 1.47 ms to decode.
@MainActor
enum AbsentCovers {
    nonisolated static let storeKey = "servicePlaceholderCovers"
    static let cap = 2000

    private struct Stored: Codable {
        var rule: String
        /// Oldest first.
        var urls: [String]
        /// When each was noted, in seconds since 1970, in the order of
        /// `urls`; missing in a list written before the dates.
        var at: [Double]?
    }

    /// The session's copy, read once: the order for the cap, the dates for
    /// the question. Live entries are `order[head...]`; dropping the oldest
    /// moves `head`, and the dead front is cut once it is as long as the
    /// cap, so an entry costs a constant amount on average.
    private static var order: [String]?
    private static var head = 0
    private static var members: [String: Double] = [:]
    /// Whether the session holds entries the store does not.
    private static var unwritten = false

    /// How many addresses are remembered now, aged ones included.
    static func count(defaults: UserDefaults = AppStorageKeys.store) -> Int {
        load(defaults)
        return members.count
    }

    /// Whether the address answered "none here" within the last 30 days.
    static func contains(_ url: URL, now: Double = Date().timeIntervalSince1970, defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        load(defaults)
        guard let since = members[url.absoluteString] else { return false }
        return CatalogCoverRule.stillAbsent(since: since, now: now)
    }

    /// A 404 or 410 of a cover address: noted when a catalogue names it,
    /// so browsing leaves the title out; any other address is asked again
    /// next time as before.
    static func noteAbsent(_ url: URL, defaults: UserDefaults = AppStorageKeys.store) {
        guard CatalogCoverRule.isCatalogCover(url) else { return }
        insert(url, defaults: defaults)
    }

    /// Notes the address at `now`; an address noted before takes the new
    /// date, so an aged entry that is still absent holds again.
    static func insert(_ url: URL, now: Double = Date().timeIntervalSince1970, defaults: UserDefaults = AppStorageKeys.store) {
        load(defaults)
        let address = url.absoluteString
        let known = members[address] != nil
        members[address] = now
        unwritten = true
        guard !known else { return }
        order?.append(address)
        if members.count > cap, let oldest = order?[head] {
            members[oldest] = nil
            head += 1
            if head >= cap {
                order?.removeFirst(head)
                head = 0
            }
        }
    }

    /// The person cleared the cover cache: every placeholder is asked again.
    static func forgetAll(defaults: UserDefaults = AppStorageKeys.store) {
        order = []
        head = 0
        members = [:]
        unwritten = false
        defaults.removeObject(forKey: storeKey)
    }

    /// Writes the session's entries if it holds new ones. Called by the
    /// sweep, and by the witness.
    static func flush(defaults: UserDefaults = AppStorageKeys.store) {
        guard unwritten, let order else { return }
        unwritten = false
        let live = Array(order[head...])
        let dates = live.map { members[$0] ?? Date().timeIntervalSince1970 }
        // bearable, because a list of text always encodes; a failure would only keep the older list
        guard let data = try? JSONEncoder().encode(Stored(rule: ArchiveServicePlaceholder.rule, urls: live, at: dates))
        else { return }
        defaults.set(data, forKey: storeKey)
    }

    /// The start of a new session, for a witness that proves the memory
    /// outlives it.
    static func dropSessionCopy() {
        unwritten = false
        order = nil
        head = 0
        members = [:]
    }

    private static func load(_ defaults: UserDefaults) {
        guard order == nil else { return }
        var read: [String] = []
        var dates: [String: Double] = [:]
        if let data = defaults.data(forKey: storeKey),
           // bearable, because an unreadable list only costs placeholders asked once more; the next write replaces it
           let stored = try? JSONDecoder().decode(Stored.self, from: data),
           stored.rule == ArchiveServicePlaceholder.rule {
            // A list from before the dates counts from this start.
            let start = Date().timeIntervalSince1970
            let at = stored.at.flatMap { $0.count == stored.urls.count ? $0 : nil }
            let pairs = Array(zip(stored.urls, at ?? Array(repeating: start, count: stored.urls.count)).suffix(cap))
            read = pairs.map(\.0)
            dates = Dictionary(pairs, uniquingKeysWith: { _, later in later })
        }
        order = read
        head = 0
        members = dates
    }
}

/// One network fetch per cover URL at a time. Two surfaces showing the
/// same show raced each other to the first cache write and BOTH paid the
/// download (measured: 8 of 56 fetches in a cold scroll pass were such
/// twins). The second caller now awaits the first one's task instead.
///
/// The shared task is no child of any tile, so it inherits no tile's
/// cancellation. Every tile that waits on it is counted; a tile whose task
/// is cancelled (it left the screen) leaves the count, and the shared task
/// is cancelled only when no tile waits any more. A visible tile thus never
/// gets the answer of one that left, and a fetch nobody waits for gives its
/// place at the sizing gate up.
@MainActor
enum CoverFetchCoalescer {
    private struct Flight {
        let task: Task<Artwork.Fetched, Never>
        var waiting: Int
    }
    /// The flights by the cover's name (`ImageCache.fileKey`): two addresses
    /// of one cover that differ only in their sign-in share one fetch.
    private static var inFlight: [String: Flight] = [:]

    static func fetch(_ url: URL, work: @escaping () async -> Artwork.Fetched) async -> Artwork.Fetched {
        let name = ImageCache.fileKey(for: url)
        let task: Task<Artwork.Fetched, Never>
        if var flight = inFlight[name] {
            flight.waiting += 1
            inFlight[name] = flight
            task = flight.task
        } else {
            task = Task { await work() }
            inFlight[name] = Flight(task: task, waiting: 1)
        }
        let fetched = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task { @MainActor in leave(name, task) }
        }
        if inFlight[name]?.task == task { inFlight[name] = nil }
        return fetched
    }

    /// A tile left: one fewer waits; with none left, the fetch is cancelled.
    private static func leave(_ name: String, _ task: Task<Artwork.Fetched, Never>) {
        guard var flight = inFlight[name], flight.task == task else { return }
        flight.waiting -= 1
        if flight.waiting > 0 {
            inFlight[name] = flight
        } else {
            inFlight[name] = nil
            task.cancel()
        }
    }

    #if DEBUG
    /// For a witness: how many tiles wait on the flight of this cover now,
    /// so it waits for a tile to join instead of a time.
    static func waiting(for url: URL) -> Int { inFlight[ImageCache.fileKey(for: url)]?.waiting ?? 0 }
    #endif
}

/// The chain's own voice. Main-actor bound because every caller sits on
/// the view; a lock would buy nothing and cost a hop in the scroll path.
///
/// The line is `notice`: a device archive keeps `notice` and above,
/// while `debug` stays in the ring buffer and never reaches
/// `log collect`. The line exists to be read from exactly such an
/// archive, so any lower level would make it silent where it matters.
@MainActor
enum CoverTraceLog {
    private static var counter = CoverTrace.Counter()

    /// The attempt number for this address, counted before the chain
    /// picks an exit so every exit can name it.
    static func attempt(for url: URL) -> Int {
        if counter.trackedAddresses >= CoverTrace.addressCeiling { counter.reset() }
        // Without its sign-in, so a salt per request is the same address.
        return counter.next(for: ImageCache.addressWithoutSignIn(url))
    }

    static func note(pot: CoverTrace.Pot, outcome: CoverTrace.Outcome,
                     attempt: Int, url: URL, bytes: Int? = nil) {
        let named = ImageCache.addressWithoutSignIn(url)
        Logger.library.notice(
            "\(CoverTrace.line(pot: pot, outcome: outcome, attempt: attempt, url: named, bytes: bytes), privacy: .public)")
    }
}
