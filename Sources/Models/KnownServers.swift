// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The register of addresses that DEMONSTRABLY worked.
///
/// Password managers deliver user and password. The part a self-hoster
/// mistypes is the ADDRESS, and every form only ever knew its own last one.
/// This is the cross-service memory: whoever runs `music.maer.fm`
/// should not have to reassemble the next subdomain by hand.
///
/// **Never credentials.** Only the address, its service type and the date it
/// last worked. Credentials stay in the keychain; hostnames are private, so
/// nothing here is ever logged.
///
/// **Never deleted automatically** (an outage is not a reason
/// to delete anything). An entry leaves only by hand.
///
/// **The same server** is one question with one answer,
/// `ABSServerScope.identity`: finding an entry again and offering it ask
/// there. An entry keeps the spelling it was stored in, because its id
/// (`service|url`) travels as a tombstone: a move to the name would leave a
/// hand-made removal on another device without an entry to remove, and an
/// older build would bring the old spelling back as a second one.
///
/// Hook: this is deliberately a plain, codable value list. When the
/// iCloud config travel arrives (after the ID flip), it only has to
/// transport this array. No reshaping.
nonisolated struct KnownServer: Codable, Equatable, Identifiable, Sendable {
    /// `maerSync`: the sync service's address, so a second
    /// device is offered it under its field. An older build reads the
    /// travelling entry as an unknown service and leaves it unstamped until
    /// it updates; the entries travel one by one, never as one list.
    enum Service: String, Codable, Sendable, CaseIterable {
        case audiobookshelf, subsonic, jellyfin, gpodder, pinchflat, maerSync
    }

    let url: String
    let service: Service
    /// Epoch seconds of the last SUCCESSFUL connection.
    var lastSuccessAt: Double

    var id: String { "\(service.rawValue)|\(url)" }
}

nonisolated enum KnownServers {
    static let storeKey = "knownServers"
    /// Posted after every write, so the iCloud travel of the register
    /// notes the change without this store knowing the cloud.
    static let didChange = Notification.Name("KnownServersDidChange")

    /// Read ENTRY BY ENTRY: one entry a build cannot read (a service a
    /// later build added) costs that entry, never the list. A whole-list
    /// decode read such a list as empty, and the next success wrote the
    /// empty list back with one entry.
    static func all(defaults: UserDefaults = AppStorageKeys.store) -> [KnownServer] {
        entries(defaults: defaults).compactMap(\.known)
    }

    /// One stored entry: readable, or kept as it was for the build that can.
    private struct Stored: Decodable {
        let known: KnownServer?
        let raw: Any?

        init(from decoder: Decoder) throws {
            known = try? KnownServer(from: decoder)
            raw = nil
        }

        init(known: KnownServer?, raw: Any?) {
            self.known = known
            self.raw = raw
        }
    }

    private static func entries(defaults: UserDefaults) -> [Stored] {
        guard let data = defaults.data(forKey: storeKey),
              let decoded = try? JSONDecoder().decode([Stored].self, from: data) else { return [] }
        guard decoded.contains(where: { $0.known == nil }),
              let raws = (try? JSONSerialization.jsonObject(with: data)) as? [Any],
              raws.count == decoded.count else { return decoded }
        return zip(decoded, raws).map { Stored(known: $0.known, raw: $0.known == nil ? $1 : nil) }
    }

    /// Register an address. ONLY on a successful connection. Re-registering
    /// the same server, also under another spelling, refreshes the date
    /// instead of creating a duplicate. A date that is no finite number (the
    /// cloud hands its date in unchecked) is not taken: the encoder refuses
    /// it, and the whole list would not be written.
    static func remember(_ url: String, service: KnownServer.Service,
                         now: Double = Date().timeIntervalSince1970,
                         defaults: UserDefaults = AppStorageKeys.store) {
        let trimmed = normalized(url)
        guard !trimmed.isEmpty else { return }
        guard now.isFinite else {
            Logger.library.error("KNOWN servers: a date that is no finite number not taken")
            return
        }
        var list = all(defaults: defaults)
        if let index = list.firstIndex(where: { sameServer($0.url, trimmed) && $0.service == service }) {
            list[index].lastSuccessAt = now
        } else {
            list.append(KnownServer(url: trimmed, service: service, lastSuccessAt: now))
        }
        write(list, defaults: defaults)
    }

    /// By hand only (long-press on a suggestion). The removed id travels
    /// in the notification: a tombstone in the cloud comes only from this
    /// gesture, never from an entry that is merely absent here.
    static func forget(_ entry: KnownServer, defaults: UserDefaults = AppStorageKeys.store) {
        write(all(defaults: defaults).filter { $0.id != entry.id }, defaults: defaults,
              removed: entry.id)
    }

    /// Suggestions for a form: OWN service type first (most likely), the rest
    /// below. The value of a foreign entry is its domain family. Newest
    /// success first within each group, one per server and service: two
    /// spellings stored before the one name are one suggestion, the newer.
    /// The sync service and the media servers never stand under each other:
    /// a sync service serves no media, and a media server keeps no sync.
    static func suggestions(for service: KnownServer.Service,
                            defaults: UserDefaults = AppStorageKeys.store) -> [KnownServer] {
        var seen: Set<String> = []
        let list = all(defaults: defaults).sorted { $0.lastSuccessAt > $1.lastSuccessAt }
            .filter { seen.insert("\($0.service.rawValue)|\(ABSServerScope.identity(of: $0.url))").inserted }
        return list.filter { $0.service == service }
            + list.filter { $0.service != service && sameKind($0.service, service) }
    }

    /// The hosts in the register, lowercased.
    static func hosts(defaults: UserDefaults? = nil) -> Set<String> {
        Set(all(defaults: defaults ?? AppStorageKeys.store).compactMap { host(of: $0.url) })
    }

    /// The hosts of the person's own servers, lowercased: the one answer to
    /// "is this host one the person entered". The register and the sources
    /// set up now together, so a server whose suggestion was removed, here
    /// or on another device, stays own while it is set up. `configured` is
    /// a witness's list in place of the sources'.
    static func ownHosts(defaults: UserDefaults? = nil, configured: [String]? = nil) -> Set<String> {
        let addresses = configured ?? configuredAddresses().map(\.url)
        return hosts(defaults: defaults).union(addresses.compactMap(host(of:)))
    }

    /// The addresses of the sources set up now. The Mär sync service is not
    /// among them: its requests go over the `api` lane, which is never raised.
    static func configuredAddresses() -> [(url: String, service: KnownServer.Service)] {
        [
            (AppStorageKeys.string(AppStorageKeys.absSignedInServer) ?? "", .audiobookshelf),
            (AppStorageKeys.subsonicServerURLValue, .subsonic),
            (AppStorageKeys.jellyfinServerURLValue, .jellyfin),
            (AppStorageKeys.gpodderServerURLValue, .gpodder),
            (AppStorageKeys.string(AppStorageKeys.pinchflatServerURL) ?? "", .pinchflat),
        ].filter { !$0.url.isEmpty }
    }

    /// The host of a stored address. An entry is kept as it was typed, so
    /// one without a scheme (`100.64.0.7:13378`, `nas.local:4533`) names its
    /// host too.
    static func host(of raw: String) -> String? {
        let text = normalized(raw)
        if let host = URL(string: text)?.host(), !host.isEmpty { return host.lowercased() }
        guard let host = URL(string: "http://" + text)?.host(), !host.isEmpty else { return nil }
        return host.lowercased()
    }

    /// Whether two stored addresses name the same server, by its one name.
    static func sameServer(_ a: String, _ b: String) -> Bool {
        ABSServerScope.identity(of: a) == ABSServerScope.identity(of: b)
    }

    /// Whether two services are offered under each other: media servers among
    /// themselves, the sync service only under its own field.
    static func sameKind(_ a: KnownServer.Service, _ b: KnownServer.Service) -> Bool {
        (a == .maerSync) == (b == .maerSync)
    }

    /// One-off backfill: the addresses currently configured across the
    /// services move into the register, so the memory is not empty on the
    /// first launch after the update.
    static func backfill(_ existing: [(url: String, service: KnownServer.Service)],
                         now: Double = Date().timeIntervalSince1970,
                         defaults: UserDefaults = AppStorageKeys.store) {
        stripSignIns(defaults: defaults)
        guard defaults.object(forKey: storeKey) == nil else { return }
        var list: [KnownServer] = []
        for entry in existing {
            let url = normalized(entry.url)
            guard !url.isEmpty, !list.contains(where: { sameServer($0.url, url) && $0.service == entry.service })
            else { continue }
            list.append(KnownServer(url: url, service: entry.service, lastSuccessAt: now))
        }
        write(list, defaults: defaults)
    }

    /// An entry an earlier build stored with a login in its address stands
    /// under the bare address, with its date. The old id goes without a
    /// removal: it holds the login, and a tombstone would keep it in the
    /// cloud (`UserChoiceCatalog.carriesLogin`). The register only remembers
    /// addresses: the source itself holds the login.
    static func stripSignIns(defaults: UserDefaults = AppStorageKeys.store) {
        for entry in all(defaults: defaults) {
            let bare = normalized(entry.url)
            guard bare != entry.url, withoutSignIn(entry.url) != entry.url else { continue }
            write(all(defaults: defaults).filter { $0.id != entry.id }, defaults: defaults)
            let known = all(defaults: defaults).first { sameServer($0.url, bare) && $0.service == entry.service }
            remember(bare, service: entry.service, now: max(entry.lastSuccessAt, known?.lastSuccessAt ?? 0), defaults: defaults)
            Logger.library.notice("KNOWN servers: a login taken out of an address service=\(entry.service.rawValue, privacy: .public)")
        }
    }

    /// Trimmed, without trailing slashes, and WITHOUT a user or password
    /// in the address: `https://name:secret@host` is a real self-hoster
    /// form, and the register travels between devices. It remembers the
    /// host, never the secret.
    static func normalized(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        return withoutSignIn(text)
    }

    /// An address without a user or password in it, everything else as it
    /// was written. One without a scheme reads its name as the scheme, so
    /// it is read with one and given back without. Cut in the text, up to
    /// the last `@` before the path: a `#` or `?` in the password ends the
    /// host for a parser, which then finds no login. Without a `:` before
    /// that `@` no password stands there, and the host ends at a `?` or `#`
    /// as it does at a `/`: `https://host?mail=a@b` has no login. A port
    /// before a query reads like a name with a password; there the login
    /// goes, for one kept by mistake would travel. A text that is no
    /// address (a `/` in the password) loses all before its last `@`.
    static func withoutSignIn(_ text: String) -> String {
        guard text.contains("@") else { return text }
        let scheme = text.contains("://") ? "" : "https://"
        let full = scheme + text
        guard let start = full.range(of: "://")?.upperBound else { return text }
        let beforePath = full[start...].prefix { $0 != "/" }
        var inHost = beforePath.lastIndex(of: "@")
        if let at = inHost, !beforePath[..<at].contains(":") {
            inHost = beforePath.prefix { $0 != "?" && $0 != "#" }.lastIndex(of: "@")
        }
        guard let at = inHost ?? (URLComponents(string: full) == nil ? full.lastIndex(of: "@") : nil) else { return text }
        return String((full[..<start] + full[full.index(after: at)...]).dropFirst(scheme.count))
    }

    /// A list that does not decode even entry by entry (no list at all)
    /// reads as none and is set aside before the write.
    private static func write(_ list: [KnownServer], defaults: UserDefaults, removed: String? = nil) {
        CorruptStore.setAsideUnreadable([Stored].self, defaultsKey: storeKey, defaults: defaults,
                                        label: "KNOWN servers")
        // bearable, because text and a finite date always encode (`remember`
        // takes no other), and a failure says so in its line.
        guard var data = try? JSONEncoder().encode(list) else {
            Logger.library.error("KNOWN servers not written: the list did not encode (count=\(list.count))")
            return
        }
        // Entries this build cannot read go back as they were.
        let unreadable = entries(defaults: defaults).compactMap(\.raw)
        if !unreadable.isEmpty,
           let written = (try? JSONSerialization.jsonObject(with: data)) as? [Any],
           let merged = try? JSONBody.data(written + unreadable) {
            data = merged
        }
        defaults.set(data, forKey: storeKey)
        var info: [String: Any] = ["defaults": defaults]
        if let removed { info["removed"] = removed }
        NotificationCenter.default.post(name: didChange, object: nil, userInfo: info)
    }
}
