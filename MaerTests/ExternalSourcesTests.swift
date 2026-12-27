// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import Foundation
@testable import Maer

/// The sources page is only true if it is COMPLETE. The fence
/// holds the enumeration against the host scan of the own network code:
/// if a client talks to a host that no source names, the
/// page has become a lie.
struct ExternalSourcesTests {

    /// The enumeration itself: unique keys, unique
    /// storage keys, every group filled, and the four measured
    /// catalog sources really stand there as catalogs.
    @Test("the enumeration is unambiguous and carries the measured structure")
    func theEnumerationIsSound() {
        let keys = ExternalSources.all.map(\.key)
        #expect(Set(keys).count == keys.count, "doppelte Quellen-Schluessel")
        let storage = ExternalSources.all.map(\.storageKey)
        #expect(Set(storage).count == storage.count, "zwei Quellen teilen einen Speicher-Schluessel")
        for group in ExternalSourceGroup.allCases {
            #expect(ExternalSources.all.contains { $0.group == group },
                    "die Gruppe \(group.rawValue) ist leer")
        }
        for key in ["librivox", "gutenberg", "internetArchive", "jamendo"] {
            #expect(ExternalSources.source(key: key)?.group == .catalogs)
        }
        // Every source says what then applies, in the TWO-PART form: what
        // stops plus what stays. The stays part stands verbatim in the
        // line, so the twelfth source does not forget the form and the
        // two fields do not drift apart.
        for source in ExternalSources.all {
            #expect(!source.effectLine.isEmpty, "\(source.key) sagt nicht, was dann gilt")
            #expect(!source.staysLine.isEmpty, "\(source.key) sagt nicht, was bleibt")
            #expect(source.effectLine.contains(source.staysLine),
                    "\(source.key): der Bleibt-Teil steht nicht in der Wirkungszeile")
        }
    }

    /// Existing choices survive: sources that have a switch today
    /// keep their KEY. A renamed key would silently reset the
    /// stored decision of every user.
    @Test("existing switches keep their keys")
    func existingSwitchesKeepTheirKeys() {
        let erwartet: [String: String] = [
            "librivox": "librivoxRowsEnabled",
            "internetArchive": "archivePopularEnabled",
            "jamendo": "jamendoRowEnabled",
            "appleCatalog": "appleCatalogEnabled",
            "wikimedia": "radioLogoChainEnabled",
            "musicBrainz": "musicArtistImagesOnline",
            "lrclib": "musicLyricsOnlineLookup",
            // The radio AREA switch has always answered exactly
            // the sources question (it gated the catalog fetches) and is
            // reused; a fresh key would have been a second
            // switch for the same service.
            "radioBrowser": "radioEnabled",
        ]
        for (key, storage) in erwartet {
            #expect(ExternalSources.source(key: key)?.storageKey == storage,
                    "\(key) hat seinen Speicher-Schluessel verloren — jede Nutzer-Wahl waere zurueckgesetzt")
        }
    }

    /// The bulk action only touches what the page also SHOWS. Without an
    /// own key the PodcastIndex row carries no switch
    /// (it says instead that without a key nothing is asked), and
    /// an OFF that nobody can see comes back to bite the person only weeks
    /// later, when they enter a key.
    @Test("without a key PodcastIndex stays out of the bulk switch-off")
    func theCollectiveActionSkipsASourceWithoutAnOperableSwitch() throws {
        let ohne = ExternalSources.switchable(podcastIndexConfigured: false)
        let mit = ExternalSources.switchable(podcastIndexConfigured: true)
        #expect(mit.count == ExternalSources.all.count, "mit Schluessel gehoert jede Quelle dazu")
        #expect(ohne.count == ExternalSources.all.count - 1, "ohne Schluessel ist es genau eine weniger")
        #expect(!ohne.contains { $0.key == "podcastIndex" })
        #expect(mit.contains { $0.key == "podcastIndex" })

        // And measured at the store, not only at the list: the key
        // of the skipped source is NOT written.
        let suite = "sammel-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let podcastIndex = try #require(ExternalSources.all.first { $0.key == "podcastIndex" })
        ExternalSources.disableAll(defaults: defaults, podcastIndexConfigured: false, note: { _, _ in })
        #expect(defaults.object(forKey: podcastIndex.storageKey) == nil,
                "die Sammel-Aktion hat einen unsichtbaren Schalter umgelegt")
        for source in ExternalSources.all where source.key != "podcastIndex" {
            #expect(defaults.bool(forKey: source.storageKey) == false,
                    "\(source.key) wurde nicht abgeschaltet")
        }

        var noted: [String: Bool] = [:]
        ExternalSources.disableAll(defaults: defaults, podcastIndexConfigured: true, note: { noted[$1] = $0 })
        #expect(noted.count == ExternalSources.all.count && !noted.values.contains(true), "the other devices hear: \(noted)")
        #expect(defaults.bool(forKey: podcastIndex.storageKey) == false,
                "mit Schluessel gehoert PodcastIndex sehr wohl dazu")
    }

    /// The load-bearing principle as a test: a switched-off source affects
    /// only NEW queries, never the stock. Measured at the store: the
    /// bulk action (the hardest form of switching off) writes
    /// EXCLUSIVELY keys of the enumeration. Favorites, subscriptions,
    /// listening state and every other foreign store stay byte-identical.
    ///
    /// The fact „traegt dieser Bau einen PodcastIndex-Schluessel" is here
    /// an INPUT, not a value the case reads itself. If a witness reads it
    /// itself, it only measures the direction that happens to hold on its machine:
    /// with a key every source moves and it is green, without a
    /// key the rule skips PodcastIndex and the same case turns
    /// red, with the same source text. The promise holds in BOTH directions,
    /// so the case runs both.
    @Test("switching sources off leaves every foreign key untouched",
          arguments: [false, true])
    func disablingSourcesTouchesOnlySourceKeys(podcastIndexConfigured: Bool) throws {
        let suite = "bestand-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }

        // Lay out the stock: the classes from the decision (station objects,
        // subscriptions, listening state) as stand-in values.
        defaults.set(["sender-a", "sender-b"], forKey: "radioFavorites")
        defaults.set("hoerstand", forKey: "listenLog:buch1")
        defaults.set(9.5, forKey: "progress:rss:abc")
        defaults.set(true, forKey: "praemie")
        let vorher = defaults.persistentDomain(forName: suite) ?? [:]

        ExternalSources.disableAll(defaults: defaults,
                                   podcastIndexConfigured: podcastIndexConfigured, note: { _, _ in })

        var nachher = defaults.persistentDomain(forName: suite) ?? [:]
        let quellenSchluessel = Set(ExternalSources.all.map(\.storageKey))
        for key in quellenSchluessel { nachher.removeValue(forKey: key) }
        #expect(Set(nachher.keys) == Set(vorher.keys),
                "die Sammel-Aktion hat fremde Schluessel angefasst: \(Set(nachher.keys).symmetricDifference(Set(vorher.keys)).sorted())")
        // What is switched off is what the page also shows: the skipped source
        // stays untouched, and exactly that is what the neighboring case pins down.
        for source in ExternalSources.switchable(podcastIndexConfigured: podcastIndexConfigured) {
            #expect(!ExternalSources.isAllowed(source, defaults: defaults))
        }
        // And no source key lies in user ownership: the enumeration
        // must never collide with a stock family.
        for key in quellenSchluessel {
            #expect(!key.hasPrefix("progress:") && !key.hasPrefix("listenLog:")
                    && key != "radioFavorites")
        }
    }
}
