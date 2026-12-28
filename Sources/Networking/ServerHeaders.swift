// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog
import Synchronization

/// The headers a person entered for a server, and the one table the four
/// ways out of the app ask: the HTTP door, the retrying fetch, the
/// background downloads and the stream of a track. No client and no caller
/// names them; `ServerHeaderRule` decides which request carries which.
///
/// Each server's headers are one item in the iCloud keychain, so they reach
/// the person's other devices with the server's address. Names and values
/// are kept together: a header always counts as a secret. Signing out of a
/// server keeps them, they guard the host and not the account; removing the
/// server from the register removes them on every device.
///
/// A keychain that cannot be read (before the first unlock) is not one
/// without headers: a request to a server that has headers then does not go
/// out at all (`Unreadable`), and the table is read again a minute later.
/// Which servers have headers is kept beside it, without the values.
nonisolated enum ServerHeaders {
    /// A request held back because its server's headers cannot be read now.
    struct Unreadable: Error, Equatable {
        let host: String
    }

    static let accountPrefix = "serverHeaders|"

    /// The headers as the person's Apple devices share them.
    static let family: SharedKeychain.Family = SharedKeychain.Family(
        prefix: accountPrefix, momentPrefix: ServerHeaderTravel.momentPrefix, awayKey: AppStorageKeys.iCloudAwayHeaders,
        writtenAt: { device.moments()[$0]?.t }, removedAt: { device.moments()[$0]?.t },
        note: { server, ms, _ in
            var moments = device.moments()
            moments[server] = ServerHeaderTravel.Noted(t: ms, o: moments[server]?.o)
            device.setMoments(moments)
        },
        digest: { value in
            do {
                return ServerHeaderTravel.digest(try JSONDecoder().decode([ServerHeaderRule.Header].self, from: Data(value.utf8)))
            } catch {
                // No moment belongs to a value that is no list of headers.
                Logger.library.notice("SERVERHEADERS an item does not decode, no moment belongs to it: \(FailureReason.of(error), privacy: .public)")
                return ""
            }
        })

    /// The headers follow the way over iCloud (`SharedKeychain.followWay`).
    static func followWay() {
        keychainTurn.withLock { _ in
            SharedKeychain.follow(family)
            tableChanged()
        }
    }
    static let readAgainAfter: TimeInterval = 60

    /// Where the table lives: the keychain and the register of servers with
    /// headers in the app, or a witness's own in its task.
    struct Keys: Sendable {
        var list: @Sendable () -> [String: String]?
        var write: @Sendable (_ account: String, _ value: String?) -> Bool
        var bases: @Sendable () -> [String]
        var setBases: @Sendable ([String]) -> Void
        /// The directory of moments and accounts per server, never a value.
        var moments: @Sendable () -> [String: ServerHeaderTravel.Noted] = { [:] }
        var setMoments: @Sendable ([String: ServerHeaderTravel.Noted]) -> Void = { _ in }
        /// The moment items of the iCloud keychain, account to value.
        var momentItems: @Sendable () -> [String: String]? = { [:] }
        /// Now, in epoch milliseconds.
        var now: @Sendable () -> Double = { Date().timeIntervalSince1970 * 1000 }
        /// The Mär Sync account signed in now, nil without one.
        var owner: @Sendable () -> String? = { nil }
    }

    #if DEBUG
    /// A witness's keys for the task that set them and the tasks it starts.
    @TaskLocal static var witness: Keys?
    #endif

    /// The sign-in the requests of this task belong to, with the headers on
    /// the screen (`Attempt`).
    @TaskLocal static var attempt: Attempt?

    static let device: Keys = Keys(
        list: { SharedKeychain.values(of: family) },
        write: { account, value in
            guard let value else {
                SharedKeychain.remove(account, of: family)
                return true
            }
            return account.hasPrefix(ServerHeaderTravel.momentPrefix)
                ? SharedKeychain.saveMoment(value, account: account, of: family)
                : SharedKeychain.save(value, account: account, of: family)
        },
        bases: { AppStorageKeys.stringArray(AppStorageKeys.serverHeaderBases) ?? [] },
        setBases: { AppStorageKeys.set($0.isEmpty ? nil : $0, for: AppStorageKeys.serverHeaderBases) },
        moments: {
            guard let data = AppStorageKeys.data(AppStorageKeys.serverHeaderMoments) else { return [:] }
            do {
                return try JSONDecoder().decode([String: ServerHeaderTravel.Noted].self, from: data)
            } catch {
                Logger.library.error("SERVERHEADERS directory does not decode, read as none: \(FailureReason.of(error), privacy: .public)")
                return [:]
            }
        },
        setMoments: { moments in
            do {
                AppStorageKeys.set(moments.isEmpty ? nil : try JSONEncoder().encode(moments), for: AppStorageKeys.serverHeaderMoments)
            } catch {
                Logger.library.error("SERVERHEADERS directory not written: \(FailureReason.of(error), privacy: .public)")
            }
        },
        momentItems: { SharedKeychain.moments(of: family) },
        owner: { account.withLock { $0 } }
    )

    /// The Mär Sync account signed in now, as the round of the feed
    /// credentials last saw it (`FeedAuthSync`): the store is asked off the
    /// main actor, where the session's account is not. A header set before
    /// the first round notes no account, and the first account takes it.
    private static let account = Mutex<String?>(nil)

    /// The account the next change of headers belongs to.
    static func follow(account scope: String?) {
        account.withLock { $0 = scope }
    }

    private static var keys: Keys {
        #if DEBUG
        if let witness { return witness }
        #endif
        return device
    }

    /// The device's table, read again after `readAgainAfter`, so headers
    /// another device put into the iCloud keychain arrive, and a table that
    /// could not be read is asked again.
    private struct Cache {
        var held: (entries: [ServerHeaderRule.Entry]?, readAt: Date)?
        /// Counts the writes of the table: what a read brought is kept only
        /// when none came while it read.
        var writes = 0
    }
    private static let cache = Mutex(Cache())

    /// After a write, inside its turn.
    private static func tableChanged() {
        cache.withLock { $0 = Cache(held: nil, writes: $0.writes + 1) }
    }

    /// The table; nil while the keychain cannot be read.
    static func entries(now: Date = Date()) -> [ServerHeaderRule.Entry]? {
        #if DEBUG
        if let witness { return read(witness) }
        #endif
        let (held, writes) = cache.withLock { ($0.held, $0.writes) }
        if let held, now.timeIntervalSince(held.readAt) < readAgainAfter { return held.entries }
        let read = read(device)
        cache.withLock { if $0.writes == writes { $0.held = (read, now) } }
        guard let read else {
            Logger.library.notice("SERVERHEADERS keychain unreadable, asked again in \(Int(readAgainAfter))s")
            return nil
        }
        // Headers another device laid down arrive in the keychain alone;
        // the register of their servers follows the table here.
        let bases = read.map { address($0.base) }.sorted()
        // In the turn of the writes, and not over one that came meanwhile.
        keychainTurn.withLock { _ in
            guard cache.withLock({ $0.writes }) == writes, bases != device.bases().sorted() else { return }
            device.setBases(bases)
        }
        return read
    }

    /// The entries the ways out lay on a request: the table without the
    /// servers at a public plain http address the person did not agree to
    /// (`ServerHeaderRule.consented`), and with the rows of the sign-in this
    /// task belongs to, and with the sign-ins of the guards (`ServerGate`).
    /// The form reads the whole table, and no guard.
    static func outgoing(now: Date = Date()) -> [ServerHeaderRule.Entry]? {
        guard let entries = entries(now: now), let gates = ServerGate.entries() else { return nil }
        return ServerHeaderRule.consented(ServerHeaderRule.gated(attempt?.laid(over: entries) ?? entries, gates: gates)) { CleartextConsent.mayReach($0) }
    }

    /// The servers that have headers or a guard, known without the keychain.
    private static var knownServers: [ServerHeaderRule.Entry] {
        (keys.bases() + ServerGate.bases).compactMap(URL.init(string:)).map { ServerHeaderRule.Entry(base: $0, headers: []) }
    }

    /// Reads the table, after lifting items kept under another spelling of
    /// their server onto the one key (`ServerHeaderRule.key`). Once lifted,
    /// a later read writes nothing; a write the keychain does not take
    /// leaves the items where they are, and the next read tries again.
    private static func read(_ keys: Keys) -> [ServerHeaderRule.Entry]? {
        // One turn with every write of the table: a header laid down while
        // the read lifts is not written over by the lifting.
        keychainTurn.withLock { _ in
            guard let items = keys.list() else { return nil }
            let lift = lifted(items, register: Set(keys.bases()))
            guard !lift.writes.isEmpty else { return table(from: lift.items) }
            for write in lift.writes where !keys.write(write.account, write.value) {
                Logger.library.error("SERVERHEADERS lifting onto the one key not taken, read as kept")
                return table(from: items)
            }
            Logger.library.notice("SERVERHEADERS lifted onto the one key: \(lift.writes.filter { $0.value != nil }.count) kept, \(lift.dropped) left out")
            return table(from: lift.items)
        }
    }

    /// Every write of the keychain items and the lifting of a read take
    /// their turn here.
    private static let keychainTurn = Mutex(())

    /// The items with each one under the one key of its server, and the
    /// writes that bring the keychain there: the new item first, then the
    /// old one removed. Of several spellings of one server, the item
    /// already under the key stays (this build wrote it, it is the newest);
    /// else the spelling the register names, else the first in order. The
    /// others are left out of the table, since a request could never tell
    /// which it gets, and stay in the keychain under their own account
    /// until the server is forgotten.
    static func lifted(_ items: [String: String], register: Set<String> = [])
        -> (items: [String: String], writes: [(account: String, value: String?)], dropped: Int) {
        var spellings: [String: [String]] = [:]
        for account in items.keys.sorted() where account.hasPrefix(accountPrefix) {
            guard let base = URL(string: String(account.dropFirst(accountPrefix.count))),
                  let key = ServerHeaderRule.key(base) else { continue }
            spellings[accountPrefix + key, default: []].append(account)
        }
        var out = items
        var writes: [(account: String, value: String?)] = []
        var dropped = 0
        for (target, accounts) in spellings.sorted(by: { $0.key < $1.key }) where accounts != [target] {
            let named = accounts.filter { register.contains(String($0.dropFirst(accountPrefix.count))) }
            let kept = accounts.contains(target) ? target : (named.first ?? accounts[0])
            if kept != target, let value = items[kept] {
                out[target] = value
                writes.append((target, value))
                out[kept] = nil
                writes.append((kept, nil))
            }
            for account in accounts where account != kept && account != target {
                out[account] = nil
                dropped += 1
            }
        }
        return (out, writes, dropped)
    }

    private static func table(from items: [String: String]?) -> [ServerHeaderRule.Entry]? {
        guard let items else { return nil }
        return items.compactMap { account, value in
            guard account.hasPrefix(accountPrefix),
                  let base = URL(string: String(account.dropFirst(accountPrefix.count))) else { return nil }
            do {
                let headers = try JSONDecoder().decode([ServerHeaderRule.Header].self, from: Data(value.utf8))
                return ServerHeaderRule.Entry(base: base, headers: headers)
            } catch {
                Logger.library.error("SERVERHEADERS an item does not decode, its server gets none: \(FailureReason.of(error), privacy: .public)")
                return nil
            }
        }
    }

    // MARK: The ways out

    /// Sets the headers of the request's server. Each of the four ways out
    /// calls it next to the app's identity.
    static func apply(to request: inout URLRequest) {
        guard let entries = outgoing() else { return }
        request = ServerHeaderRule.applied(request, entries: entries)
    }

    /// Throws `Unreadable` for a request to a server that has headers while
    /// the keychain cannot be read; such a request would reach the guard in
    /// front of the server without them.
    static func admit(_ request: URLRequest) throws {
        guard outgoing() == nil, let url = request.url else { return }
        guard ServerHeaderRule.entry(for: url, in: knownServers) != nil else { return }
        let host = url.host ?? "-"
        Logger.library.notice("SERVERHEADERS held host=\(host, privacy: .public): the headers cannot be read now")
        throw Unreadable(host: host)
    }

    /// The next request of a redirect, with the table read when the request
    /// started (a session's delegate runs outside the request's task); no
    /// table moves no server header. `access`: the first request's address
    /// and `Authorization`, which comes back on that origin only.
    static func redirected(_ request: URLRequest, from previous: URL?, entries: [ServerHeaderRule.Entry]?,
                           access: (origin: URL, value: String)? = nil) -> URLRequest {
        ServerHeaderRule.redirected(request, from: previous, entries: entries ?? [], access: access)
    }

    // MARK: The stream

    /// Whether any server has headers, or may have while the keychain
    /// cannot be read; without one no stream is asked ahead.
    static func anyServer() -> Bool {
        guard let entries = outgoing() else { return !knownServers.isEmpty }
        return !entries.isEmpty
    }

    /// Whether the stream at this address waits for its plan: its server
    /// has headers, or may have while the keychain cannot be read.
    static func needsPlan(_ url: URL) -> Bool {
        guard !url.isFileURL else { return false }
        if let entries = outgoing() { return ServerHeaderRule.entry(for: url, in: entries) != nil }
        return ServerHeaderRule.entry(for: url, in: knownServers) != nil
    }

    /// How a track's stream is built.
    enum Stream: Equatable, Sendable {
        /// The server has no headers: the asset asks the track's address
        /// with the source's headers alone.
        case plain
        /// Ask this address, with these headers (the source's sign-in and
        /// the server's headers when the address is still the server's).
        case resolved(URL, headers: [String: String])
        /// The headers cannot be read now; the track is not asked.
        case waiting
        /// The end of a stream with a sign-in could not be asked: it is
        /// not asked with the sign-in at an address whose redirects are
        /// unknown. Playback holds there with a sentence, and the next play
        /// asks again.
        case unanswered
        /// The server sends the track to another host, or down to http, with
        /// the sign-in its address carries: it is asked nowhere. The error
        /// is the one its lists end with there.
        case refused(SubsonicClient.SubsonicError)
    }

    /// The stream of a track on a server with headers is asked at the end
    /// of its redirects (`end(of:server:)`): a stream asset follows a
    /// redirect itself, and its later requests go straight to the end of
    /// the redirect with every header of the asset, `Authorization` too.
    static func stream(for url: URL, sourceHeaders: [String: String]) async -> Stream {
        guard let entries = outgoing() else {
            do {
                try admit(URLRequest(url: url))
                return .plain
            } catch {
                return .waiting
            }
        }
        guard let server = ServerHeaderRule.entry(for: url, in: entries) else { return .plain }
        var request = URLRequest(url: url)
        for (name, value) in sourceHeaders { request.setValue(value, forHTTPHeaderField: name) }
        do {
            guard let end = try await self.end(of: ServerHeaderRule.applied(request, entries: entries), server: server) else {
                return .unanswered
            }
            return .resolved(end.url ?? url, headers: end.allHTTPHeaderFields ?? [:])
        } catch {
            return .refused(error)
        }
    }

    /// The request to the end of a server's redirects, for the two ways
    /// that follow a redirect without asking (a stream asset and the
    /// background session of the downloads, measured). The address is
    /// asked over the HTTP door (`endAddress(of:)`), reading the head of
    /// the answer and no body, where a
    /// redirect passes the rule: an end at the server keeps the request with
    /// its headers; an end anywhere else gets a bare request, without the
    /// server's headers and without the source's sign-in (the request that
    /// follows a redirect drops `Authorization` itself, measured; a stream
    /// asset's later requests to that end carry it, measured, so the end
    /// is asked bare). A later redirect of that end by the server itself
    /// still carries the headers: the way follows it without asking.
    /// Nil when the end cannot be asked: the way is not built, since its
    /// own address could redirect anywhere with the headers. Without a
    /// `server` with headers it is asked for a sign-in in the address
    /// (`SignInReach.rides`); it throws where the redirect would hand that on.
    static func end(of request: URLRequest, server: ServerHeaderRule.Entry?) async throws(SubsonicClient.SubsonicError) -> URLRequest? {
        guard let url = request.url else { return request }
        guard let end = try await endAddress(of: request) else {
            Logger.library.notice("SERVERHEADERS not asked host=\(url.host ?? "-", privacy: .public): the end of its redirects is unknown")
            return nil
        }
        guard let entries = outgoing(), ServerHeaderRule.entry(for: end, in: entries) == server,
              server != nil || SignInReach.mayCarry(own: url, target: end) else {
            var bare = URLRequest(url: end)
            bare.timeoutInterval = request.timeoutInterval
            // A download for Wi-Fi only stays one at the other host.
            bare.allowsCellularAccess = request.allowsCellularAccess
            bare.allowsExpensiveNetworkAccess = request.allowsExpensiveNetworkAccess
            return bare
        }
        var kept = request
        kept.url = end
        return kept
    }

    /// How long the ask for the end of a stream's redirects may stay
    /// without an answer: a start, a jump and a rebuild wait for it, so a
    /// host that accepts and never answers holds them this long and no
    /// longer.
    nonisolated static let endAskLimit: TimeInterval = 10
    /// How long it may stay so at a host that answers another question
    /// meanwhile: that one works on the file, a transcoder before its first
    /// byte, and is waited for as long as a request waits by default.
    nonisolated static let slowEndLimit: TimeInterval = 60

    #if DEBUG
    /// For witnesses: a shorter limit of the ask, so a witness of the limit
    /// does not wait the ten seconds of the product. Behind a lock, read by
    /// any ask.
    nonisolated static var _testEndAskLimit: TimeInterval? {
        get { endAskLimitOfWitness.withLock { $0 } }
        set { endAskLimitOfWitness.withLock { $0 = newValue } }
    }
    private nonisolated static let endAskLimitOfWitness = Mutex<TimeInterval?>(nil)
    #endif

    /// The address at the end of a request's redirects, or nil when it
    /// cannot be asked. Asked once over the HTTP door with
    /// `Range: bytes=0-0`, a song of Jellyfin with HEAD first (`askedEnd`);
    /// only the head of the answer is read, because a
    /// server that ignores the range sends the whole file, or a transcoded
    /// stream without end. The door drops `Authorization` at a redirect, so
    /// the question itself carries a sign-in to no other host. One in the
    /// address ends it: a redirect that would hand it on is not followed,
    /// and the error says where it led, as a list of that server says it.
    ///
    /// A slow answer is no refusal: past `endAskLimit` a host that is there
    /// (`isThere`) is waited for, up to `slowEndLimit`; any other is let go.
    static func endAddress(of request: URLRequest) async throws(SubsonicClient.SubsonicError) -> URL? {
        guard let url = request.url else { return nil }
        #if DEBUG
        let limit = _testEndAskLimit ?? endAskLimit
        #else
        let limit = endAskLimit
        #endif
        let asked: Result<URL?, SubsonicClient.SubsonicError> = await withTaskGroup(of: EndNews.self) { group in
            group.addTask {
                do throws(SubsonicClient.SubsonicError) { return .end(.success(try await askedEnd(of: request, at: url))) } catch { return .end(.failure(error)) }
            }
            group.addTask { await isThere(url, within: limit) ? .slow : .silent }
            for await news in group {
                switch news {
                case .end(let end):
                    group.cancelAll()
                    return end
                case .slow:
                    Logger.library.notice("SERVERHEADERS end still asked, the host is there and slow with it: host=\(url.host ?? "-", privacy: .public)")
                case .silent:
                    group.cancelAll()
                    return .success(nil)
                }
            }
            return .success(nil)
        }
        return try asked.get()
    }

    /// What the wait for an end learns.
    private enum EndNews: Sendable {
        case end(Result<URL?, SubsonicClient.SubsonicError>)
        case slow, silent
    }

    /// Whether the host of `url` answers a question for its root, put after
    /// half of `limit` and without a sign-in. A no comes at `limit` and not
    /// before, so the end keeps its time. An answer of 500 and above is a
    /// no: a proxy whose server is gone.
    private static func isThere(_ url: URL, within limit: TimeInterval) async -> Bool {
        let end = ContinuousClock.now + .seconds(limit)
        await WaitLimit.pause(.seconds(limit / 2))
        guard !Task.isCancelled else { return false }
        var root = URLComponents()
        root.scheme = url.scheme
        root.host = url.host
        root.port = url.port
        root.path = "/"
        if let address = root.url {
            do {
                let (bytes, response) = try await HTTP.bytes(for: URLRequest(url: address, timeoutInterval: limit / 2))
                bytes.task.cancel()
                if let status = (response as? HTTPURLResponse)?.statusCode, status < 500 { return true }
            } catch {
                Logger.library.notice("SERVERHEADERS host does not answer either host=\(url.host ?? "-", privacy: .public) reason=\(FailureReason.of(error), privacy: .public)")
            }
        }
        await WaitLimit.pause(max(.zero, ContinuousClock.now.duration(to: end)))
        return false
    }

    /// The question for the end; nil when it failed. Jellyfin is asked with
    /// HEAD: a GET, also one for a single byte, begins a conversion of a file
    /// the server converts (measured with 10.7.7 and 12.4.0). HEAD counts
    /// where it finds the end, and where the sign-in is refused, as GET would
    /// be. After every other answer, and after none, the range is asked as
    /// everywhere else, in the time that is left: something in front of the
    /// server may take GET alone, and that says nothing about a redirect.
    private static func askedEnd(of request: URLRequest, at url: URL) async throws(SubsonicClient.SubsonicError) -> URL? {
        guard SubsonicSoundAnswer.isAtJellyfin(url) else {
            return try await answeredEnd(of: request, at: url, method: "GET", within: slowEndLimit).end
        }
        let began = ContinuousClock.now
        let head = try await answeredEnd(of: request, at: url, method: "HEAD", within: slowEndLimit)
        if let status = head.status, status == 401 || (status < 400 && head.end != nil) { return head.end }
        let left = slowEndLimit - began.duration(to: .now) / .seconds(1)
        guard !Task.isCancelled, left >= 1 else { return nil }
        Logger.library.notice("SERVERHEADERS end asked again with a range host=\(url.host ?? "-", privacy: .public) headStatus=\(head.status ?? 0)")
        return try await answeredEnd(of: request, at: url, method: "GET", within: left).end
    }

    /// One question for the end: where the answer came from, nil when none
    /// came or it is no end, and its status. A GET asks for one byte. The
    /// length is not read: Jellyfin 10.7.7 names none to a HEAD. A song whose
    /// address carries the sign-in and whose own server answers in words has
    /// its end at `url`, also where the words stand on a page the server led
    /// to: the player and the download ask the song and refuse the words.
    private static func answeredEnd(of request: URLRequest, at url: URL, method: String,
                                    within limit: TimeInterval) async throws(SubsonicClient.SubsonicError) -> (end: URL?, status: Int?) {
        var probe = request
        probe.httpMethod = method
        if method == "GET" { probe.setValue("bytes=0-0", forHTTPHeaderField: "Range") }
        probe.timeoutInterval = limit
        let redirects = RedirectGuard { !SignInReach.handsOn(from: url, to: $0) }
        let rides = SignInReach.rides(in: url)
        let response: URLResponse
        do {
            let (bytes, answer) = try await HTTP.bytes(for: probe, redirects: redirects)
            bytes.task.cancel()
            response = answer
        } catch {
            Logger.library.notice("SERVERHEADERS end unknown host=\(url.host ?? "-", privacy: .public) reason=\(FailureReason.of(error), privacy: .public)")
            return (nil, nil)
        }
        let status = (response as? HTTPURLResponse)?.statusCode
        let foreign = rides ? redirects.foreignRedirect(of: SignInReach.server(of: url)) : nil
        if redirects.refused {
            Logger.library.error("SERVERHEADERS end refused, it would get the sign-in: host=\(url.host ?? "-", privacy: .public)")
            throw foreign.map { .redirected($0) } ?? SubsonicClient.failure(forStatus: status ?? 0)
        }
        // An answer that still names a `Location` is a redirect the door
        // did not follow.
        if (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Location") != nil {
            Logger.library.notice("SERVERHEADERS end not followed host=\(url.host ?? "-", privacy: .public)")
            return (nil, status)
        }
        let end = response.url ?? url
        guard !SubsonicSoundAnswer.counts(type: response.mimeType, asked: url) else { return (end, status) }
        Logger.library.notice("SERVERHEADERS end is no sound host=\(end.host ?? "-", privacy: .public)")
        if rides, SignInReach.mayCarry(own: url, target: end) { return (url, status) }
        // A page elsewhere, asked without the sign-in, stands in for the song.
        if let foreign { throw .redirected(foreign) }
        return (nil, status)
    }

    // MARK: The table itself

    static func account(for base: URL) -> String {
        accountPrefix + address(base)
    }

    /// The server's address as the table and the register name it: its one
    /// key, the same form the rule matches by.
    static func address(_ base: URL) -> String {
        ServerHeaderRule.key(base) ?? KnownServers.normalized(base.absoluteString)
    }

    /// Lays a server's headers down (empty removes them) and notes the
    /// server in the register; false when the keychain did not take them.
    @discardableResult
    static func set(_ headers: [ServerHeaderRule.Header], for base: URL) -> Bool {
        let account = account(for: base)
        let address = address(base)
        let value: String?
        if headers.isEmpty {
            value = nil
        } else {
            do {
                value = String(decoding: try JSONEncoder().encode(headers), as: UTF8.self)
            } catch {
                Logger.library.error("SERVERHEADERS headers do not encode: \(FailureReason.of(error), privacy: .public)")
                return false
            }
        }
        let keys = Self.keys
        let taken = keychainTurn.withLock { _ in
            guard keys.write(account, value) else { return false }
            var bases = keys.bases().filter { $0 != address }
            if !headers.isEmpty { bases.append(address) }
            keys.setBases(bases)
            note(address, headers: headers, at: keys.now(), keys: keys)
            tableChanged()
            return true
        }
        guard taken else {
            Logger.library.error("SERVERHEADERS headers not kept host=\(base.host ?? "-", privacy: .public): the keychain did not take them")
            return false
        }
        return true
    }

    /// The headers laid down for exactly this server (any spelling of its
    /// address, not one it lies under); empty when it has none, nil while
    /// the keychain cannot be read.
    static func stored(for base: URL) -> [ServerHeaderRule.Header]? {
        guard let entries = entries() else { return nil }
        let address = address(base)
        return entries.first { Self.address($0.base) == address }?.headers ?? []
    }

    /// What became of the headers when a sheet's address changed.
    enum Move: Equatable, Sendable {
        /// Laid down under the new address, removed under the old.
        case moved
        /// The old address had none, or both name the same server.
        case nothingToMove
        /// The new address is a server with headers of its own: both keep
        /// theirs, and the sheet now shows the new server's.
        case targetHasOwn
        /// The keychain cannot be read, or did not take the write.
        case notTaken
    }

    /// The headers of a server move with its address, so nothing stays
    /// behind for the old one; never onto a server with headers of its own,
    /// which would get another server's secret and lose its own.
    @discardableResult
    static func move(from old: URL, to new: URL) -> Move {
        guard address(old) != address(new) else { return .nothingToMove }
        guard let target = stored(for: new), let headers = stored(for: old) else {
            Logger.library.error("SERVERHEADERS not moved host=\(new.host ?? "-", privacy: .public): the keychain cannot be read")
            return .notTaken
        }
        if !target.isEmpty {
            Logger.library.notice("SERVERHEADERS not moved host=\(new.host ?? "-", privacy: .public): the new address has headers of its own")
            return .targetHasOwn
        }
        guard !headers.isEmpty else { return .nothingToMove }
        guard set(headers, for: new), set([], for: old) else { return .notTaken }
        return .moved
    }

    // MARK: Over Mär Sync

    /// The entries this device carries for the account `owner`
    /// (`ServerHeaderTravel.travelling`); nil while the keychain cannot be
    /// read, never empty for that.
    static func travelling(owner: String) -> [String: ServerHeaderTravel.Entry]? {
        let keys = Self.keys
        return keychainTurn.withLock { _ in
            guard let state = travelState(keys) else { return nil }
            // The first account takes the headers noted under none.
            let taken = ServerHeaderTravel.taken(table: state.table, directory: state.directory, owner: owner)
            if taken != state.directory { keys.setMoments(taken) }
            // A server whose item does not decode carries nothing: without
            // its headers its entry would be a tombstone, and the other
            // devices would drop theirs.
            return ServerHeaderTravel.travelling(table: state.table, directory: taken.filter { !state.undecoded.contains($0.key) },
                                                 items: state.items, owner: owner)
        }
    }

    /// Lays down the entries of other devices that are newer than this
    /// device's, each with its own moment, under the account signed in now;
    /// a tombstone removes. Nothing while the keychain cannot be read.
    static func arrive(_ entries: [String: ServerHeaderTravel.Entry]) {
        let keys = Self.keys
        keychainTurn.withLock { _ in
            guard let state = travelState(keys) else {
                Logger.library.notice("SERVERHEADERS arrivals held: the keychain cannot be read")
                return
            }
            var laid = 0
            for (key, entry) in entries where key.hasPrefix(ServerHeaderTravel.prefix) {
                let server = String(key.dropFirst(ServerHeaderTravel.prefix.count))
                let current = state.table[server] ?? []
                // Here nothing at all: any arrival is newer.
                let held = state.directory[server] != nil || state.table[server] != nil
                    ? ServerHeaderTravel.moment(own: state.directory[server]?.t ?? 0, item: state.items[server], current: current)
                    : -1
                guard entry.at > held, URL(string: server) != nil else { continue }
                let value: String?
                if entry.headers.isEmpty {
                    value = nil
                } else {
                    do {
                        value = String(decoding: try JSONEncoder().encode(entry.headers), as: UTF8.self)
                    } catch {
                        Logger.library.error("SERVERHEADERS an arrival does not encode: \(FailureReason.of(error), privacy: .public)")
                        continue
                    }
                }
                guard keys.write(accountPrefix + server, value) else {
                    Logger.library.error("SERVERHEADERS an arrival not taken by the keychain")
                    continue
                }
                var bases = keys.bases().filter { $0 != server }
                if !entry.headers.isEmpty { bases.append(server) }
                keys.setBases(bases)
                note(server, headers: entry.headers, at: entry.at, keys: keys)
                laid += 1
            }
            guard laid > 0 else { return }
            Logger.library.notice("SERVERHEADERS arrived count=\(laid)")
            tableChanged()
        }
    }

    /// What travelling and arriving read: the table by server key, the
    /// directory, the moment items and the servers whose item does not
    /// decode; nil while the keychain cannot be read.
    private static func travelState(_ keys: Keys)
        -> (table: [String: [ServerHeaderRule.Header]], directory: [String: ServerHeaderTravel.Noted],
            items: [String: ServerHeaderTravel.MomentItem], undecoded: Set<String>)? {
        guard let listed = keys.list() else { return nil }
        let items = lifted(listed, register: Set(keys.bases())).items
        guard let rows = table(from: items) else { return nil }
        var byServer: [String: [ServerHeaderRule.Header]] = [:]
        for row in rows { byServer[address(row.base)] = row.headers }
        let undecoded = Set(items.keys.compactMap { account -> String? in
            guard account.hasPrefix(accountPrefix) else { return nil }
            return URL(string: String(account.dropFirst(accountPrefix.count))).map(address)
        }).subtracting(byServer.keys)
        var moments: [String: ServerHeaderTravel.MomentItem] = [:]
        for (account, raw) in keys.momentItems() ?? [:] where account.hasPrefix(ServerHeaderTravel.momentPrefix) {
            do {
                moments[String(account.dropFirst(ServerHeaderTravel.momentPrefix.count))] =
                    try JSONDecoder().decode(ServerHeaderTravel.MomentItem.self, from: Data(raw.utf8))
            } catch {
                // A moment item of another form counts for nothing; the
                // device's own moment stays.
                Logger.library.notice("SERVERHEADERS a moment item does not decode, the own moment counts: \(FailureReason.of(error), privacy: .public)")
            }
        }
        return (byServer, keys.moments(), moments, undecoded)
    }

    /// Notes a change of a server's headers: its moment and the account now
    /// in the directory, and the moment with the hash of the headers in the
    /// iCloud keychain for the person's other Apple devices. Inside the turn.
    private static func note(_ server: String, headers: [ServerHeaderRule.Header], at: Double, keys: Keys) {
        var moments = keys.moments()
        moments[server] = ServerHeaderTravel.Noted(t: at, o: keys.owner())
        keys.setMoments(moments)
        let item = ServerHeaderTravel.MomentItem(t: at, d: ServerHeaderTravel.digest(headers))
        do {
            let value = String(decoding: try JSONEncoder().encode(item), as: UTF8.self)
            if !keys.write(ServerHeaderTravel.momentPrefix + server, value) {
                Logger.library.error("SERVERHEADERS moment item not taken by the keychain")
            }
        } catch {
            Logger.library.error("SERVERHEADERS moment item does not encode: \(FailureReason.of(error), privacy: .public)")
        }
    }

    /// Removes a server from the register by hand, and its headers on every
    /// device with it. `at` is the moment of a removal that arrived over the
    /// choices; without it the removal is now.
    static func forget(_ entry: KnownServer, defaults: UserDefaults? = nil, at: Double? = nil) {
        KnownServers.forget(entry, defaults: defaults ?? AppStorageKeys.store)
        keychainTurn.withLock { _ in
            guard let items = keys.list() else {
                Logger.library.error("SERVERHEADERS forget: the keychain cannot be read, the headers of the server stay")
                return
            }
            let matching = items.keys.filter {
                KnownServers.sameServer(String($0.dropFirst(accountPrefix.count)), entry.url)
            }
            // Each item by its own account, so one still under an old
            // spelling goes too.
            for account in matching where !keys.write(account, nil) {
                Logger.library.error("SERVERHEADERS forget: an item of the server was not removed")
            }
            keys.setBases(keys.bases().filter { !KnownServers.sameServer($0, entry.url) })
            // The removal travels as a tombstone under the server's one key,
            // with the moment of a removal that arrived, else now.
            if let base = URL(string: entry.url) {
                note(address(base), headers: [], at: at ?? keys.now(), keys: keys)
            }
            tableChanged()
        }
    }
}
