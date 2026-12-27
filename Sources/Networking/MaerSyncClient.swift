// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog
import Synchronization

/// Where the Mär sync service is and the token this device holds for it.
/// The token was issued to ONE device by the sign-in; it rides in a
/// header and never in an address, because an address is copied into
/// every access log and proxy record between the device and the service.
nonisolated struct MaerSyncAccess: Equatable, Sendable {
    var baseURL: URL
    var token: Secret

    /// What the person set up, or nil while no service is configured. An
    /// address without a token is not an access: the sign-in issues the
    /// token, and until then nothing runs.
    static func stored() -> MaerSyncAccess? {
        read().access
    }

    /// The same, saying whether a missing access is missing or its token
    /// could not be read (`MaerSyncAccessRead`).
    static func read() -> MaerSyncAccessRead {
        let signpost = PerfSignpost.accessRead()
        defer { signpost.end() }
        // The one item first: address, account and token written in one go.
        // The address and account of the page follow it when a crash left
        // them behind; without the item the old form holds, the bare token
        // at the stored address. An item that cannot be read now is not
        // the old form.
        let itemRead = AppStorageKeys.maerSyncAccessRead
        if case .unreadable = itemRead {
            return MaerSyncAccessRead.of(url: AppStorageKeys.maerSyncURLValue, token: .unreadable)
        }
        let bare = AppStorageKeys.maerSyncTokenRead
        let item = MaerSyncStoredAccess.counting(itemRead, beside: bare)
        if let item { MaerSyncSignIn.followTheItem(item) }
        let url = AppStorageKeys.maerSyncURLValue
        // Under a sign-out mark a token that stayed is no access: the
        // address stays on purpose, and with it a token would be a whole
        // sign-in again after a restart.
        if let base = MaerSyncPaths.normalized(url), MaerSyncSignedOutMark.isSet(base) { return .absent }
        // An address stored with a path, a query or a fragment reads as
        // signed out; the log says so once per start.
        if MaerSyncPaths.readsSignedOutForPath(url) { MaerSyncPathSilence.sayOnce(url) }
        return MaerSyncAccessRead.of(url: url, token: bare)
    }
}

/// The one line per start that says why the sync service is gone for an
/// address stored with a path, a query or a fragment.
nonisolated enum MaerSyncPathSilence {
    private static let said = Mutex(false)

    static func sayOnce(_ url: String) {
        guard said.withLock({ before in defer { before = true }; return !before }) else { return }
        let host = MaerSyncPaths.signOutBase(url)?.host ?? "-"
        Logger.library.notice("MAERSYNC stored address with a path, query or fragment reads as signed out host=\(host, privacy: .public)")
    }
}

/// What the stored access of the sync service says. A token that could not
/// be read (the device not unlocked since it started) is no missing one:
/// the families stay with the service and nothing goes to iCloud, until a
/// read answers (`MaerSyncSession.rereadIfUnknown`).
nonisolated enum MaerSyncAccessRead: Equatable, Sendable {
    case access(MaerSyncAccess)
    case absent
    case unknown

    /// An address without a token is not an access: the sign-in issues the
    /// token, and until then nothing runs.
    static func of(url: String, token: KeychainRead) -> MaerSyncAccessRead {
        guard let base = MaerSyncPaths.normalized(url) else { return .absent }
        switch token {
        case .unreadable: return .unknown
        case .missing, .undecodable: return .absent
        case .value(let text): return text.isEmpty ? .absent : .access(MaerSyncAccess(baseURL: base, token: text))
        }
    }

    var access: MaerSyncAccess? {
        if case .access(let access) = self { return access }
        return nil
    }

    /// Whether the families travel over the service: with an access, and
    /// while it is unknown, so no factory picks an iCloud carrier on an
    /// unreadable token. The ONE rule of the five factories.
    var servesFamilies: Bool { self != .absent }
}

extension MaerSyncIdentity {
    /// The identity by the pin: the key's fingerprint when it reads, the
    /// address only when there is no pin at all, and unknown when a pin is
    /// there but cannot be read now or is damaged: an account that is the
    /// same must never be named otherwise for a run.
    static func read(access: MaerSyncAccess?, owner: String, pin: ServiceKeyPin.PinRead) -> ServiceKeyIdentityRead {
        guard let access else { return .none }
        switch pin {
        case .held(let fingerprint): return .known(MaerSyncIdentity(service: fingerprint, owner: owner))
        case .none: return .known(MaerSyncIdentity(service: "address:\(access.baseURL.absoluteString)", owner: owner))
        case .unreadable, .damaged: return .unknown
        }
    }

    /// The identity of the stored access as the keychain reads it now;
    /// unknown also while the name of its stock cannot be told
    /// (`StockService`), so nothing runs and no family hands over.
    static func readStored() -> ServiceKeyIdentityRead {
        let access = MaerSyncAccess.stored()
        let owner = AppStorageKeys.maerSyncOwnerValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let identity = read(access: access, owner: owner, pin: access.map { ServiceKeyPin.read(for: $0.baseURL) } ?? .none)
        let defaults = AppStorageKeys.store
        if case .known(let known) = identity,
           StockService.name(of: known, in: defaults, shelf: AppStorageKeys.identityShelf(for: defaults)) == nil { return .unknown }
        return identity
    }

    /// Whether this identity names its service by the address, as a device
    /// does whose access stood without a pin.
    var isByAddress: Bool { service.hasPrefix("address:") }


    /// The identity of the access set up on this device, or nil while none
    /// is: the held fingerprint of the service's key and the account name.
    /// A service without a held key is named by its normalized address.
    static func stored() -> MaerSyncIdentity? {
        if case .known(let identity) = readStored() { return identity }
        return nil
    }
}

/// One document as the service hands it out: the bytes, the format the
/// writer named, and the version that is its etag.
nonisolated struct MaerSyncDocument: Equatable, Sendable {
    var body: Data
    var format: Int
    var etag: String
}

/// One entry of a listing: a scope that holds a document, the version
/// that reads back, its format. Names only, never bodies.
nonisolated struct MaerSyncListed: Equatable, Sendable {
    var scope: String
    var etag: String
    var format: Int
}

/// What a write came back as. `stale` is the compare-and-set saying no:
/// the version named is not the stored one, and `current` is the stored
/// one when the service said it. `refused` is one of the gates, and the
/// sentence names which.
nonisolated enum MaerSyncWriteOutcome: Equatable, Sendable {
    case written(etag: String)
    case stale(current: String?)
    case refused(reason: String)
}

/// One announcement off the changes socket: which document moved.
nonisolated struct MaerSyncAnnouncement: Equatable, Sendable {
    var kind: String
    var scope: String
    var version: String
}

/// Why the service could not answer. `unauthorized` stops the rounds
/// until the person signs in again; the rest is tried again at the next
/// occasion.
nonisolated enum MaerSyncFailure: Error, Equatable, Sendable {
    case unauthorized
    /// The service is there and has no static key yet, so it cannot answer
    /// a handshake. Its own name rather than a bare `status(503)`, because
    /// it is a situation a PERSON can end: the operator lets the service
    /// make its identity once, and it never comes back. A number would send
    /// whoever reads it looking for a fault in the app.
    case serviceHasNoKey
    /// The session this request went through has ended (410). Costs one
    /// handshake and one retry, inside the tunnel; a caller sees it only
    /// when the retry met it again.
    case sessionEnded
    /// The service at the address offers a different key than the one this
    /// device holds. Nothing was sent to it. The rounds stop until a person
    /// has looked at both fingerprints.
    case serviceKeyChanged(held: String, offered: String)
    /// The first meeting of a key the keychain did not take: nothing is
    /// held, so the handshake does not open; a key never held would let
    /// every key count as the first one. `status` is what the keychain
    /// reported. The rounds keep running and the page says it until a
    /// handshake holds.
    case keyPinNotStored(status: OSStatus?)
    /// A 401 with `X-Maer-Refusal: password-changed`: this token was
    /// withdrawn because the account's password changed on some device.
    /// It stops the rounds like `unauthorized`, and it can say why.
    case passwordChanged
    /// 428 on a sign-in with a password the operator set: it only changes
    /// itself, nothing else happens with it.
    case operatorSetPassword
    /// 429: too many failed attempts for this owner from this address.
    /// `retryAfter` is the service's `Retry-After` in seconds, when it
    /// sent one. Never retried by itself.
    case tooManyAttempts(retryAfter: Int?)
    /// The service is older than this app: it answers 426 on `/v2/key`, in
    /// the tunnel, or to a request inside the session, the status it gives
    /// requests it reads as plain; on `/v2/key` also 401 with the Bearer
    /// scheme and its JSON reason. A 404 is never this: no service answers
    /// it on these ways, so it stays a status. Retrying cannot help;
    /// the rounds stop and the page says so, until the next sign-in or
    /// start (retrying on every occasion helps nothing against an older service).
    case serviceIsOlder
    case status(Int)
    case unreadable

    /// The reason in a log line: a code or a name, never an address.
    ///
    /// The own cases come first and by name, because `sessionEnded` says
    /// more than any number a bridge could give them. Everything else is
    /// the shared rule, which used to stop at the class name here.
    static func reason(of error: Error) -> String {
        if let failure = error as? MaerSyncFailure { return String(describing: failure) }
        return FailureReason.of(error)
    }
}

/// The status the service answered with, for the one place that puts a
/// number behind a sentence; the named cases carry none.
extension MaerSyncFailure: ReportedCode {
    nonisolated var reportedCode: Int? {
        if case .status(let status) = self { return status }
        return nil
    }
}

/// What a thrown error counts as on a way of the sync (`MaerSyncFailing`,
/// pure in Models): only a status the service answered counts; the named
/// failures have their own states. Here, beside the failure it reads.
extension MaerSyncFailing {
    nonisolated static func outcome(of error: Error) -> Outcome {
        if case .status(let status)? = error as? MaerSyncFailure { return .status(status) }
        // The line without an answer; a request called off asked nobody.
        if let line = error as? URLError, line.code != .cancelled, line.code != .badServerResponse { return .silent }
        return .other
    }
}

/// The last refusal the service gave this device, for the settings page:
/// a refused write is the one failure that must not stay silent (a pot
/// that shrank, a format the service holds newer), and the queue waits
/// behind it until someone looks.
nonisolated struct MaerSyncRefusal: Equatable, Sendable {
    var kind: String
    var reason: String
    var at: Date

    /// The line the page shows: when, in the language of the person. The
    /// reason is the service's own English text; it stays in the log line,
    /// the footer says what follows.
    var sentence: String {
        String(localized: "The service refused a write on \(at.formatted(date: .abbreviated, time: .shortened)).")
    }
}

/// Whether a kind rests: the service holds its document in a form newer
/// than this build reads (`X-Maer-Format`). It writes that kind again only
/// once it reads the newer form (the contract on 409); a form not newer,
/// or no document, is no reason to rest.
nonisolated enum MaerSyncFormatHold {
    static func rests(own: Int, stored: Int?) -> Bool {
        guard let stored else { return false }
        return stored > own
    }
}

/// Which sentence stands under a refusal: a kind that rests at a newer form
/// waits for an update of this app, every other one tries again at the next
/// occasion. The one place that decides.
nonisolated enum MaerSyncRefusalFooter: Equatable {
    case triesAgain, waitsForUpdate

    static func of(kind: String, formatHolds: [String: Int]) -> MaerSyncRefusalFooter {
        formatHolds[kind] == nil ? .triesAgain : .waitsForUpdate
    }

    /// The sentence itself. A kind that rests writes again only after an
    /// update of this app, so it does not say that it tries again.
    var sentence: String {
        switch self {
        case .triesAgain:
            String(localized: "Nothing was lost: the device keeps what it wrote and tries again at the next occasion. A pot that shrank or a format the service holds newer is not something this device decides on its own.")
        case .waitsForUpdate:
            String(localized: "Nothing was lost. This device syncs again once Mär is updated.")
        }
    }
}

/// One kind at rest: the form the service holds, and the refusal that
/// started the rest, for the settings page after a launch.
nonisolated struct MaerSyncRest: Codable, Equatable, Sendable {
    var format: Int
    var reason: String
    var at: Double
}

/// The stored rests, read entry by entry. An entry that does not read is a
/// kind whose rest is unknown; a record that does not read at all leaves
/// every kind unknown. Unknown is never "no rest": those kinds wait for a
/// fetch that reads the form of their document. An entry under a kind this
/// build does not know is a newer build's: it is skipped, neither rest nor
/// unknown, and carried back as stored (`foreign`).
nonisolated enum MaerSyncRestRecord {
    struct Read: Equatable {
        var rests: [String: MaerSyncRest]
        var unread: Set<String>
        /// The entries of kinds this build does not know, as stored.
        var foreign: [String: Data] = [:]
        /// What did not read, for the log; nil when everything read.
        var trouble: String?
    }

    static func read(_ data: Data, kinds: Set<String>) -> Read {
        let entries: [String: Entry]
        let raw: [String: Any]
        do {
            entries = try JSONDecoder().decode([String: Entry].self, from: data)
            raw = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        } catch {
            return Read(rests: [:], unread: kinds, trouble: "the record is no set of rests")
        }
        var rests: [String: MaerSyncRest] = [:]
        var unread: Set<String> = []
        var foreign: [String: Data] = [:]
        for (kind, entry) in entries {
            guard kinds.contains(kind) else {
                do {
                    foreign[kind] = try JSONBody.data(raw[kind] as Any, options: [.fragmentsAllowed])
                } catch {
                    // Not carried is lost on the next write: the record waits as stored.
                    return Read(rests: [:], unread: kinds, trouble: "an entry of a foreign kind does not carry")
                }
                continue
            }
            if let rest = entry.rest { rests[kind] = rest } else { unread.insert(kind) }
        }
        return Read(rests: rests, unread: unread, foreign: foreign,
                    trouble: unread.isEmpty ? nil : "an entry is no rest")
    }

    /// The record to store: the own rests and the foreign entries as they came.
    static func encode(rests: [String: MaerSyncRest], foreign: [String: Data]) throws -> Data {
        var record = try JSONSerialization.jsonObject(with: JSONEncoder().encode(rests)) as? [String: Any] ?? [:]
        for (kind, entry) in foreign where record[kind] == nil {
            record[kind] = try JSONSerialization.jsonObject(with: entry, options: [.fragmentsAllowed])
        }
        return try JSONBody.data(record, options: [.sortedKeys])
    }

    /// One entry; one that does not decode stays an entry, without a rest.
    private struct Entry: Decodable {
        let rest: MaerSyncRest?
        init(from decoder: Decoder) throws {
            do { rest = try MaerSyncRest(from: decoder) } catch { rest = nil }
        }
    }
}

/// The questions the carriers ask the service. Small on purpose: a
/// witness answers them from a dictionary.
protocol MaerSyncTransport: AnyObject, Sendable {
    /// The document, or nil when the service holds none.
    func fetch(kind: String, scope: String, access: MaerSyncAccess) async throws -> MaerSyncDocument?
    /// `declaredShrink` says "I meant to make it smaller". The stands
    /// declare it only where the person begins them anew: any other smaller
    /// pot is the loss the service refuses.
    func write(kind: String, scope: String, body: Data, format: Int, ifMatch: String?,
               declaredShrink: Bool, access: MaerSyncAccess) async throws -> MaerSyncWriteOutcome
    func list(kind: String, access: MaerSyncAccess) async throws -> [MaerSyncListed]
    /// A token for this device, for an owner and the PROOF of the password
    /// (contract version 6). The password itself never goes this way.
    func token(owner: String, proof: Secret, device: String, at baseURL: URL) async throws -> Secret
    /// The salt, the stretching and the form of an owner's password.
    func salt(owner: String, at baseURL: URL) async throws -> MaerSyncSalt
    /// A new password, sent only as its proof; answers a token for this
    /// device. `current` is a password itself only for an account the
    /// service reported in form `secret`.
    func changePassword(owner: String, device: String, current: MaerSyncCurrent,
                        new: MaerSyncNewPassword, at baseURL: URL) async throws -> Secret
    /// The status the health route answered with, or nil when a response
    /// carried none. A code, not a verdict: the caller turns it into a
    /// sentence, because an answer that refuses is not silence and must
    /// not be told as silence.
    func health(at baseURL: URL) async throws -> Int?
    /// The service's static public key and its written fingerprint, without
    /// a token. A REQUIREMENT and not only a method of the door: the sign-in
    /// calls it through `any MaerSyncTransport`, and a call through the
    /// existential binds to the protocol, so a method that only the door had
    /// would leave the witness driving something the sign-in never runs.
    func serviceKey(at baseURL: URL) async throws -> MaerSyncServiceKey
}

/// The changes socket: opened once, it hands over announcements until it
/// closes, and says so once. It never reconnects by itself. The occasions
/// the runners already have (the start, the foreground, the tick while
/// playing) open it again and fetch what was missed, so there is no timer
/// of its own to keep. `onClose` says whether the line ever stood (the
/// handshake passed and the first frame went out), so a failed open can be
/// told from an end after a while.
@MainActor
protocol MaerSyncAnnouncer: AnyObject {
    var isOpen: Bool { get }
    func open(access: MaerSyncAccess,
              onAnnouncement: @escaping @MainActor (MaerSyncAnnouncement) -> Void,
              onClose: @escaping @MainActor (_ established: Bool) -> Void)
    func close()
}

/// The network path of the device, as far as the sync needs it: it says
/// when the path CHANGED (another interface, reachability lost or back).
/// A socket opened on the old path is no proof of anything on the new one.
@MainActor
protocol MaerSyncPathSource: AnyObject {
    /// The path now; nil before the first one arrived.
    var current: MaerSyncPath? { get }
    func onChange(_ handler: @escaping @MainActor (MaerSyncPath) -> Void)
}

// MARK: - The addresses, in one place

/// The addresses of the service. A token goes into none of them.
nonisolated enum MaerSyncPaths {
    static func document(_ base: URL, kind: String, scope: String) -> URL {
        let path = base.appendingPathComponent("v1/doc/\(kind)")
        guard !scope.isEmpty,
              var components = URLComponents(url: path, resolvingAgainstBaseURL: false) else { return path }
        components.setQuery([URLQueryItem(name: "scope", value: scope)])
        return components.url ?? path
    }

    static func listing(_ base: URL, kind: String) -> URL {
        base.appendingPathComponent("v1/docs/\(kind)")
    }

    /// The catalogue of one source (addition katalog-1), with its page and
    /// delta in the query.
    static func catalog(_ base: URL, _ query: MaerSyncCatalogQuery) -> URL {
        let path = base.appendingPathComponent("v1/katalog/\(query.source)")
        guard var components = URLComponents(url: path, resolvingAgainstBaseURL: false) else { return path }
        var items: [URLQueryItem] = []
        if let since = query.since { items.append(URLQueryItem(name: "seit", value: String(since))) }
        if let after = query.after { items.append(URLQueryItem(name: "nach", value: after)) }
        items.append(URLQueryItem(name: "anzahl", value: String(query.count)))
        components.setQuery(items)
        return components.url ?? path
    }

    static func token(_ base: URL) -> URL { base.appendingPathComponent("v1/token") }

    static func health(_ base: URL) -> URL { base.appendingPathComponent("v1/health") }

    /// The service's static public key, so this device can pin it, and the
    /// contract version it speaks. Version 6 answers the old key path with
    /// 404 on purpose, and this app asks no other: there is no second way.
    static func key(_ base: URL) -> URL { base.appendingPathComponent("v2/key") }

    /// The salt of an owner's password, inside a session only.
    static func salt(_ base: URL, owner: String) -> URL {
        let path = base.appendingPathComponent("v1/salt")
        guard var components = URLComponents(url: path, resolvingAgainstBaseURL: false) else { return path }
        components.setQuery([URLQueryItem(name: "owner", value: owner)])
        return components.url ?? path
    }

    /// Where a new password is set, inside a session only.
    static func password(_ base: URL) -> URL { base.appendingPathComponent("v1/password") }

    /// Where a handshake is traded for an encrypted session.
    static func session(_ base: URL) -> URL { base.appendingPathComponent("v1/session") }

    /// Where a hybrid handshake is traded for the same session
    /// (`NoiseNKHFS`, contract addition session-pq-1).
    static func hybridSession(_ base: URL) -> URL { base.appendingPathComponent("v2/session") }

    /// The socket's address: the same host, over wss where the service is
    /// reached over https and over ws otherwise.
    static func changes(_ base: URL) -> URL? {
        guard var components = URLComponents(url: base.appendingPathComponent("v1/changes"),
                                             resolvingAgainstBaseURL: false) else { return nil }
        components.scheme = base.scheme?.lowercased() == "https" ? "wss" : "ws"
        return components.url
    }

    /// A typed address as a base: trimmed, without a trailing slash, http
    /// or https with a host, or nil. A user or password in it is refused
    /// rather than stripped. The service takes a token, and an address
    /// that carries a secret is the one shape that must never be stored.
    /// A path, a query or a fragment is refused too (`hasMoreThanItsRoot`).
    static func normalized(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, !hasMoreThanItsRoot(url) else { return nil }
        return url
    }

    /// The address a sign-out marks and forgets the feed key at: the
    /// stored address as a base, or, for one stored with a path, a query
    /// or a fragment before they were refused, its root (scheme, host and
    /// port), where the feed key lives and the next sign-in signs in. Pure.
    static func signOutBase(_ raw: String) -> URL? {
        if let base = normalized(raw) { return base }
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text), hasMoreThanItsRoot(url),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        // Scheme, host and port only: no path, query, fragment or credentials.
        parts.path = ""
        parts.query = nil
        parts.fragment = nil
        parts.user = nil
        parts.password = nil
        return parts.url.flatMap { normalized($0.absoluteString) }
    }

    /// Whether a stored address reads as signed out for its path, query or
    /// fragment alone: there is one, it does not read as a base, and its
    /// root does. Pure.
    static func readsSignedOutForPath(_ raw: String) -> Bool {
        normalized(raw) == nil && signOutBase(raw) != nil
    }

    /// Whether an address names a path after its host. A path is refused:
    /// the sealed request names its target with the path, and behind a
    /// proxy that strips the path the service meets a target it does not
    /// know, so the sign-in failed later and loudly. Said at the sign-in
    /// instead (`badAddressSentence`).
    private static func hasPath(_ url: URL) -> Bool {
        !url.path.isEmpty && url.path != "/"
    }

    /// Whether an address carries anything after its host and port: a
    /// path, a query or a fragment. A query would ride on every request to
    /// the service and could carry a credential; it and a fragment would
    /// also name the same service twice, so both are refused like a path.
    private static func hasMoreThanItsRoot(_ url: URL) -> Bool {
        hasPath(url) || url.query != nil || url.fragment != nil
    }

    /// The sentence for an address `normalized` refused: its own for an
    /// address that would read without its path, query or fragment, the
    /// general one else.
    static func badAddressSentence(for raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        if let url = URL(string: text), hasMoreThanItsRoot(url), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts.path = ""
            parts.query = nil
            parts.fragment = nil
            if let root = parts.url, normalized(root.absoluteString) != nil {
                return String(localized: "Enter the address of the service without a path, such as https://sync.example.com.")
            }
        }
        return String(localized: "The address is not a web address.")
    }
}

/// The one header every request to the service carries.
nonisolated enum MaerSyncHeaders {
    /// The one header that says who is asking. It goes into the HEAD of a
    /// sealed request, never onto a request in the clear: since version 5
    /// nothing this door sends carries it outside a session.
    static func authorization(_ access: MaerSyncAccess) -> [String: String] {
        ["Authorization": "Bearer \(access.token.reveal())"]
    }
}

/// The one door of the sign-in bodies: a `Secret` among the fields comes
/// out here as its plain string, and nowhere else, at every depth, in
/// fields and in lists. The service reads the proof there, and in the move
/// the password in force. A secret left standing would reach
/// `JSONSerialization` as it is, and that does not throw: it raises an
/// Objective-C exception and the app ends (`MaerSyncBodyTests`).
nonisolated enum MaerSyncBody {
    static func json(_ fields: [String: Any]) throws -> Data {
        try JSONBody.data(plain(fields))
    }

    static func plain(_ value: Any) -> Any {
        switch value {
        case let secret as Secret: return secret.reveal()
        case let fields as [String: Any]: return fields.mapValues(plain)
        case let list as [Any]: return list.map(plain)
        default: return value
        }
    }
}

/// The event a changed service key is: both fingerprints, for the page.
nonisolated struct MaerSyncKeyChange: Equatable, Sendable {
    var held: String
    var offered: String
}

// MARK: - The documents as bytes

/// The stands document: JSON, item id to entry (`[position, updatedAtMs,
/// duration?, form?]`), keys sorted so the same pot gives the same bytes.
nonisolated enum MaerSyncStandsWire {
    static let format = 1

    /// The stands that can travel: every value a finite number. JSON has
    /// no NaN and no infinity, so one such value made every write of the
    /// whole document fail to encode, and the queue waited for good. The
    /// stand stays on this device; the others go out.
    static func sendable(_ stands: [String: [Double]]) -> [String: [Double]] {
        stands.filter { $0.value.allSatisfy(\.isFinite) }
    }

    static func encode(_ stands: [String: [Double]]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(sendable(stands))
    }

    /// Entries with fewer than a position and a moment are not stands and
    /// are dropped, like the blob's half entries. Bytes that are not the
    /// document at all throw: unreadable is not empty.
    ///
    /// Tolerant PER ENTRY, like the playlists and the choices read: a value
    /// of the wrong shape costs ITS key and never the pot. The pot is the
    /// most valuable thing this app carries, and it was the only document
    /// without that property; one entry of the wrong type threw the whole
    /// thing away, and the comment above promised more than the code held
    /// (it covered lists that are too SHORT, not values of the wrong kind).
    static func decode(_ data: Data) throws -> [String: [Double]] {
        try JSONDecoder().decode([String: Entry].self, from: data)
            .compactMapValues(\.stand)
            .filter { $0.value.count >= 2 }
    }

    /// One entry that refuses to throw. A key whose value is not a list of
    /// numbers reads as nothing at all, and the decoder walks on.
    private struct Entry: Decodable {
        let stand: [Double]?

        init(from decoder: Decoder) throws {
            // bearable, because this very swallowing is the purpose: a value of the wrong type costs its key and not the pot
            stand = try? decoder.singleValueContainer().decode([Double].self)
        }
    }
}

/// The claim document: the claim's plist form as JSON, so the wire says
/// exactly what the key-value store says and a field added there travels
/// here without a second definition.
nonisolated enum MaerSyncClaimWire {
    static let format = 1

    static func encode(_ claim: PlaybackClaim) throws -> Data {
        try JSONBody.data(claim.plist, options: [.sortedKeys])
    }

    static func decode(_ data: Data) -> PlaybackClaim? {
        // bearable, because an unreadable claim counts as none: the device's next write replaces it
        PlaybackClaim.from(plist: try? JSONSerialization.jsonObject(with: data))
    }
}

/// The statistics pot of one device: its own Codable form as JSON with
/// sorted keys, so the same pot gives the same bytes. Format 1.
nonisolated enum MaerSyncStatsWire {
    static let format = 1

    static func encode(_ pot: ListeningStatsData) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(pot)
    }

    static func decode(_ data: Data) -> ListeningStatsData? {
        // bearable, because an unreadable foreign pot counts as none; the device's next write replaces it
        try? JSONDecoder().decode(ListeningStatsData.self, from: data)
    }

    /// The same where a pot of another device arrives: one that does not
    /// read says so, because its seconds are missing from the sum.
    @discardableResult
    static func arrived(_ data: Data, of deviceId: String, over carrier: String) -> ListeningStatsData? {
        do {
            return try JSONDecoder().decode(ListeningStatsData.self, from: data)
        } catch {
            Logger.library.error("STATS pot not readable device=\(PodcastIdentity.stableHash(deviceId), privacy: .public) carrier=\(carrier, privacy: .public) bytes=\(data.count) reason=\(FailureReason.of(error), privacy: .public)")
            return nil
        }
    }
}

/// What a listing answers with.
nonisolated private struct MaerSyncListing: Decodable {
    struct Entry: Decodable {
        var scope: String
        var version: String
        var format: Int
    }
    var documents: [Entry]
}

// MARK: - What an answer means

/// One answer of the service, reduced to what the translation reads: the
/// status, the few headers the contract names, and the body. Built from a
/// response by the door, and by hand in a witness.
nonisolated struct MaerSyncReply: Sendable {
    var status: Int
    var etag: String?
    var format: String?
    var session: String?
    /// `X-Maer-Contract`, on `/v2/key`: the contract version the service speaks.
    var contract: String?
    /// `X-Maer-Refusal`, on a 401: why the token no longer counts.
    var refusal: String?
    /// `Retry-After`, on a 429: seconds until the next attempt is taken.
    var retryAfter: String?
    /// `WWW-Authenticate`, on a 401: the scheme the answer asks for.
    var authenticate: String?
    var body: Data

    init(status: Int, etag: String? = nil, format: String? = nil, session: String? = nil,
         contract: String? = nil, refusal: String? = nil, retryAfter: String? = nil,
         authenticate: String? = nil, body: Data = Data()) {
        self.status = status
        self.etag = etag
        self.format = format
        self.session = session
        self.contract = contract
        self.refusal = refusal
        self.retryAfter = retryAfter
        self.authenticate = authenticate
        self.body = body
    }

    init(_ response: HTTPURLResponse, body: Data) {
        self.init(status: response.statusCode,
                  etag: response.value(forHTTPHeaderField: "ETag"),
                  format: response.value(forHTTPHeaderField: "X-Maer-Format"),
                  session: response.value(forHTTPHeaderField: "X-Maer-Session"),
                  contract: response.value(forHTTPHeaderField: "X-Maer-Contract"),
                  refusal: response.value(forHTTPHeaderField: "X-Maer-Refusal"),
                  retryAfter: response.value(forHTTPHeaderField: "Retry-After"),
                  authenticate: response.value(forHTTPHeaderField: "WWW-Authenticate"),
                  body: body)
    }

    /// An inner reply out of the sealed frame, whose header names arrive
    /// in lower case.
    init(status: Int, lowercasedHeaders headers: [String: String], body: Data) {
        self.init(status: status, etag: headers["etag"], format: headers["x-maer-format"],
                  refusal: headers["x-maer-refusal"], retryAfter: headers["retry-after"], body: body)
    }
}

/// The key a service offers, with the contract version it says it speaks.
nonisolated struct MaerSyncServiceKey: Equatable, Sendable {
    let key: Data
    let fingerprint: String
    /// nil when the service sent no `X-Maer-Contract`.
    let contract: Int?
}

/// What `/v1/salt` says about an owner (contract version 6).
nonisolated struct MaerSyncSalt: Equatable, Sendable {
    enum Form: String, Sendable { case proof, secret }
    let salt: Data
    let rounds: Int
    /// `secret`: the service knows this account's password (not moved yet,
    /// or set by the operator). Such an account never signs in; it changes
    /// its password.
    let form: Form
}

/// Who asks for a password change: the proof of the password in force, or
/// for an account in form `secret`, that password itself (the move).
nonisolated enum MaerSyncCurrent: Equatable, Sendable {
    case proof(Secret)
    case secret(Secret)
}

/// The new password as it travels: only its proof, and how it was made.
nonisolated struct MaerSyncNewPassword: Equatable, Sendable {
    let proof: Secret
    let salt: Data
    let rounds: Int
}

/// The translation of a status line into an outcome, one per way, pure.
///
/// **This is the place where a number becomes a result, and it is the only
/// one.** The door fetches bytes and calls in here; a fence holds that the
/// door itself compares no status. Pure, so every line of the contract can
/// be driven at its edge without a service, including the two that carry
/// the most: **412 is never `written`** (a carrier empties its queue on
/// `written`, so a refused write translated as written would throw away
/// the very positions it was sending and report success), and **404 is not
/// an error but "not there yet"**, which is every device's first round.
nonisolated enum MaerSyncAnswer {
    /// The catalogue of the service (addition katalog-1): a page, 304
    /// unchanged, 404 this service carries no catalogue, 410 the delta is
    /// older than the service answers, 400 refused, 503 and every other 5xx
    /// busy with its `Retry-After`. 401 and 426 go as with a document.
    static func catalog(_ reply: MaerSyncReply) throws -> MaerSyncCatalogAnswer {
        switch reply.status {
        case 200: return .page(try MaerSyncCatalogPage.read(reply.body, etag: reply.etag))
        case 304: return .unchanged
        case 404: return .absent
        case 410: return .gone
        case 401: throw refusedToken(reply)
        case 426: throw MaerSyncFailure.serviceIsOlder
        case 500...599: return .busy(retryAfter: reply.retryAfter.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) })
        default: return .refused(reply.status)
        }
    }

    static func document(_ reply: MaerSyncReply) throws -> MaerSyncDocument? {
        switch reply.status {
        case 200:
            guard let etag = reply.etag, let format = reply.format.flatMap({ Int($0) })
            else { throw MaerSyncFailure.unreadable }
            return MaerSyncDocument(body: reply.body, format: format, etag: etag)
        case 404: return nil
        case 401: throw refusedToken(reply)
        case 426: throw MaerSyncFailure.serviceIsOlder
        default: throw MaerSyncFailure.status(reply.status)
        }
    }

    static func written(_ reply: MaerSyncReply) throws -> MaerSyncWriteOutcome {
        switch reply.status {
        case 200:
            guard let etag = reply.etag else { throw MaerSyncFailure.unreadable }
            return .written(etag: etag)
        case 412: return .stale(current: reply.etag)
        case 409: return .refused(reason: reason(in: reply.body))
        case 401: throw refusedToken(reply)
        case 426: throw MaerSyncFailure.serviceIsOlder
        default: throw MaerSyncFailure.status(reply.status)
        }
    }

    static func listing(_ reply: MaerSyncReply) throws -> [MaerSyncListed] {
        switch reply.status {
        case 200:
            // bearable, because an unreadable body is thrown as unreadable right below; the reason travels on as an error
            guard let listing = try? JSONDecoder().decode(MaerSyncListing.self, from: reply.body) else {
                throw MaerSyncFailure.unreadable
            }
            return listing.documents.map { MaerSyncListed(scope: $0.scope, etag: $0.version, format: $0.format) }
        case 401: throw refusedToken(reply)
        case 426: throw MaerSyncFailure.serviceIsOlder
        default: throw MaerSyncFailure.status(reply.status)
        }
    }

    static func token(_ reply: MaerSyncReply) throws -> String {
        switch reply.status {
        case 200:
            // bearable, because an unreadable body is thrown as unreadable right below; the reason travels on as an error
            guard let object = try? JSONSerialization.jsonObject(with: reply.body) as? [String: Any],
                  let token = object["token"] as? String, !token.isEmpty else { throw MaerSyncFailure.unreadable }
            return token
        case 401: throw refusedToken(reply)
        case 428: throw MaerSyncFailure.operatorSetPassword
        case 429: throw MaerSyncFailure.tooManyAttempts(retryAfter: reply.retryAfter.flatMap { Int($0) })
        default: throw MaerSyncFailure.status(reply.status)
        }
    }

    /// A 401 says why when the service says why: a token withdrawn by a
    /// password change is not a token that was never good.
    static func refusedToken(_ reply: MaerSyncReply) -> MaerSyncFailure {
        reply.refusal == "password-changed" ? .passwordChanged : .unauthorized
    }

    /// `/v1/salt`: the salt, the stretching, and the form. A kdf this app
    /// does not know is unreadable; the rounds are judged by the derivation.
    static func salt(_ reply: MaerSyncReply) throws -> MaerSyncSalt {
        switch reply.status {
        case 200:
            // bearable, because an unreadable body is thrown as unreadable right below; the reason travels on as an error
            guard let object = try? JSONSerialization.jsonObject(with: reply.body) as? [String: Any],
                  let encoded = object["salt"] as? String, let salt = Data(base64Encoded: encoded),
                  object["kdf"] as? String == "pbkdf2-hmac-sha256",
                  let rounds = object["rounds"] as? Int,
                  let form = (object["form"] as? String).flatMap(MaerSyncSalt.Form.init(rawValue:))
            else { throw MaerSyncFailure.unreadable }
            return MaerSyncSalt(salt: salt, rounds: rounds, form: form)
        default: throw MaerSyncFailure.status(reply.status)
        }
    }

    /// `/v1/password`: a token for this device, or why not. A wrong
    /// `current` is 401, a `new` the service cannot read is 400.
    static func password(_ reply: MaerSyncReply) throws -> String {
        try token(reply)
    }

    /// The sentence the service sends with the one 503 that is its own.
    /// A 503 without it is somebody else's (a proxy under load, a proxy in
    /// maintenance) and stays a number, as it does on every other way.
    static let noKeySentence = "this service has no static key"

    /// The fingerprint is COMPUTED from the key's bytes; the field the
    /// service sends is read only as a cross check. A label that does not
    /// match the bytes is not "a different key", it is an answer that does
    /// not hold together, so it is unreadable.
    static func serviceKey(_ reply: MaerSyncReply) throws -> MaerSyncServiceKey {
        switch reply.status {
        case 200:
            // bearable, because an unreadable body is thrown as unreadable right below; the reason travels on as an error
            guard let object = try? JSONSerialization.jsonObject(with: reply.body) as? [String: Any],
                  let encoded = object["key"] as? String,
                  let raw = Data(base64Encoded: encoded),
                  let computed = ServiceKeyFingerprint.written(for: raw),
                  let printed = object["fingerprint"] as? String, printed == computed
            else { throw MaerSyncFailure.unreadable }
            return MaerSyncServiceKey(key: raw, fingerprint: computed, contract: reply.contract.flatMap { Int($0) })
        // An older service answers 426 here, or 401 with its own mark
        // (`isOlderServiceRefusal`); any other 401 is something in front of
        // it and stays a status. No service answers 404 on the key path, so
        // a 404 is an address without the service and stays a status too.
        case 426: throw MaerSyncFailure.serviceIsOlder
        case 401 where isOlderServiceRefusal(reply): throw MaerSyncFailure.serviceIsOlder
        case 503 where reason(in: reply.body) == noKeySentence: throw MaerSyncFailure.serviceHasNoKey
        default: throw MaerSyncFailure.status(reply.status)
        }
    }

    static func session(_ reply: MaerSyncReply) throws -> (reply: Data, session: String) {
        switch reply.status {
        case 200:
            guard let name = reply.session, !name.isEmpty else { throw MaerSyncFailure.unreadable }
            return (reply.body, name)
        // No service answers 404 at the handshake: it stays a status.
        case 503 where reason(in: reply.body) == noKeySentence: throw MaerSyncFailure.serviceHasNoKey
        default: throw MaerSyncFailure.status(reply.status)
        }
    }

    /// The answer at the hybrid path: the reply and the session's name, or
    /// a service that does not carry the addition.
    enum HybridSession: Equatable {
        case opened(reply: Data, session: String)
        case absent
    }

    /// 404 means the service does not carry the addition, and so do 401 and
    /// 426: a service older than the path answers every way it does not know
    /// with one of them. They say nothing about an access, because this
    /// request carries none. Every other refusal is the handshake's and is
    /// said like one at `/v1`.
    static func hybridSession(_ reply: MaerSyncReply) throws -> HybridSession {
        if [404, 401, 426].contains(reply.status) { return .absent }
        let (body, name) = try session(reply)
        return .opened(reply: body, session: name)
    }

    /// The OUTER answer to a sealed request: the sealed reply, or what the
    /// session said. The inner statuses are inside the bytes and are
    /// translated by the way that asked, once the tunnel has opened them.
    static func tunnel(_ reply: MaerSyncReply) throws -> Data {
        switch reply.status {
        case 200: return reply.body
        case 410: throw MaerSyncFailure.sessionEnded
        case 400: throw MaerSyncFailure.unreadable
        // An older service answers 426; no service answers 404 here, so a
        // 404 stays a status, which the rows of the session count.
        case 426: throw MaerSyncFailure.serviceIsOlder
        case 503 where reason(in: reply.body) == noKeySentence: throw MaerSyncFailure.serviceHasNoKey
        default: throw MaerSyncFailure.status(reply.status)
        }
    }

    /// The 401 an older service gives on the key path, which the app asks
    /// without a token: the Bearer scheme and a JSON body with a reason
    /// (measured on v0.1 and v0.2). Bearer alone is not enough, an OAuth
    /// proxy sends it too; the JSON reason is the service's own mark. A
    /// login in front of the service (Basic, an HTML page) is not this.
    static func isOlderServiceRefusal(_ reply: MaerSyncReply) -> Bool {
        guard reply.status == 401,
              let scheme = reply.authenticate?.split(separator: " ").first,
              scheme.lowercased() == "bearer",
              // bearable, because a body that does not read as JSON is not the service's mark, so it stays a status
              let object = (try? JSONSerialization.jsonObject(with: reply.body)) as? [String: Any]
        else { return false }
        return object["reason"] is String
    }

    /// The gate's sentence out of a refusal, or the bare word when the
    /// body carried none.
    private static func reason(in data: Data) -> String {
        // bearable, because a body without a sentence only makes the log line poorer; the status code carries the decision
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["reason"] as? String ?? "refused"
    }
}

// MARK: - The service over the HTTP door

/// The service over the HTTP door, and since version 5 every way of it
/// goes THROUGH THE TUNNEL: the request is built as a frame (method, target,
/// headers with the token, body), sealed in the session for that service,
/// and the sealed reply goes through `MaerSyncAnswer`, so a compare-and-set
/// answer (412, 409) comes back as an outcome rather than an error, because
/// the caller decides what to do with it. Nothing here reads a status, and
/// nothing here puts a token on a request in the clear. The one way that
/// stays outside is the health route, a question about reach.
nonisolated final class MaerSyncHTTP: MaerSyncTransport, MaerSyncCatalogReading, Sendable {
    private let tunnels: MaerSyncTunnels
    private let wire: MaerSyncWire

    init(tunnels: MaerSyncTunnels = MaerSyncTunnels(),
         wire: @escaping MaerSyncWire = MaerSyncWires.guarded) {
        self.tunnels = tunnels
        self.wire = wire
    }

    private func inside(_ access: MaerSyncAccess, _ method: String, _ url: URL,
                        headers: [String: String] = [:], body: Data = Data()) async throws -> MaerSyncReply {
        try await tunnels.tunnel(for: access.baseURL)
            .exchange(method: method, target: MaerSyncFrame.target(of: url),
                      headers: headers.merging(MaerSyncHeaders.authorization(access)) { _, mine in mine },
                      body: body)
    }

    func fetch(kind: String, scope: String, access: MaerSyncAccess) async throws -> MaerSyncDocument? {
        try MaerSyncAnswer.document(
            try await inside(access, "GET", MaerSyncPaths.document(access.baseURL, kind: kind, scope: scope)))
    }

    func write(kind: String, scope: String, body: Data, format: Int, ifMatch: String?,
               declaredShrink: Bool, access: MaerSyncAccess) async throws -> MaerSyncWriteOutcome {
        var headers = ["Content-Type": "application/octet-stream", "X-Maer-Format": String(format)]
        if let ifMatch { headers["If-Match"] = ifMatch }
        if declaredShrink { headers["X-Maer-Declared-Shrink"] = "1" }
        return try MaerSyncAnswer.written(
            try await inside(access, "PUT", MaerSyncPaths.document(access.baseURL, kind: kind, scope: scope),
                             headers: headers, body: body))
    }

    func list(kind: String, access: MaerSyncAccess) async throws -> [MaerSyncListed] {
        try MaerSyncAnswer.listing(
            try await inside(access, "GET", MaerSyncPaths.listing(access.baseURL, kind: kind)))
    }

    /// One page of the catalogue; the tag goes back only with its own address.
    func catalog(_ query: MaerSyncCatalogQuery, access: MaerSyncAccess) async throws -> MaerSyncCatalogAnswer {
        try MaerSyncAnswer.catalog(
            try await inside(access, "GET", MaerSyncPaths.catalog(access.baseURL, query),
                             headers: query.ifNoneMatch.map { ["If-None-Match": $0] } ?? [:]))
    }

    /// The three sign-in ways go through the tunnel and carry no token:
    /// they are what a token comes from. Only a proof travels on the first,
    /// only a salt question on the second; the third carries a password
    /// itself only as `current.secret`, the move of an account the service
    /// reported in form `secret`.
    private func signInWay(_ method: String, _ url: URL, at baseURL: URL, body: Data = Data()) async throws -> MaerSyncReply {
        try await tunnels.tunnel(for: baseURL)
            .exchange(method: method, target: MaerSyncFrame.target(of: url),
                      headers: body.isEmpty ? [:] : ["Content-Type": "application/json"], body: body)
    }

    func token(owner: String, proof: Secret, device: String, at baseURL: URL) async throws -> Secret {
        let body = try MaerSyncBody.json(["owner": owner, "proof": proof, "device": device])
        return Secret(try MaerSyncAnswer.token(try await signInWay("POST", MaerSyncPaths.token(baseURL), at: baseURL, body: body)))
    }

    func salt(owner: String, at baseURL: URL) async throws -> MaerSyncSalt {
        try MaerSyncAnswer.salt(try await signInWay("GET", MaerSyncPaths.salt(baseURL, owner: owner), at: baseURL))
    }

    func changePassword(owner: String, device: String, current: MaerSyncCurrent,
                        new: MaerSyncNewPassword, at baseURL: URL) async throws -> Secret {
        let currentField: [String: Any]
        switch current {
        case .proof(let proof): currentField = ["proof": proof]
        case .secret(let password): currentField = ["secret": password]
        }
        let body = try MaerSyncBody.json([
            "owner": owner, "device": device, "current": currentField,
            "new": ["proof": new.proof, "salt": new.salt.base64EncodedString(),
                    "kdf": "pbkdf2-hmac-sha256", "rounds": new.rounds] as [String: Any],
        ] as [String: Any])
        return Secret(try MaerSyncAnswer.password(try await signInWay("POST", MaerSyncPaths.password(baseURL), at: baseURL, body: body)))
    }

    /// The service's static public key and its written fingerprint, in the
    /// clear, because it is what the session is made from.
    ///
    /// **No token, and it could not sensibly carry one:** this is the first
    /// thing a device asks for, before it can speak to anything privately.
    ///
    /// **This is the trust on first use channel, and the danger is named
    /// rather than hidden.** Over a plain connection whoever sits in the
    /// middle can answer with their own key. That is the chosen migration:
    /// trust the first time, hold on afterwards, and the holding is what
    /// turns a later swap into an event instead of a silence.
    func serviceKey(at baseURL: URL) async throws -> MaerSyncServiceKey {
        let (data, response) = try await wire(URLRequest(url: MaerSyncPaths.key(baseURL)))
        guard let response else { throw MaerSyncFailure.unreadable }
        return try MaerSyncAnswer.serviceKey(MaerSyncReply(response, body: data))
    }

    /// The one way that hands the number itself on: the health route is a
    /// question about reach, and its caller turns the number into a
    /// sentence with a rule of its own. In the clear, because it carries
    /// nothing and is asked before there is a session.
    func health(at baseURL: URL) async throws -> Int? {
        let (_, response) = try await wire(URLRequest(url: MaerSyncPaths.health(baseURL)))
        return response?.statusCode
    }
}

// MARK: - The changes socket

/// The changes socket over the door's socket session, inside a session of
/// its own. The receive loop runs until the task fails or is cancelled;
/// either way `onClose` says so once and the announcer is closed until the
/// next `open`.
///
/// **Its own session, not the request tunnel's:** a stream of announcements
/// interleaved with the replies of a request session would race its
/// counter. The upgrade carries the session's name instead of the token,
/// because the upgrade is the one thing on this path that is not sealed;
/// the FIRST frame this device sends is a sealed request head carrying the
/// token, and every announcement afterwards arrives as sealed bytes.
@MainActor
final class MaerSyncSocket: MaerSyncAnnouncer {
    private var task: URLSessionWebSocketTask?
    private var loop: Task<Void, Never>?
    private(set) var isOpen = false
    private let wire: MaerSyncWire

    init(wire: @escaping MaerSyncWire = MaerSyncWires.guarded) {
        self.wire = wire
    }

    func open(access: MaerSyncAccess,
              onAnnouncement: @escaping @MainActor (MaerSyncAnnouncement) -> Void,
              onClose: @escaping @MainActor (_ established: Bool) -> Void) {
        close()
        guard let url = MaerSyncPaths.changes(access.baseURL) else { return }
        isOpen = true
        let generation = UUID()
        openedAs = generation
        let wire = self.wire
        loop = Task { [weak self] in
            var established = false
            do {
                let line = try await MaerSyncTunnel.handshake(at: access.baseURL, wire: wire)
                var request = URLRequest(url: url)
                request.setValue(line.name, forHTTPHeaderField: "X-Maer-Session")
                let socket = try HTTP.webSocket(for: request, redirects: .sameOrigin(as: request.url))
                guard let self, self.openedAs == generation else { socket.cancel(); return }
                self.task = socket
                socket.resume()
                let first = try MaerSyncFrame.pack(
                    head: MaerSyncFrame.requestHead(method: "GET", target: MaerSyncFrame.target(of: url),
                                                    headers: MaerSyncHeaders.authorization(access)),
                    body: Data())
                try await socket.send(.data(try await line.seal(first)))
                established = true
                while !Task.isCancelled {
                    let message = try await socket.receive()
                    guard case .data(let sealed) = message else { continue }
                    // bearable, because a notice that does not come through is only a missed speedup; the next occasion catches up
                    guard let opened = try? await line.unseal(sealed),
                          let announcement = Self.announcement(in: .data(opened)) else { continue }
                    onAnnouncement(announcement)
                }
            } catch {
                Logger.library.notice("MAERSYNC socket ended reason=\(MaerSyncFailure.reason(of: error), privacy: .public) cause=\(MaerSyncLiveness.Cause.closed.rawValue, privacy: .public) established=\(established)")
            }
            guard let self, self.openedAs == generation else { return }
            self.isOpen = false
            self.task = nil
            self.loop = nil
            onClose(established)
        }
    }

    /// Which `open` the running loop belongs to, so a loop that lost its
    /// place to a newer `open` does not close the newer one's socket.
    private var openedAs: UUID?

    /// A close on purpose ends the loop without a word: the loop belongs
    /// to no opening any more, so it does not report its end, which counted
    /// as a failed opening during the handshake and reset the backoff after.
    func close() {
        openedAs = nil
        loop?.cancel()
        loop = nil
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        isOpen = false
    }

    /// The announcement in a frame, or nil for a frame that is not one.
    nonisolated static func announcement(in message: URLSessionWebSocketTask.Message) -> MaerSyncAnnouncement? {
        let data: Data
        switch message {
        case .string(let text): data = Data(text.utf8)
        case .data(let bytes): data = bytes
        @unknown default: return nil
        }
        // bearable, because an unreadable notice is only a missed speedup; the next occasion catches up
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let kind = object["kind"] as? String,
              let version = object["version"] as? String else { return nil }
        return MaerSyncAnnouncement(kind: kind, scope: object["scope"] as? String ?? "", version: version)
    }
}

/// Every way to the service follows a redirect only to its own origin: an
/// answer from another host would be taken for the address the person
/// typed (its key held for it, its token sent there).
nonisolated enum MaerSyncWires {
    static let guarded: MaerSyncWire = { try await HTTP.data(for: $0, retry: false, redirects: .sameOrigin(as: $0.url)) }
}
