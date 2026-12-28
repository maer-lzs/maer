// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Free-catalog models + pure mappers. LibriVox (public-domain
/// audiobooks, keyless), archive.org (popularity + streams, keyless) and
/// Jamendo (CC music, client_id via build injection or user key).
/// Id namespaces: `lv:<bookId>` (LibriVox book) · `lva:<identifier>`
/// (archive.org item) · `jam:<trackId>` (Jamendo track) · `mso:<pageId>`
/// (Musopen recording on Wikimedia Commons, `MusopenCatalog`).

// MARK: - LibriVox wire

nonisolated struct LibriVoxBook: Decodable, Sendable {
    struct Author: Decodable, Sendable {
        let first_name: String?
        let last_name: String?
    }
    struct Section: Decodable, Sendable {
        let title: String?
        let listen_url: String?
        let playtime: String?
    }
    let id: String
    let title: String?
    let language: String?
    let totaltimesecs: Int?
    let url_iarchive: String?
    let url_librivox: String?
    let url_rss: String?
    let authors: [Author]?
    let sections: [Section]?
    /// The API DOES deliver genres (objects with `name`).
    /// This type silently dropped them at decode time, which left the whole
    /// genre axis dead: the provider had nothing to pass on, the shelf row
    /// never rendered. Epoch entries ("Published 1800 -1900") stay in. The
    /// axis filters them itself.
    struct Genre: Decodable, Sendable { let name: String? }
    let genres: [Genre]?
}

nonisolated struct LibriVoxFeed: Decodable, Sendable {
    let books: [LibriVoxBook]?
}

// MARK: - archive.org wire

/// Archive.org list-capable fields. The georgeblood classical
/// docs deliver `creator` as an ARRAY (composer + orchestra + conductor),
/// LibriVox docs as a plain string; title/subject can do the same. ONE
/// shared tolerant decode (lenientID spirit): one value or a list, each
/// text, a whole number or a decimal, mixed too; a list is read as a whole
/// or not at all. Any OTHER type (an object, a truth value) still throws.
nonisolated struct ArchiveStringList: Codable, Sendable {
    let values: [String]
    /// Writes the LIST shape, which the decoder below accepts unchanged. The
    /// single string and the bare number are shapes the SERVER sends; what
    /// this app writes down only has to survive its own reading.
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(values)
    }
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let single = try? container.decode(String.self) {
            values = [single]
        } else if let number = try? container.decode(Int.self) {
            // archive.org delivers `year` as a NUMBER (measured on four
            // queries). A string-only tolerance throws typeMismatch and
            // kills EVERY archive row at once, classical included. The 429
            // suspicion is refuted (the decode-prefix log line decided it). ONE place,
            // number-tolerant, like the string/list split above.
            values = [String(number)]
        } else if let number = try? container.decode(Double.self) {
            values = [Self.text(of: number)]
        } else {
            values = try container.decode([Scalar].self).map(\.text)
        }
    }

    /// One element of a list: text, a whole number or a decimal.
    private struct Scalar: Decodable {
        let text: String
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let string = try? container.decode(String.self) {
                text = string
            } else if let number = try? container.decode(Int.self) {
                text = String(number)
            } else {
                text = ArchiveStringList.text(of: try container.decode(Double.self))
            }
        }
    }

    /// A decimal as archive.org means it: `1999.5`; one without a remainder
    /// is the whole number.
    private static func text(of number: Double) -> String {
        Int(exactly: number).map(String.init) ?? String(number)
    }
    init(_ values: [String]) { self.values = values }
    /// Row display: the FIRST entry leads (archive.org puts the composer first).
    var first: String? { values.first }
    /// Detail display: everyone named, comma-joined.
    var joined: String? { values.isEmpty ? nil : values.joined(separator: ", ") }
}

nonisolated struct ArchivePopularDoc: Codable, Sendable {
    let identifier: String?
    let title: ArchiveStringList?
    let creator: ArchiveStringList?
    let downloads: Int?
    /// The search index carries the total runtime as "H:MM:SS" for
    /// most (NOT all) items. The card's time line reads it via
    /// `FreeCatalog.runtimeSeconds`; absent stays honestly absent.
    let runtime: String?
    /// The stated licence. Shown to the user, because a
    /// CC-BY-NC-ND title is not the same as public domain.
    let licenseurl: String?
    /// Recording year where the index has one. For sources without a
    /// licence field this is the user's only means of judging the age of a
    /// recording. So it is shown, and its ABSENCE stays visible too.
    let year: ArchiveStringList?
    /// Subjects (string or list, like title/creator). The genre
    /// axis' material for archive.org rows.
    let subject: ArchiveStringList?
    /// The collections the item belongs to. What decides its FORM (one work
    /// in parts or an album of tracks, see `ArchiveItemForm`). Present on every
    /// measured item and always containing the queried collection.
    var collection: ArchiveStringList? = nil
    /// False when the catalog of a Mär Sync service bars the item from the
    /// library (`laden`); nil from archive.org, where the licence decides.
    var mayLoad: Bool? = nil
}

nonisolated struct ArchiveFile: Decodable, Sendable {
    let name: String?
    let length: String?
    let title: String?
    /// Per-file tags the source ships: on a netlabel release these carry
    /// the real song title, its performer and the track number.
    var creator: String? = nil
    var track: String? = nil
    var album: String? = nil
    /// Archive.org's rendition label ("VBR MP3", "64Kbps MP3", …).
    /// The format PREFERENCE chain picks by this, not by filename suffix.
    let format: String?
    /// "original" for a file the uploader put there, "derivative" for one
    /// archive.org made from it, and the file's bytes as a decimal string.
    /// The cover of a large view is the largest original picture
    /// (`FreeCatalog.archiveOriginalCover`).
    var source: String? = nil
    var size: String? = nil
}

// MARK: - Jamendo wire

/// Also Encodable: the Jamendo day store keeps the SOURCE form, so a stored
/// row rebuilds exactly the tiles a live one would, through the same
/// `remember(track:)`. The Gutenberg shelf stock set the precedent.
nonisolated struct JamendoTrack: Codable, Sendable {
    let id: String?
    let name: String?
    let artist_name: String?
    let image: String?
    let audio: String?
    let shareurl: String?
    let duration: Int?
}

// MARK: - Pure mappers

/// THE gate hierarchy for every free-catalog surface. Master
/// (General pill) > area feature toggles ("Free Catalogs" area of the source map) > service
/// opt-outs (network-services page). ONE pure function all catalog paths
/// ask. Never five copied checks; master off means OFF: no UI
/// surface and no network traffic.
nonisolated enum FreeCatalog {
    static let librivoxPrefix = "lv:"
    static let archivePrefix = "lva:"

    /// The archive.org identifier behind an item id, for a release AND for
    /// a song address (`lva:X#n` ⇒ `X`). The ONE place that knows both the
    /// prefix and the song address; every surface that builds an archive
    /// URL asks here, since a song address dropped only of its prefix once
    /// sent `%230` into every source link. nil for other sources.
    static func archiveIdentifier(of id: String) -> String? {
        let album = CatalogSongID.album(of: id)
        guard album.hasPrefix(archivePrefix) else { return nil }
        return String(album.dropFirst(archivePrefix.count))
    }
    static let jamendoPrefix = "jam:"
    /// The cover size a Jamendo track answer asks for (`imagesize`).
    /// Measured 27.10.: 600 pixels at about 31 kB against the default 300
    /// at about 10 kB, a factor of 2.98, so the grid takes it too.
    static let jamendoCoverSize = 600
    /// The size the covers came in before (`width=300` in the address).
    static let jamendoFormerCoverSize = 300
    /// Project Gutenberg audiobook (`gut:<bookId>`).
    static let gutenbergPrefix = "gut:"

    /// THE list of catalog namespaces, kept BY THE SOURCE that owns
    /// them. With literals of its own the router could miss a source, and
    /// its requests would go to the Audiobookshelf server, with the access,
    /// for titles that do not exist there. A new source only has to appear
    /// in THIS list.
    static let allPrefixes = [librivoxPrefix, archivePrefix, jamendoPrefix, gutenbergPrefix, MusopenCatalog.prefix]

    /// The ONE enumeration of the catalog AREAS. Every area steers a
    /// visible surface and therefore MUST have its own switch in the areas
    /// list (network services answer a different question: privacy per
    /// service, not presence of an area). A new catalog adds its case here
    /// and the fence (`SourceMapAreasTests`) fails until its switch exists,
    /// so the list can no longer look complete while it is not.
    enum Area: String, CaseIterable, Sendable {
        case freeAudiobooks, freeMusic, netlabels, oldRecords, musopen

        /// The ROW that presents this area since the two-question rebuild.
        /// The completeness fence holds the enumeration against `AppRows`
        /// through this edge, so no catalog area can be forgotten again.
        var rowKey: String {
            switch self {
            case .freeAudiobooks: return "books.catalog"
            case .freeMusic:      return "music.jamendo"
            case .netlabels:      return "music.netlabels"
            case .oldRecords:     return "music.oldRecords"
            case .musopen:        return "music.musopen"
            }
        }
    }

    /// Suggestion-language code → the English language NAME LibriVox stores.
    /// The API ignores language parameters (probed). Filtering is client-side
    /// over the `language` field; unknown codes filter nothing (honest).
    static func languageName(for code: String) -> String? {
        switch code.lowercased() {
        case "de": return "German"
        case "en": return "English"
        case "fr": return "French"
        case "es": return "Spanish"
        case "it": return "Italian"
        case "nl": return "Dutch"
        case "pt": return "Portuguese"
        case "pl": return "Polish"
        case "ja": return "Japanese"
        default: return nil
        }
    }

    /// Client-side language filter: keeps books whose language matches ANY
    /// selected code; when NO selected code maps (exotic locale), everything
    /// stays (an empty row would be worse than an unfiltered one).
    static func filterByLanguages(_ books: [LibriVoxBook], codes: [String]) -> [LibriVoxBook] {
        let names = Set(codes.compactMap { languageName(for: $0) })
        guard !names.isEmpty else { return books }
        let filtered = books.filter { names.contains($0.language ?? "") }
        return filtered.isEmpty ? books : filtered
    }

    /// Suggestion-language code → ISO-639-3 variants as archive.org
    /// stores them (probed: librivoxaudio carries "deu" [840] with 2 "ger"
    /// stragglers; plain names score 0). The popular row filters SERVER-side.
    static func iso639_3(for code: String) -> [String] {
        switch code.lowercased() {
        case "de": return ["deu", "ger"]
        case "en": return ["eng"]
        case "fr": return ["fra", "fre"]
        case "es": return ["spa"]
        case "it": return ["ita"]
        case "nl": return ["nld", "dut"]
        case "pt": return ["por"]
        case "pl": return ["pol"]
        case "ja": return ["jpn"]
        case "sv": return ["swe"]
        case "no": return ["nor"]
        case "da": return ["dan"]
        case "fi": return ["fin"]
        case "ko": return ["kor"]
        default: return []
        }
    }

    /// The language clause for advancedsearch. OR over every ISO variant of
    /// every selected code; nil when nothing maps (then no filter, honest).
    static func archiveLanguageClause(codes: [String]) -> String? {
        let variants = codes.flatMap { iso639_3(for: $0) }
        guard !variants.isEmpty else { return nil }
        return "(" + variants.map { "language:\"\($0)\"" }.joined(separator: " OR ") + ")"
    }

    /// Archive.org's `runtime` string → seconds. The field
    /// is user-entered metadata: "H:MM:SS", "MM:SS", and malformed variants
    /// like "16:31.09" (a dot for the last separator) all occur. Anything
    /// that does not read as a time is nil. A wrong duration is worse than
    /// none (the card then reserves the line without content).
    static func runtimeSeconds(_ raw: String?) -> Double? {
        guard let raw else { return nil }
        let parts = raw.split(whereSeparator: { $0 == ":" || $0 == "." })
        guard (2...3).contains(parts.count) else { return nil }
        var total = 0.0
        for part in parts {
            guard let value = Int(part), value >= 0 else { return nil }
            total = total * 60 + Double(value)
        }
        // Minutes/seconds above 59 mean the string was not a duration.
        if parts.count >= 2, let last = Int(parts[parts.count - 1]), last > 59 { return nil }
        if parts.count == 3, let mid = Int(parts[1]), mid > 59 { return nil }
        return total > 0 ? total : nil
    }

    /// Total runtime of an archive.org item from its file
    /// list. archive.org carries the length on the audio DERIVATIVES, and
    /// only some of them (the 128 kbps MP3 set is the reliable one; VBR/64k
    /// entries often ship without `length`). Strategy: group by format, take
    /// the group with the LARGEST total. That is the complete audio set.
    /// And ignore everything without a usable length.
    ///
    /// Measured against LibriVox's own `totaltimesecs` (Klein Zaches):
    /// 15731 s here vs. 15733 s there. A 2-second difference on 4:22 h.
    static func runtimeSeconds(fromFiles files: [(format: String?, length: String?)]) -> Double? {
        var byFormat: [String: Double] = [:]
        for file in files {
            guard let format = file.format, let seconds = fileLength(file.length) else { continue }
            byFormat[format, default: 0] += seconds
        }
        return byFormat.values.max()
    }

    /// The one reader of archive.org's `length` on a file: plain seconds
    /// with a fraction ("640.61") or "MM:SS"/"H:MM:SS" ("10:40"), depending
    /// on the derivative (measured on three items). A dot is the fraction of
    /// the last place, never a separator: "16:31.09" is 991.09 s. The track
    /// list and the runtime from the files ask here, so a file's length is
    /// the same on both. Seconds and a middle place above 59 mean the text
    /// is no duration; nothing above zero is no length either.
    static func fileLength(_ raw: String?) -> Double? {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        if let plain = Double(raw) { return PodcastDuration.known(plain) > 0 ? plain : nil }
        let parts = raw.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard (2...3).contains(parts.count), let last = Double(parts[parts.count - 1]), last >= 0, last < 60 else {
            return nil
        }
        var total = 0.0
        for (index, part) in parts.dropLast().enumerated() {
            guard let value = Int(part), value >= 0 else { return nil }
            if parts.count == 3, index == 1, value > 59 { return nil }
            total = total * 60 + Double(value)
        }
        total = total * 60 + last
        return PodcastDuration.known(total) > 0 ? total : nil
    }

    /// The title a catalogue title shows: the source's own, or "Untitled"
    /// where the source states none or only its identifier, never the
    /// identifier itself. Applied at every intake of the catalogue provider,
    /// so player, bar, tile and page show the same name.
    static func shownTitle(_ stated: String?, itemId: String) -> String {
        let title = stated?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !title.isEmpty, !isIdentifierTitle(title, itemId: itemId) else {
            return String(localized: "Untitled")
        }
        return title
    }

    /// Whether a stated title is the item's identifier: the whole of it
    /// (without the namespace), or the code an archive.org identifier ends
    /// in after a dash or underscore (`truyenmp3-HeiadV6YHLI` titled
    /// `HeiadV6YHLI`). A code has no space and mixes letters and digits, so
    /// a word title such as "Hamlet" in `hamlet_1603` stays.
    static func isIdentifierTitle(_ title: String, itemId: String) -> Bool {
        let album = CatalogSongID.album(of: itemId)
        let identifier = album.firstIndex(of: ":").map { String(album[album.index(after: $0)...]) } ?? album
        if title == identifier { return true }
        guard !title.contains(where: \.isWhitespace),
              title.contains(where: \.isNumber), title.contains(where: \.isLetter) else { return false }
        return identifier.hasSuffix("-" + title) || identifier.hasSuffix("_" + title)
    }

    /// LibriVox catalog titles arrive as
    /// "Struwwelpeter, Der by Heinrich Hoffmann (1809 - 1894), version 2".
    /// Normalize for EVERY display surface (rows, pages, search):
    /// 1. strip the " by <author> (<dates>)" tail (the author has his own
    ///    line; conservative. Only with a parenthesized date, so a title
    ///    that merely contains "by" survives),
    /// 2. lift a trailing "version N" into its own field (multiple readings
    ///    are LEGITIMATE. The marker moves to a meta line, the duplicate is
    ///    never hidden),
    /// 3. turn a trailing article back around ("X, The" → "The X"; de/en/fr).
    static func normalizedTitle(_ raw: String) -> (title: String, version: Int?) {
        var title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // (1) trailing ", version 2" / "(version 2)" FIRST. It sits AFTER
        // the by-tail ("… by Sun Tzu (554 - 496), version 2"), so the dated
        // by-anchor only matches once the version marker is gone.
        var version: Int?
        if let range = title.range(of: #"[,(\-\s]+version\s+(\d+)\)?\s*$"#,
                                   options: [.regularExpression, .caseInsensitive]) {
            let matched = String(title[range])
            version = Int(matched.components(separatedBy: CharacterSet.decimalDigits.inverted)
                .joined())
            title.removeSubrange(range)
        }
        // (2) " by Author (1809 - 1894)". Anchored at the end via the dates.
        if let range = title.range(of: #"\s+by\s+[^()]+\(\d{3,4}[^)]*\)\s*$"#,
                                   options: .regularExpression) {
            title.removeSubrange(range)
        }
        title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        // (3) ", Der" tail → leading article.
        let articles = ["der", "die", "das", "ein", "eine",
                        "the", "a", "an", "le", "la", "les", "l'", "un", "une"]
        for article in articles {
            for candidate in [", \(article)", ", \(article.capitalized)"] {
                if title.lowercased().hasSuffix(candidate.lowercased()),
                   title.count > candidate.count {
                    let stem = String(title.dropLast(candidate.count))
                    let lifted = String(title.suffix(candidate.count).dropFirst(2))
                    title = "\(lifted) \(stem)".trimmingCharacters(in: .whitespaces)
                    break
                }
            }
        }
        return (title, version)
    }

    /// The title of a LibriVox reading or of an archive.org item as every
    /// surface shows it, with the version it named. A song of a release keeps
    /// the title of its file, and any other source its own.
    static func sourceTitle(_ raw: String, itemId: String) -> (title: String, version: Int?) {
        if itemId.hasPrefix(librivoxPrefix) { return normalizedTitle(raw) }
        guard itemId.hasPrefix(archivePrefix), !CatalogSongID.isSong(itemId) else { return (raw, nil) }
        // The OTR bundles carry archive.org COLLECTION housekeeping in the
        // title (`… - Single Episodes`), which pushes the work's name out of
        // the tile; the rest is the LibriVox pattern.
        return normalizedTitle(normalizedCollectionTitle(repairedMojibake(raw)))
    }

    /// The same title read back from the device: one stored before the rule
    /// reads like its tile, one the rule leaves nothing of stays.
    static func storedTitle(_ stored: String, itemId: String) -> String {
        let title = sourceTitle(stored, itemId: itemId).title
        return title.isEmpty ? stored : title
    }

    /// May a COPY be taken of this entry? Only with a declared licence.
    /// Showing and streaming are untouched by this; that is the same act as a
    /// visitor's browser performing it.
    static func mayDownload(licenceURL: String?) -> Bool {
        guard let licenceURL else { return false }
        return !licenceURL.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// May a catalog title be kept on the device? Per source: a LibriVox
    /// recording is public domain in the USA by the project's rule; a
    /// Gutenberg reading only when its record says public domain; an
    /// archive.org item only with a stated licence (`mayDownload`), never
    /// for a year that only makes a label; a Jamendo track never (its terms
    /// allow streaming, not a copy). Any other id is not a catalog title.
    static func mayKeepOffline(itemId: String, statedLicence: Bool, gutenbergPublicDomain: Bool) -> Bool {
        if itemId.hasPrefix(librivoxPrefix) { return true }
        if itemId.hasPrefix(gutenbergPrefix) { return gutenbergPublicDomain }
        if itemId.hasPrefix(archivePrefix) { return statedLicence }
        // Every recording passed the licence rule: public domain or the
        // Creative Commons zero waiver, both of which allow a copy.
        if itemId.hasPrefix(MusopenCatalog.prefix) { return true }
        return false
    }

    /// Whether a Gutenberg record's `dcterms:rights` says public domain.
    static func gutenbergIsPublicDomain(_ rights: String?) -> Bool {
        rights?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("public domain") == true
    }

    /// The one wording for a title in the public domain, wherever the
    /// ground lies (LibriVox, a Gutenberg record, an expired US term), and
    /// the same the line from the recording's year says. A source's own
    /// claim keeps its "per source" (`licenceLabel`).
    static let publicDomain = String(localized: "Public domain")

    /// What the tile carries when the source states nothing. NEVER nothing
    /// at all. A missing statement is information rather than a gap, and it
    /// is explicitly NOT a claim about the rights situation.
    static let unstatedRights = String(localized: "Rights not stated")

    /// THE notice of the Internet Archive: once at the top of every
    /// archive.org surface (`ArchiveRightsNote`) and at its source in the
    /// settings, in these words.
    static var archiveRightsNotice: String {
        String(localized: "These recordings come from the Internet Archive, which does not guarantee their rights status.")
    }

    /// Whether a historic sound recording's US term has run out
    /// (`usTermExpired`), COMPUTED from the current year and never
    /// hard-wired. A year after 1972 is no historic recording and gives no
    /// label here, and a missing year is never guessed at.
    ///
    /// In 2026 that makes everything through 1925 public domain, and next
    /// year the boundary moves by itself. A hard-wired year would be
    /// correct for one year and silently wrong for every following one.
    static func recordingIsPublicDomain(year: Int, currentYear: Int) -> Bool {
        (1000...1972).contains(year) && usTermExpired(year: year, currentYear: currentYear)
    }

    /// Repairs mojibake that the SOURCE already stored: an uploader wrote
    /// UTF-8 bytes into a field that was read as Latin-1, so "François"
    /// arrives as "FranÃ§ois". Measured at archive.org: 30 items carry it
    /// in the stored title itself, and the same query returns clean
    /// titles for everything else, so this is not our decoding.
    ///
    /// The repair is the exact inverse and refuses to guess: only when
    /// the text HAS the signature (a Latin-1-readable byte sequence that
    /// decodes as valid UTF-8) is the round trip applied; anything else
    /// is returned untouched. A title that legitimately contains "Ã" is
    /// therefore safe, because it does not survive the round trip.
    static func repairedMojibake(_ raw: String) -> String {
        guard raw.contains("Ã") || raw.contains("â") else { return raw }
        guard let bytes = raw.data(using: .isoLatin1),
              let repaired = String(data: bytes, encoding: .utf8),
              repaired != raw else { return raw }
        return repaired
    }

    /// An author field that is a URL is not a name. Uploaders put their
    /// site there; the tile then reads "http://sites.google.co…" where a
    /// person should stand. Nothing is invented, the line simply stays
    /// empty.
    static func displayableAuthor(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("www.") {
            return nil
        }
        return trimmed
    }

    /// The licence URL as a short, honest label. Unknown
    /// forms keep the raw URL rather than being flattened to "free".
    static func licenceLabel(_ url: String?) -> String? {
        guard let url, !url.isEmpty else { return unstatedRights }
        let lower = url.lowercased()
        if lower.contains("publicdomain") || lower.contains("mark/1.0") {
            // Claim and derived fact do not share one word.
            // An uploader's PD DECLARATION renders as "per source"; the plain
            // "Public domain" stays reserved for OUR term-based derivation
            // (rightsNote). The MacLean class would never have stood under
            // our word. CC licences are licence statements and stay as-is.
            return String(localized: "Public domain (per source)")
        }
        // A value we cannot READ is not a label. Both fallbacks used to
        // return the raw URL, and a tile then carried "https://truyendo…"
        // as its rights capsule. Whatever we cannot interpret says the
        // honest thing instead: the source states something we do not
        // understand, which for the user is the same as not stated.
        guard let range = lower.range(of: "creativecommons.org/licenses/") else {
            return unstatedRights
        }
        let rest = lower[range.upperBound...].split(separator: "/").first.map(String.init) ?? ""
        return rest.isEmpty ? unstatedRights : "CC " + rest.uppercased()
    }

    /// User-made compilations of LibriVox recordings sit in
    /// `audio_bookspoetry` WITHOUT being in `collection:librivoxaudio`. The
    /// query filter misses them, and the same content would stand twice in
    /// the catalog (measured example: `LibriVoxHorror_2007-2017`). Identifier,
    /// title and creator carry the name, so a fold match is enough; being
    /// conservative here costs at most a duplicate-free false negative.
    /// The curated EXCLUSION denylist, measured over 4.257 titles. Data,
    /// not a code branch per case, and
    /// deliberately the ONLY exclusion form in the repo (curation elsewhere
    /// uses positive lists/queries only). Exactly these six: all
    /// Alistair-MacLean novels of one uploader (1955–1983 commercial works
    /// with an invented public-domain dedication; the wider bestseller-author
    /// probe found nothing else). The measured "PD contradicts year" rule was
    /// withdrawn (207 false alarms. The year field holds the RECORDING
    /// year). A denylist is never complete; a periodic probe feeds it.
    static let curatedExclusions: Set<String> = [
        "BearislandAM", "IceStationZebraAM", "AthabascaAM",
        "HMSUlyssesAM", "PuppetOnAChainAM", "AlistairMacleanTheLastFrontierChapter5",
    ]

    /// The one curation gate of the archive audiobook rows: not on the
    /// exclusion denylist, and, where it applies, not a LibriVox
    /// duplicate.
    ///
    /// `separatingFromLibriVox` exists because that second half
    /// is a SEPARATION between two sources, and a separation must never run
    /// on the source it defines. On the LibriVox page it was a self-filter:
    /// measured at the live endpoint with the page's own query
    /// (`collection:librivoxaudio … subject:"poetry"`, 12 rows), it threw
    /// away **12 of 12**. A shelf whose chevron says 2.865 showed two tiles.
    /// Where it belongs it costs nothing: 0 of 50 on the archive audiobooks
    /// (the `NOT collection:librivoxaudio` clause already does the work; the
    /// text check stays as the cross-collection safety net).
    static func isCuratedArchiveDoc(_ doc: ArchivePopularDoc,
                                    separatingFromLibriVox: Bool = true) -> Bool {
        guard let id = doc.identifier, !curatedExclusions.contains(id) else {
            guard doc.identifier == nil else { return false }
            return separatingFromLibriVox ? isNotLibriVoxDuplicate(doc) : true
        }
        return separatingFromLibriVox ? isNotLibriVoxDuplicate(doc) : true
    }

    /// Does this source NEED the separation? Only a source that is not
    /// LibriVox itself. Asking the source instead of the call site keeps the
    /// answer in one place. The same rule the shelf query follows.
    static func separatesFromLibriVox(_ source: CatalogSource) -> Bool {
        source != .librivox
    }

    static func isNotLibriVoxDuplicate(_ doc: ArchivePopularDoc) -> Bool {
        let haystack = [doc.identifier, doc.title?.joined, doc.creator?.joined]
            .compactMap { $0 }.joined(separator: " ").lowercased()
        return !haystack.contains("librivox")
    }

    /// What we may say about a catalog title's rights. As a PURE
    /// decision, because it is the same question on every catalog surface.
    ///
    /// Protection terms for SOUND RECORDINGS differ by country, and that turns
    /// a blanket plaque into a false statement somewhere: Switzerland 50 years
    /// (Art. 39 URG), EU 70 (2011/77/EU), USA 100 for 1923–1946 (Music
    /// Modernization Act). A 1945 recording is free in Zurich and protected in
    /// New York. So "public domain" as a default was ungrounded, not merely
    /// inaccurate.
    ///
    /// Measured for the classical row (4271 titles): 408 are ≤ 1925, 1021 are
    /// later, 2842 carry no year at all.
    nonisolated enum RightsNote: Equatable {
        /// Published early enough that even the LONGEST term has expired.
        /// True in every one of the three legal areas, so we may simply say it.
        case publicDomain
        /// A year is known, the answer depends on where the listener sits.
        /// We state the TERMS, never a verdict about this title.
        case termsApply(year: String)
        /// No year, no licence field: we know nothing and say so.
        case unknown
    }

    /// A fixed constant (1925) would silently AGE. On
    /// 2027-01-01 the 1926 vintage joins the free set and the plaque would
    /// have stayed one year too timid, forever. The US term is the longest of
    /// the three, so its schedule (Music Modernization Act, pre-1972 sound
    /// recordings) decides; computed from the CURRENT year:
    /// before 1923 free since 2022 · 1923–1946 after 100 years ·
    /// 1947–1956 after 110 · 1957–1972 protected until 2067.
    static func usTermExpired(year: Int, currentYear: Int) -> Bool {
        switch year {
        case ..<1923:   return true
        case ...1946:   return currentYear >= year + 101
        case ...1956:   return currentYear >= year + 111
        case ...1972:   return currentYear >= 2068
        default:
            // Recordings AFTER 1972 follow regular
            // copyright (95 years from publication), not the pre-1972
            // 2067 sunset. The old default would have claimed PD for a
            // 1980 recording come 2068. Our historical collections never
            // reach this branch; correctness costs nothing.
            return currentYear >= year + 96
        }
    }

    /// Note that the licence field OVERRIDES this. A stated CC licence is a
    /// fact from the source and always wins (handled by the caller).
    /// `currentYear` is injectable for tests; callers use the default.
    static func rightsNote(year: String?,
                           currentYear: Int = Calendar.current.component(.year, from: Date())) -> RightsNote {
        guard let raw = year?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else {
            return .unknown
        }
        // Years arrive as "1945", sometimes as "1945-06-01". Take the leading
        // four digits, and treat anything else as no year rather than guessing.
        let digits = raw.prefix(4)
        // A year below 1000 ("0000" for none) is no year, as in
        // `recordingIsPublicDomain`; it fell into `..<1923` before.
        guard digits.count == 4, let value = Int(digits), value >= 1000 else { return .unknown }
        return usTermExpired(year: value, currentYear: currentYear)
            ? .publicDomain : .termsApply(year: String(digits))
    }

    /// A title whose source the person switched off: not asked, so nothing
    /// is known about it, least of all that it is gone.
    struct SourceSwitchedOff: LocalizedError {
        var errorDescription: String? { String(localized: "This source is off. Turn it on in Settings, under External Sources & Privacy.") }

        /// Whether `sentence` is this one: an open that failed hands it on
        /// as text, to the notice and to the full player.
        static func isSaid(by sentence: String) -> Bool { sentence == SourceSwitchedOff().errorDescription }
    }

    /// A 200-with-HTML answer must be tellable from transport.
    struct CatalogDecodeError: Error {
        let status: Int?
        let answerPrefix: String
    }

    /// Is this a multi-author COLLECTION? They rank high in many shelves and
    /// push single works out of the first places.
    ///
    /// Measured over 150 LibriVox entries: the number of subjects is not the
    /// signal (collections carry 6.2 on average, the rest 6.4), and the title
    /// is not one either. `Vanished Arizona: Recollections` contains
    /// `collection` and is a single work.
    ///
    /// What carries is LibriVox's own convention: `creator` is EXACTLY
    /// `Various`. Five of a hundred and fifty, all of them genuine. And
    /// because it is an exact equality, no substring can slip in.
    static func isMultiAuthorCollection(_ doc: ArchivePopularDoc) -> Bool {
        guard let creator = doc.creator?.values.first else { return false }
        return creator.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "various"
    }

    /// Does this id belong to one of the free catalogs? Only for those may a
    /// failure be recorded as gone. A book on a server is the server's
    /// business.
    static func isCatalogId(_ id: String) -> Bool {
        allPrefixes.contains { id.hasPrefix($0) }
    }

    /// Does this failure say the entry is gone, or only that it could not be
    /// asked right now? Only the first may mark an entry as dead; the second
    /// has to stay repeatable, otherwise a dead spot empties the row. The
    /// same three-way split as the negative-cache rule: data, empty, failed.
    static func isGone(_ error: Error) -> Bool {
        if let url = error as? URLError { return url.code == .resourceUnavailable }
        if let code = httpStatus(error) { return StatusMeaning.from(status: code).isAbsence }
        return false
    }

    /// The HTTP status a source refused with, nil for any other failure.
    /// The one place here that names the client's error type.
    private static func httpStatus(_ error: Error) -> Int? {
        if let api = error as? APIError, case .http(let code, _) = api { return code }
        return nil
    }

    /// The sentence a PAGE shows, in plain words: never a measured form
    /// ("URLError -1009", "HTTP 429"), which goes to the log (`logReason`),
    /// and never a type name (a page once read "(SubsonicError)"). Only
    /// sentences the catalog already has; the source that did not answer
    /// ends with the code the server or the system reported, in brackets
    /// (`ErrorSentence.with`). Nil when nothing failed. Pages
    /// reach it through `CatalogPageFailure`, which writes the log line.
    /// A transport failure is decided by the device's reach (`online`), not
    /// by its code: a timeout or an unknown host while the device is online
    /// is the source not answering, not a missing network.
    static func failureReason(_ error: Error, online: Bool) -> String? {
        guard !isSilent(error) else { return nil }
        // Says only why: the pages put it under a title that already says
        // the load failed ("Couldn't load tracks", "Could not load …").
        let unreachable = String(localized: "The source did not answer.")
        let gone = String(localized: "No longer available at the source")
        // The one transport code that is a verdict: the same that `isGone`
        // writes down as dead, so the page does not invite another try.
        if isGone(error), error is URLError { return gone }
        if error is URLError {
            return online
                ? ErrorSentence.with(unreachable, code: ErrorSentence.code(of: error))
                : String(localized: "No internet connection. Please check your network and try again.")
        }
        if let code = httpStatus(error) {
            switch StatusMeaning.from(status: code) {
            case .notFound: return gone
            case .throttled: return String(localized: "The source is busy. Please try again later.")
            case .signIn, .server: return ErrorSentence.with(unreachable, code: code)
            }
        }
        if error is CatalogDecodeError { return String(localized: "The server response could not be read.") }
        return ErrorSentence.of(error)
    }

    /// The reason the LOG carries: the same measured forms, and for any other
    /// error its kind (`FailureReason.of`), never a translated sentence. The
    /// log must tell failures apart in any language on any device. Nil when
    /// nothing failed.
    static func logReason(_ error: Error) -> String? {
        guard !isSilent(error) else { return nil }
        return measuredReason(error) ?? FailureReason.of(error)
    }

    /// Not a failure: a cancellation, or a question that ended before it
    /// was asked (it asked nothing; the state stays as it was).
    private static func isSilent(_ error: Error) -> Bool {
        error.isCancellation || error.endedUnasked
    }

    /// The forms both readers share: what the transport or the service
    /// measurably answered.
    private static func measuredReason(_ error: Error) -> String? {
        if let urlError = error as? URLError { return "URLError \(urlError.code.rawValue)" }
        if let code = httpStatus(error) { return "HTTP \(code)" }
        if let decode = error as? CatalogDecodeError {
            let status = decode.status.map(String.init) ?? "?"
            return "decode (HTTP \(status)): \(decode.answerPrefix.prefix(80))"
        }
        return nil
    }

    /// The tile's meta line. Recording year and runtime, whichever
    /// is known. Pure so the "absent stays absent" rule is testable: where the
    /// source states no year we show none, we do not guess one. For sources
    /// without a licence field the year is the user's ONLY means of judging a
    /// recording's age, so it leads.
    static func catalogMetaLine(year: String?, runtime: String?,
                                readingVersion: Int? = nil) -> String {
        // The reading marker is a META fact, never part of
        // the title and never a dedupe. Multiple readings are legitimate.
        let version = readingVersion.map { String(localized: "Reading \($0)") }
        let parts = [year?.trimmingCharacters(in: .whitespaces), runtime, version]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        // A reserved blank keeps the cell heights uniform.
        return parts.isEmpty ? " " : parts.joined(separator: " · ")
    }

    /// The cover that rides in Gutendex' `formats` map. Pure so the choice of
    /// key (and the https guard) is testable. Measured: every entry on
    /// page 1 carries `image/jpeg`.
    static func gutenbergCoverURL(formats: [String: String]?) -> URL? {
        guard let raw = formats?["image/jpeg"] ?? formats?["image/png"],
              let url = URL(string: raw), url.scheme == "https" else { return nil }
        return url
    }

    /// The cover of a work from its number alone, the medium form the grid
    /// and the rows show. Measured 28.09. for 5884 and 3002: the RDF record
    /// names exactly this address, and it answers 200 image/jpeg. nil for
    /// anything that is not a number.
    static func gutenbergCoverURL(number: String) -> URL? {
        guard isWorkNumber(number) else { return nil }
        return URL(string: "https://www.gutenberg.org/cache/epub/\(number)/pg\(number).cover.medium.jpg")
    }

    /// The scan Gutenberg keeps of a work's cover, for the large views
    /// (`CoverAddressHistory.largerAddress(of:)`). Measured 27.10. on the 20
    /// works of Gutendex' first page: 19 have it, 500 to 1806 pixels wide and
    /// 100 to 550 kB, against about 200 pixels and 13 to 42 kB for the medium
    /// form; more than three times the bytes, so the grid keeps the medium
    /// form. Where the scan is missing the image door falls back to it.
    static func gutenbergScanURL(number: String) -> URL? {
        guard isWorkNumber(number) else { return nil }
        return URL(string: "https://www.gutenberg.org/cache/epub/\(number)/images/cover.jpg")
    }

    private static func isWorkNumber(_ number: String) -> Bool {
        !number.isEmpty && number.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// What a Gutenberg record's `dcterms:rights` says, as the title page's
    /// rights line. Measured 28.09.: public-domain works say "Public domain
    /// in the USA.", others (5884, 3002) "Copyrighted. Read the copyright
    /// notice inside this book for details." A missing statement is the
    /// existing "Rights not stated"; nothing is assumed for the whole source.
    static func gutenbergRightsLabel(_ rights: String?) -> String {
        guard let rights = rights?.trimmingCharacters(in: .whitespacesAndNewlines), !rights.isEmpty else {
            return unstatedRights
        }
        if rights.lowercased().hasPrefix("public domain") {
            return publicDomain
        }
        if rights.lowercased().hasPrefix("copyrighted") {
            return String(localized: "Copyrighted, freely distributed by Project Gutenberg")
        }
        return unstatedRights
    }

    /// Is this Gutenberg audio a real AUDIOBOOK? Measured
    /// on the full stock (1.124 entries): the readings live under
    /// `/files/<id>/mp3/…` (885) and `/files/<id>/<id>-m/…` (184), while
    /// `/files/<id>/<id>-h/audio/…` holds MUSIC EXAMPLES inside scholarly
    /// texts ("Navaho Legends", "The Lhota Nagas"). Those would go wrong in
    /// an audiobook row. Same class as the LibriVox junk filter: the path
    /// tells them apart, no guessing needed.
    static func isGutenbergAudiobook(_ audioURL: String) -> Bool {
        !audioURL.contains("-h/audio/")
    }

    /// Fair round-robin over per-language result lists.
    /// ONE combined popularity query cannot work, English download counts
    /// bury every minority language. Empty lists are skipped, the caller's
    /// limit caps the row, duplicates (same identifier in two languages)
    /// drop on first come.
    static func interleaveByLanguage<T>(_ lists: [[T]], limit: Int,
                                        key: @escaping (T) -> String) -> [T] {
        RoundRobin.merge(lists, limit: limit, key: key)
    }

    /// Known artifact classes the downloads sort washes up.
    /// Cover-art dumps, m4b/complete-collection bundles, thumbs, test items.
    /// Deny patterns match identifier OR title (folded); list extendable.
    static let artifactPatterns: [String] = [
        "cdcoverart", "thumbs", "m4b", "complete collection",
        "complete_collection", "librivox_test", "test_item",
    ]

    static func isArtifactDoc(identifier: String?, title: String?) -> Bool {
        let hay = ((identifier ?? "") + " " + (title ?? "")).lowercased()
        return artifactPatterns.contains { hay.contains($0) }
    }

    /// Plausibility bounds for an archive item's track list.
    /// A real audiobook has SOME parts; hundreds mean a collection bundle.
    ///
    /// The bound is a PARAMETER now, because the Old-Time-Radio
    /// collection inverts the assumption: there a bundle IS the unit (the
    /// Gunsmoke series item carries 487 episodes, Suspense 911), and seven of
    /// the twelve most-downloaded items would be thrown away by the default.
    /// The 200 stays the guard against ACCIDENTAL bundles in the generic
    /// searches; a curated series collection passes its own, higher bound.
    static let defaultTrackCap = 200
    static let seriesTrackCap = 1_000

    static func trackCountPlausible(_ count: Int, cap: Int = defaultTrackCap) -> Bool {
        count >= 1 && count <= cap
    }

    /// The bound of an archive.org title, read from its own collections: a
    /// curated series collection passes the higher one. One answer for the
    /// detail and for the songs of an album, so a bundle reached either way
    /// is held to the same bound.
    static func archiveTrackCountPlausible(_ count: Int, collections: [String]) -> Bool {
        trackCountPlausible(count, cap: archiveIsSeries(collections: collections)
            ? seriesTrackCap : defaultTrackCap)
    }

    /// Whether an archive.org title belongs to a curated series, read from
    /// its own collections: the one answer the bound above and the count
    /// noun of a catalogue page both ask.
    static func archiveIsSeries(collections: [String]) -> Bool {
        ArchiveItemForm.isCuratedSeriesCollection(collections: collections)
    }

    /// The archive.org identifier out of `url_iarchive` (last path component).
    static func iarchiveIdentifier(from url: String?) -> String? {
        guard let url, let last = url.split(separator: "/").last, !last.isEmpty else { return nil }
        return String(last)
    }

    /// The largest front picture the uploader put into an item, for the
    /// large views: an original JPEG, PNG or "Book Cover" of at most
    /// `archiveOriginalCoverCap` bytes, a named front or cover before any
    /// other, never a back side; nil when there is none, and the item image
    /// service stands.
    /// Measured 27.10.: LibriVox 300 pixels (75 to 123 kB), Old Time Radio
    /// 709 and 1513 pixels (168 and 265 kB), a netlabel 600 pixels at 1.08 MB,
    /// against 180 pixels and 3 to 24 kB from the service; more than three
    /// times the bytes, so the grid keeps the service.
    static func archiveOriginalCover(identifier: String, files: [ArchiveFile]) -> URL? {
        let pictures = files.compactMap { file -> (name: String, bytes: Int, front: Bool)? in
            guard file.source == "original", let name = file.name,
                  let format = file.format?.lowercased(), ["jpeg", "png", "book cover"].contains(format),
                  !name.lowercased().contains("back"),
                  let bytes = file.size.flatMap({ Int($0) }), bytes > 0, bytes <= archiveOriginalCoverCap
            else { return nil }
            let lower = name.lowercased()
            return (name, bytes, format == "book cover" || lower.contains("front") || lower.contains("cover"))
        }
        // A front comes first: measured 27.10., a release kept its back
        // cover larger than its front, and one named its only front a
        // "Book Cover"; a back side never stands for the release.
        let fronts = pictures.filter(\.front)
        guard let largest = (fronts.isEmpty ? pictures : fronts).max(by: { $0.bytes < $1.bytes }),
              let path = largest.name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: "https://archive.org/download/\(identifier)/\(path)")
    }

    /// The most bytes a large view's archive cover may cost.
    static let archiveOriginalCoverCap = 600_000

    /// Keyless cover: the archive.org item image service.
    static func archiveCoverURL(identifier: String) -> URL? {
        URL(string: "https://archive.org/services/img/\(identifier)")
    }

    // The service placeholder judgement (pillar logo, waveform strip)
    // lives in `ArchiveServicePlaceholder` beside the image chain: it
    // needs ImageIO and CryptoKit, and this core file stays
    // Foundation-only so it builds on a plain Linux toolchain.

    static func authorLine(_ authors: [LibriVoxBook.Author]?) -> String? {
        let names = (authors ?? []).compactMap { author -> String? in
            let name = [author.first_name, author.last_name]
                .compactMap { $0?.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            return name.isEmpty ? nil : name
        }
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }

    /// A Gutenberg author as the page names one: the record's catalogue form
    /// "Last, First, 1667-1745" (dates, a bracketed full name) becomes
    /// "First Last"; a title of address leads ("Sir Walter Scott"), a
    /// generation follows ("… Jr."). A name that carries no comma stays as
    /// it is.
    static func gutenbergAuthor(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let withoutBrackets = raw.replacingOccurrences(of: #"\s*\([^)]*\)"#, with: "", options: .regularExpression)
        let parts = withoutBrackets.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { part in
                !part.isEmpty && part.range(of: #"^(\d|active|fl\.|ca\.|b\.|d\.)"#, options: .regularExpression) == nil
            }
        guard let last = parts.first else { return nil }
        let rest = parts.dropFirst()
        let titles = rest.filter { ["Sir", "Lord", "Lady", "Dame"].contains($0) }
        let generations = rest.filter { ["Jr.", "Sr."].contains($0) }
        let given = rest.filter { !titles.contains($0) && !generations.contains($0) }
        let name = (titles + given + [last] + generations).joined(separator: " ")
        return name.isEmpty ? nil : name
    }

    /// How many genres a Gutenberg title names at most.
    static let gutenbergGenreLimit = 3

    /// Gutenberg subjects as genres: the record's subject headings are chains
    /// ("Voyages, Imaginary -- Fiction"); the page shows each chain's main
    /// heading once, in the record's order, at most `gutenbergGenreLimit`. A
    /// heading with a bracketed addition names a person or a character
    /// ("Gulliver, Lemuel (Fictitious character)"), not a genre, and drops.
    static func gutenbergGenres(_ subjects: [String]?) -> [String]? {
        var seen = Set<String>()
        let heads = (subjects ?? []).compactMap { subject -> String? in
            let head = subject.components(separatedBy: " -- ").first?.trimmingCharacters(in: .whitespaces) ?? ""
            guard !head.isEmpty, !head.contains("("), seen.insert(head).inserted else { return nil }
            return head
        }
        let named = Array(heads.prefix(gutenbergGenreLimit))
        return named.isEmpty ? nil : named
    }

    /// A Gutenberg title on a tile or a row: up to its first line break,
    /// where the subtitle starts. The page of the work shows the whole title.
    static func tileTitle(_ title: String) -> String {
        let firstLine = title.split(whereSeparator: \.isNewline).first.map(String.init) ?? title
        return firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A Gutenberg title as it is read back from the device: a title stored
    /// before the two rules existed still carries the record's raw author
    /// and subject chains, so they apply on reading too, to every stored
    /// form (an item, a downloaded detail, a carried snapshot). Both rules
    /// leave a readable name and readable genres as they are; only these two
    /// fields change, and any other title passes unchanged.
    static func gutenbergReadable(_ item: LibraryItem) -> LibraryItem {
        guard item.id.hasPrefix(gutenbergPrefix), let media = item.media else { return item }
        var read = item
        read.media = gutenbergReadable(media)
        return read
    }

    static func gutenbergReadable(_ detail: LibraryItemDetail) -> LibraryItemDetail {
        guard detail.id.hasPrefix(gutenbergPrefix) else { return detail }
        var read = detail
        read.media = gutenbergReadable(detail.media)
        return read
    }

    static func gutenbergReadable(_ carried: CarriedItem) -> CarriedItem {
        guard carried.id.hasPrefix(gutenbergPrefix) else { return carried }
        var read = carried
        read.subtitle = gutenbergAuthor(carried.subtitle)
        return read
    }

    /// A catalogue title as it is read back from the device, in every
    /// stored form (an item, a downloaded detail, a carried snapshot).
    static func catalogReadable(_ item: LibraryItem) -> LibraryItem {
        var read = gutenbergReadable(item)
        read.media = read.media.map { titled($0, itemId: item.id) }
        return read
    }

    static func catalogReadable(_ detail: LibraryItemDetail) -> LibraryItemDetail {
        var read = gutenbergReadable(detail)
        read.media = titled(read.media, itemId: detail.id)
        return read
    }

    static func catalogReadable(_ carried: CarriedItem) -> CarriedItem {
        var read = gutenbergReadable(carried)
        read.title = storedTitle(carried.title, itemId: carried.id)
        return read
    }

    private static func titled(_ media: LibraryItemMedia, itemId: String) -> LibraryItemMedia {
        guard var meta = media.metadata, let title = meta.title else { return media }
        meta.title = storedTitle(title, itemId: itemId)
        var read = media
        read.metadata = meta
        return read
    }

    private static func gutenbergReadable(_ media: LibraryItemMedia) -> LibraryItemMedia {
        guard var meta = media.metadata else { return media }
        meta.authorName = gutenbergAuthor(meta.authorName)
        meta.genres = gutenbergGenres(meta.genres)
        var read = media
        read.metadata = meta
        return read
    }

    /// "SS" / "MM:SS" / "H:MM:SS" → seconds (LibriVox playtime). An archive
    /// file's length has its own reader, `fileLength`.
    /// A length that is endless or no number is none; before, "inf" and
    /// "nan" became a track's length and its following tracks' starts.
    static func seconds(_ raw: String?) -> Double? {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        let parts = raw.split(separator: ":").map(String.init)
        let value: Double?
        if parts.count <= 3, parts.allSatisfy({ Double($0) != nil }) {
            value = parts.reversed().enumerated().reduce(0.0) { sum, pair in
                sum + (Double(pair.element) ?? 0) * pow(60, Double(pair.offset))
            }
        } else {
            value = Double(raw)
        }
        guard let value, value.isFinite else { return nil }
        return value
    }

    /// LibriVox sections → sequential tracks with cumulative start offsets.
    /// Sections without a listen_url are skipped (text/intro rows).
    static func tracks(from sections: [LibriVoxBook.Section]?) -> [ABSAudioTrack] {
        var start: Double = 0
        var out: [ABSAudioTrack] = []
        for section in sections ?? [] {
            guard let url = section.listen_url, !url.isEmpty else { continue }
            let duration = seconds(section.playtime)
            // The section's own name names the part, as a release's track
            // names its song (`ChapterModel.trackChapters`).
            let title = section.title.flatMap { $0.isEmpty ? nil : $0 }
            out.append(ABSAudioTrack(index: out.count, startOffset: start,
                                     duration: duration, contentUrl: url,
                                     metadata: title.map { ABSFileMetadata(size: nil, title: $0) }))
            start += duration ?? 0
        }
        return out
    }

    /// archive.org files → tracks: the 64kb MP3 rendition, name-sorted (the
    /// LibriVox naming carries the order), direct download URLs.
    /// Format PREFERENCE chain per item instead of the hard 64kb
    /// filter. Georgeblood classical items carry ONLY "VBR MP3" (+ 24bit
    /// FLAC), so the 64kb-derived URL pointed nowhere (NSURLError -1008).
    /// Chain: 64kb MP3 → 128kb MP3 → VBR MP3 → any other fixed-rate MP3,
    /// lowest rate first (a netlabel release can carry only "320Kbps MP3")
    /// → M4A/AAC. Ogg is NOT in the
    /// chain (AVPlayer cannot play Vorbis); FLAC deliberately left out
    /// (AVPlayer capability unconfirmed here, and 24-bit 78rpm FLACs are
    /// huge. Named in the report, not silently). Empty result falls under
    /// the existing plausibility gate at the call site.
    static let mp3Preference: [String] = ["64kbps mp3", "128kbps mp3", "vbr mp3"]
    static let aacPreference: [String] = ["aac", "m4a"]

    static func preferredAudioFiles(_ files: [ArchiveFile]) -> [ArchiveFile] {
        if let group = firstNamedGroup(mp3Preference, in: files) { return group }
        if let group = lowestFixedRateMP3(files) { return group }
        if let group = firstNamedGroup(aacPreference, in: files) { return group }
        // format field missing entirely (older items): the legacy 64kb
        // filename suffix keeps those playable.
        return files.filter { ($0.name ?? "").hasSuffix("64kb.mp3") }
    }

    private static func firstNamedGroup(_ names: [String], in files: [ArchiveFile]) -> [ArchiveFile]? {
        for wanted in names {
            let group = files.filter { ($0.format ?? "").lowercased() == wanted }
            if !group.isEmpty { return group }
        }
        return nil
    }

    /// The fixed-rate MP3 rendition with the lowest rate ("<n>Kbps MP3"),
    /// nil when the item carries none.
    private static func lowestFixedRateMP3(_ files: [ArchiveFile]) -> [ArchiveFile]? {
        let byRate = Dictionary(grouping: files.compactMap { file -> (Int, ArchiveFile)? in
            let format = (file.format ?? "").lowercased()
            guard format.hasSuffix("kbps mp3"), let rate = Int(format.dropLast("kbps mp3".count)) else { return nil }
            return (rate, file)
        }, by: \.0)
        guard let lowest = byRate.keys.min() else { return nil }
        return byRate[lowest]?.map(\.1)
    }

    /// Hard path-segment encoding. Archive.org filenames carry
    /// spaces, umlauts, brackets, apostrophes ("Der Rosenkavalier - Richard
    /// Strauss - …-restored.mp3"). Only unreserved characters survive; the
    /// SAME encoder covers LibriVox and classical items. One path.
    static let pathSegmentAllowed: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~")
        return set
    }()

    static func encodedPathSegment(_ segment: String) -> String {
        segment.addingPercentEncoding(withAllowedCharacters: pathSegmentAllowed) ?? segment
    }

    /// The OTR title family. Same house as
    /// `normalizedTitle`, because it is the same problem: a source
    /// writes housekeeping into the name and it eats the work's title.
    ///
    /// MEASURED over eight collections; the patterns differ widely:
    /// ```
    /// Gunsmoke 52-04-26 (001) Billy the Kid
    /// YTJD 1948-12-07 000 Milford Brooks III (Dick Powell Audition)
    /// Dragnet_49-06-10_002_Production_2_aka_Homicide
    /// Richard Diamond 49-05-01 (002) Diamond In the Rough (AFRS)
    /// Suspense 420617 001 The Burning Court (128-44) 28455 30m00s
    /// Philip_Marlowe_47-06-12_xxx_Who_Shot_Waldo
    /// XMinusOne55-04-24001NoContact          ← no separators at all
    /// ```
    /// The rule is conservative and never guesses: a head is cut off ONLY
    /// when a DATE was recognised. The date is worth keeping (first
    /// broadcast) and moves into the meta line instead of being thrown away;
    /// the show shorthand and the running number are redundant, because the
    /// show name stands above and the number to the left. If nothing
    /// matches, the title stays as it is.
    static func otrEpisode(fromFileName raw: String) -> (title: String, airDate: String?) {
        var name = raw.replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespaces)
        // The technical tail some collections carry: "(128-44) 28455 30m00s".
        name = name.replacingOccurrences(
            of: #"\s*\(\d{2,3}-\d{2}\)\s*\d+\s*\d+m\d+s\s*$"#,
            with: "", options: .regularExpression)

        // The date in the four measured spellings, with an optional
        // shorthand before it and an optional number after it ("000",
        // "(001)", "xxx").
        let pattern = #"^(.*?)((?:19|20)\d{2}-\d{2}-\d{2}|\d{2}-\d{2}-\d{2}|(?:19|20)\d{6}|\d{6})[\s._-]*(?:\(?(?:\d{1,4}|[xX]{3})\)?)?[\s._-]*(.*)$"#
        let ns = name as NSString
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let m = regex.firstMatch(in: name, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges == 4
        else { return (name, nil) }
        let rest = ns.substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespaces)
        // If nothing is left after the cut, it was not a head pattern.
        guard !rest.isEmpty else { return (name, nil) }
        let date = isoAirDate(ns.substring(with: m.range(at: 2)))
        return (rest, date)
    }

    /// The measured date shapes → ISO. Two-digit years are OTR: 20-99 ⇒ 19xx,
    /// 00-19 ⇒ 20xx would be wrong here (radio plays predate 2000), so a
    /// two-digit year is always 19xx.
    static func isoAirDate(_ raw: String) -> String? {
        let digits = raw.filter(\.isNumber)
        switch digits.count {
        case 8:
            let y = digits.prefix(4), m = digits.dropFirst(4).prefix(2), d = digits.suffix(2)
            return "\(y)-\(m)-\(d)"
        case 6:
            let y = digits.prefix(2), m = digits.dropFirst(2).prefix(2), d = digits.suffix(2)
            return "19\(y)-\(m)-\(d)"
        default:
            return nil
        }
    }

    /// Measured: archive.org descriptions of the OTR collections open with a
    /// CENTRED HTML HEADING that repeats the title
    /// (`<p align=center><b>…</b></p>`), followed by blank lines. On screen
    /// that reads as a duplicated sender line plus a hole. It is NOT the
    /// author field. That one carries the uploading group.
    ///
    /// Pure: drop a leading line that is the title again (case/punctuation
    /// tolerant), then collapse runs of blank lines.
    static func tidiedDescription(_ text: String, title: String) -> String {
        var lines = text.components(separatedBy: .newlines)
        func fold(_ s: String) -> String {
            s.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        // The heading names the WORK; the item title may still carry the
        // collection housekeeping (`… - Single Episodes`), so both forms
        // count as a match.
        let wanted = Set([fold(title), fold(normalizedCollectionTitle(title))]).subtracting([""])
        while let first = lines.first {
            let trimmed = first.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { lines.removeFirst(); continue }
            if wanted.contains(fold(trimmed)) { lines.removeFirst(); continue }
            break
        }
        var out: [String] = []
        for line in lines {
            let isBlank = line.trimmingCharacters(in: .whitespaces).isEmpty
            if isBlank, out.last?.trimmingCharacters(in: .whitespaces).isEmpty ?? true { continue }
            out.append(line)
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// archive.org collection housekeeping in the WORK title, e.g.
    /// `Yours Truly, Johnny Dollar - Single Episodes`. Measured: 12 of the
    /// top 25 OTR collections carry such a suffix, in three shapes. Only
    /// KNOWN shapes are cut; anything else stays untouched.
    static func normalizedCollectionTitle(_ raw: String) -> String {
        var title = raw.trimmingCharacters(in: .whitespaces)
        for pattern in [#"\s*-\s*Single Episodes\b.*$"#,
                        #"\s*-\s*\d+\s+Episodes\b.*$"#,
                        #"\s*-\s*The Complete Series\b.*$"#,
                        #"\s*\(OTRR Certified\)\s*$"#] {
            title = title.replacingOccurrences(of: pattern, with: "",
                                               options: [.regularExpression, .caseInsensitive])
        }
        let cleaned = title.trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? raw : cleaned
    }

    /// Track numbers come as "7" or "7/15"; a source without them keeps the
    /// file-name order, which is what the app relied on before.
    static func trackNumber(_ file: ArchiveFile) -> Int? {
        guard let raw = file.track?.split(separator: "/").first else { return nil }
        return Int(raw.trimmingCharacters(in: .whitespaces))
    }

    /// Sort key: the stated track number first, file name as the tie-break.
    static func orderKey(_ file: ArchiveFile) -> String {
        let number = trackNumber(file).map { String(format: "%05d", $0) } ?? "zzzzz"
        return number + "|" + (file.name ?? "")
    }

    /// The name a track shows. The source's own title wins; the file name is
    /// the fallback for items that state none.
    static func trackTitle(_ file: ArchiveFile) -> String {
        let stated = file.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !stated.isEmpty { return stated }
        return trackDisplayTitle(contentUrl: file.name ?? "")
    }

    /// The title and first broadcast a catalog page's track row shows. A
    /// Jamendo track shows its own name, else the page's title, and never a
    /// part of its stream address: that address carries a mark of this app
    /// in its query. Any other track shows the name it states, else its file
    /// name; in a series the file name's housekeeping head moves off the
    /// title and its date into the broadcast.
    static func trackRowTitle(itemId: String, stated: String?, contentUrl: String, series: Bool,
                              fallback: String) -> (title: String, airDate: String?) {
        if itemId.hasPrefix(jamendoPrefix) || itemId.hasPrefix(MusopenCatalog.prefix) {
            let name = stated?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return (name.isEmpty ? fallback : name, nil)
        }
        let raw = trackDisplayTitle(contentUrl: contentUrl)
        return series ? otrEpisode(fromFileName: raw) : (stated ?? raw, nil)
    }

    static func trackDisplayTitle(contentUrl: String) -> String {
        let last = contentUrl.split(separator: "/").last.map(String.init) ?? contentUrl
        let decoded = last.removingPercentEncoding ?? last
        var name = decoded
        if let dot = name.lastIndex(of: "."), dot > name.startIndex {
            name = String(name[..<dot])
        }
        return name.replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    /// Which track the ONE item position falls into (honest
    /// minimal marking. No per-episode progress system). nil = no position,
    /// or a track before it states no length: where it falls is not known
    /// then. A single track is the one, whatever its length.
    static func trackIndex(at position: Double, tracks: [ABSAudioTrack]) -> Int? {
        guard position > 0 else { return nil }
        if tracks.count == 1 { return 0 }
        for (i, track) in tracks.enumerated() {
            guard let duration = track.duration, duration > 0 else { return nil }
            let start = track.startOffset ?? 0
            if position >= start && position < start + duration { return i }
        }
        return tracks.isEmpty ? nil : tracks.count - 1
    }

    static func archiveTracks(identifier: String, files: [ArchiveFile]) -> [ABSAudioTrack] {
        var start: Double = 0
        var out: [ABSAudioTrack] = []
        let playable = preferredAudioFiles(files)
            .sorted { orderKey($0) < orderKey($1) }
        let encodedId = encodedPathSegment(identifier)
        for file in playable {
            guard let name = file.name else { continue }
            let encoded = name.split(separator: "/", omittingEmptySubsequences: false)
                .map { encodedPathSegment(String($0)) }
                .joined(separator: "/")
            let duration = fileLength(file.length)
            out.append(ABSAudioTrack(
                index: out.count, startOffset: start, duration: duration,
                contentUrl: "https://archive.org/download/\(encodedId)/\(encoded)",
                metadata: ABSFileMetadata(size: nil, title: trackTitle(file), artist: file.creator)))
            start += duration ?? 0
        }
        return out
    }
}

/// The three axes `musicinfo` carries besides the genres. They are FILTERS
/// on a shelf's full page, not rows of their own.
///
/// Measured over 200 popular tracks: `vocalinstrumental` vocal 179 /
/// instrumental 21 · `speed` medium 142, high 38, low 12, verylow 2 · moods
/// in the `vartags` (energetic 58, love 52, happy 24, emotional 18, upbeat
/// 11, sentimental 10, romantic 9).
///
/// Instrumental is a SWITCH rather than a shelf, because it is a yes-no
/// question.
nonisolated struct JamendoFilter: Equatable, Sendable {
    enum Tempo: String, CaseIterable, Sendable {
        case slow, medium, fast
        /// Jamendo's own steps. `verylow` folds into `low`, because two of
        /// two hundred tracks do not justify a step of their own.
        var apiValues: [String] {
            switch self {
            case .slow: ["low", "verylow"]
            case .medium: ["medium"]
            case .fast: ["high"]
            }
        }
    }

    /// The moods that actually occur in the measured stock, not an invented
    /// list. They run over `fuzzytags`, because that is where Jamendo carries
    /// them rather than in a field of their own.
    enum Mood: String, CaseIterable, Sendable {
        case energetic, happy, emotional, romantic, upbeat
    }

    var tempo: Tempo?
    var mood: Mood?
    var instrumentalOnly = false

    static let none = JamendoFilter()

    var isActive: Bool { tempo != nil || mood != nil || instrumentalOnly }

    var extraTags: [String] { mood.map { [$0.rawValue] } ?? [] }

    var queryItems: [URLQueryItem] {
        var out: [URLQueryItem] = []
        if let tempo {
            out.append(URLQueryItem(name: "speed", value: tempo.apiValues.joined(separator: "+")))
        }
        if instrumentalOnly {
            out.append(URLQueryItem(name: "vocalinstrumental", value: "instrumental"))
        }
        return out
    }
}
