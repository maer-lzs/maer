// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// Grouped by what the LISTENER loses without them, not by vendor. The
/// sources page is a privacy page: it answers "whom may this app ask",
/// and the group answers "and what do I get for it".
nonisolated enum ExternalSourceGroup: String, CaseIterable, Sendable {
    /// Deliver something listenable.
    case catalogs
    /// Help finding things; nothing listenable comes from them.
    case directories
    /// Only trimmings: images, logos, lyrics.
    case enrichment
}

/// ONE foreign service the app may contact. The user's own servers (ABS,
/// Subsonic, Jellyfin, gpodder, Pinchflat) are deliberately NOT in this
/// list: they are the user's infrastructure, not a foreign source.
nonisolated struct ExternalSource: Identifiable, Sendable {
    /// Stable key. Also the anchor for the rows relation.
    let key: String
    let group: ExternalSourceGroup
    let title: String
    /// What HOLDS after switching it off. Descriptive, never warning:
    /// switching off is legitimate, not a sacrifice. Two parts: what stops,
    /// plus what the user KEEPS.
    let effectLine: String
    /// The keeps-part of the effect line, verbatim (the fence holds it
    /// against `effectLine`, so the two-part form cannot silently erode
    /// when the twelfth source arrives). Truth per source, measured, never
    /// the same sentence everywhere.
    let staysLine: String
    /// The hosts this source is contacted under. The completeness fence
    /// holds them against the code's own host scan: a client talking to a
    /// host no source declares means this page has become a lie.
    let hosts: [String]
    /// The EXISTING defaults key where one exists, so no user's stored
    /// choice is reset by a rename. Sources that never had a switch get a
    /// new key.
    let storageKey: String
    /// What the source itself says about the rights of what it hands out,
    /// stated under its switch; nil where it says nothing.
    var rightsNotice: String? = nil

    var id: String { key }

    /// Whether this source shows an operable switch RIGHT NOW. PodcastIndex
    /// is only ever asked with a configured key, so without one its row
    /// states that instead of offering a switch that switches nothing.
    ///
    /// The rule lives here, not in the view, because two readers need it and
    /// they must not drift apart: the page decides what to draw, and the
    /// collective action decides what it may touch. A switch nobody can see
    /// must not be flipped, or the person meets an OFF weeks later, when a
    /// key is entered, with nothing in sight that explains it.
    /// Pure, with the one fact it needs handed in, so a witness can drive
    /// both sides of it: on this device a key is configured in the bundle,
    /// and a rule that reads that fact itself could only ever be tested in
    /// the direction that happens to hold here. There is no form that reads
    /// the fact itself: that reader went through the keychain, and it was
    /// the one thing tying this file of data to `Security`. The page hands
    /// the fact in (`SourcesSettingsView`); the fence in
    /// `ExternalSourceFenceTests` holds the file free of it.
    func isSwitchable(podcastIndexConfigured: Bool) -> Bool {
        key != "podcastIndex" || podcastIndexConfigured
    }
}

/// Whether the source a request asks may still speak. A caller hands this
/// question to the network door, which asks it after its waits, right before
/// the request leaves. The door itself knows no source.
typealias StillAllowed = @Sendable () -> Bool

/// The catalogue of foreign sources, as data. A fence holds it against the
/// hosts the code names.
nonisolated enum ExternalSources {
    static let librivox = ExternalSource(
        key: "librivox", group: .catalogs,
        title: "LibriVox",
        effectLine: String(localized: "The LibriVox rows then load nothing new; anything you started stays and keeps playing."),
        staysLine: String(localized: "anything you started stays and keeps playing"),
        hosts: ["librivox.org"],
        storageKey: "librivoxRowsEnabled")

    static let gutenberg = ExternalSource(
        key: "gutenberg", group: .catalogs,
        title: "Project Gutenberg",
        effectLine: String(localized: "The Gutenberg rows then load nothing new; anything you started stays and keeps playing."),
        staysLine: String(localized: "anything you started stays and keeps playing"),
        hosts: ["gutendex.com", "www.gutenberg.org", GutenbergRoute.mirrorHost],
        storageKey: AppStorageKeys.gutenbergSourceEnabled)

    static let internetArchive = ExternalSource(
        key: "internetArchive", group: .catalogs,
        title: "Internet Archive",
        effectLine: String(localized: "Audiobooks, old-time radio, netlabels and 78s then load nothing new; anything you started stays and keeps playing."),
        staysLine: String(localized: "anything you started stays and keeps playing"),
        hosts: ["archive.org"],
        storageKey: "archivePopularEnabled",
        rightsNotice: FreeCatalog.archiveRightsNotice)

    static let jamendo = ExternalSource(
        key: "jamendo", group: .catalogs,
        title: "Jamendo",
        effectLine: String(localized: "The free-music rows then load nothing new; anything you started stays and keeps playing."),
        staysLine: String(localized: "anything you started stays and keeps playing"),
        hosts: ["api.jamendo.com"],
        storageKey: "jamendoRowEnabled")

    static let musopen = ExternalSource(
        key: "musopen", group: .catalogs,
        title: "Musopen (Wikimedia Commons)",
        effectLine: String(localized: "The Musopen rows then load nothing new; anything you started stays and keeps playing."),
        staysLine: String(localized: "anything you started stays and keeps playing"),
        // The same hosts as the station logos: the API and the files of
        // Commons. A source of its own, so the logos and the recordings
        // are switched apart.
        hosts: ["commons.wikimedia.org", "upload.wikimedia.org"],
        storageKey: AppStorageKeys.musopenSourceEnabled,
        rightsNotice: MusopenCatalog.rightsNotice)

    static let podcastIndex = ExternalSource(
        key: "podcastIndex", group: .directories,
        title: "Podcast Index",
        effectLine: String(localized: "The podcast search then finds your own subscriptions. New feeds can still be added by hand."),
        staysLine: String(localized: "your own subscriptions"),
        hosts: ["api.podcastindex.org"],
        storageKey: AppStorageKeys.podcastIndexSourceEnabled)

    static let appleCatalog = ExternalSource(
        key: "appleCatalog", group: .directories,
        title: "Apple Podcasts",
        effectLine: String(localized: "Podcast charts and Apple search results then stay away. Your subscriptions are unaffected."),
        staysLine: String(localized: "Your subscriptions are unaffected."),
        hosts: ["itunes.apple.com"],
        storageKey: "appleCatalogEnabled")

    static let radioBrowser = ExternalSource(
        key: "radioBrowser", group: .directories,
        title: "Radio Browser",
        effectLine: String(localized: "Radio keeps your saved and recently played stations; new ones are no longer found through the catalog."),
        staysLine: String(localized: "Radio keeps your saved and recently played stations"),
        hosts: ["de1.api.radio-browser.info", "all.api.radio-browser.info"],
        // The radio AREA switch was always the answer to exactly this
        // question (it gates the catalog fetches via SourceActivation), so
        // the source REUSES it. A fresh key would have meant two switches
        // for one service, one of them dead.
        storageKey: AppStorageKeys.radioEnabled)

    static let wikimedia = ExternalSource(
        key: "wikimedia", group: .enrichment,
        title: "Wikidata / Wikimedia Commons",
        effectLine: String(localized: "Tiles keep the logos they have; new stations get initials."),
        staysLine: String(localized: "Tiles keep the logos they have"),
        hosts: ["www.wikidata.org", "commons.wikimedia.org", "upload.wikimedia.org",
                "query.wikidata.org"],
        storageKey: "radioLogoChainEnabled")

    static let musicBrainz = ExternalSource(
        key: "musicBrainz", group: .enrichment,
        title: "MusicBrainz / Cover Art Archive",
        effectLine: String(localized: "Artists and albums keep the images they have; new ones stay without."),
        staysLine: String(localized: "Artists and albums keep the images they have"),
        hosts: ["musicbrainz.org", "coverartarchive.org"],
        storageKey: "musicArtistImagesOnline")

    static let lrclib = ExternalSource(
        key: "lrclib", group: .enrichment,
        title: "LRCLIB",
        // Measured (Lyrics.swift `gated`): off hides even already-fetched
        // web lyrics; lyrics the server carries keep showing.
        effectLine: String(localized: "Songs then play without lyrics from the web; even ones already fetched stop showing. Lyrics from your own server stay visible."),
        staysLine: String(localized: "Lyrics from your own server stay visible."),
        hosts: ["lrclib.net"],
        storageKey: "musicLyricsOnlineLookup")

    static let feedArtwork = ExternalSource(
        key: "feedArtwork", group: .enrichment,
        title: String(localized: "Covers from podcast hosts"),
        effectLine: String(localized: "Episode covers already loaded stay; new ones fall back to the show cover."),
        staysLine: String(localized: "Episode covers already loaded stay"),
        // Feed hosts are as many as there are podcasts. This source is the
        // PERMISSION to fetch artwork from wherever a feed points, so it
        // declares no fixed host list; the fence treats feed hosts as
        // belonging to it.
        hosts: [],
        storageKey: AppStorageKeys.feedArtworkSourceEnabled)

    /// Every source, in the order the page shows them: by group, and
    /// inside a group by weight of what one loses.
    static let all: [ExternalSource] = [
        librivox, gutenberg, internetArchive, jamendo, musopen,
        podcastIndex, appleCatalog, radioBrowser,
        wikimedia, musicBrainz, lrclib, feedArtwork,
    ]

    static func source(key: String) -> ExternalSource? {
        all.first { $0.key == key }
    }

    /// The free catalog that answers for a title's id; nil for every other
    /// id.
    static func catalog(ofItemId itemId: String) -> ExternalSource? {
        [(FreeCatalog.librivoxPrefix, librivox), (FreeCatalog.gutenbergPrefix, gutenberg),
         (FreeCatalog.archivePrefix, internetArchive), (FreeCatalog.jamendoPrefix, jamendo),
         (MusopenCatalog.prefix, musopen)].first { itemId.hasPrefix($0.0) }?.1
    }

    /// The sources the collective action may touch: the ones whose switch is
    /// on the page right now. Derived from the one enumeration, never a
    /// second list, so a twelfth source is counted the moment it exists.
    static func switchable(podcastIndexConfigured: Bool) -> [ExternalSource] {
        all.filter { $0.isSwitchable(podcastIndexConfigured: podcastIndexConfigured) }
    }

    /// The collective operation is an ACTION, never a state: it flips the
    /// per-source keys and means nothing afterwards. `note` takes each change
    /// for the other devices (`AppStorageKeys.noteChoice`).
    static func disableAll(defaults: UserDefaults = AppStorageKeys.store, podcastIndexConfigured: Bool,
                           note: (Bool, String) -> Void) {
        for source in switchable(podcastIndexConfigured: podcastIndexConfigured) {
            defaults.set(false, forKey: source.storageKey)
            note(false, source.storageKey)
        }
    }

    /// Is this source allowed to be asked? ONE question, two states. The
    /// third, overriding level (the master) is what produced switches that
    /// said "on" and did nothing.
    static func isAllowed(_ source: ExternalSource,
                          defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        // Through the ONE default-reading place. A literal fallback here is
        // exactly the scattered-defaults class its fence guards against,
        // and the fence caught this line on its first run.
        AppStorageKeys.boolValue(source.storageKey, in: defaults)
    }

    /// The question for a request that waits: are all of these sources still
    /// switched on at the moment it is asked?
    static func still(_ sources: ExternalSource...) -> StillAllowed {
        { sources.allSatisfy { isAllowed($0) } }
    }
}
