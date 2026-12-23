// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// One way to write a duration: "x hr y min" and "y min", in German
/// "x Std. y Min." and "y Min.". Two forms stood side by side before
/// (episodes and the catalogue wrote "x h y min", German "x Std y min").
struct DurationTextTests {
    @Test("the duration is split into hours and minutes, never negative")
    func partsSplitTheMinutes() {
        let cases: [(minutes: Int, hours: Int, rest: Int)] = [(0, 0, 0), (59, 0, 59), (60, 1, 0), (95, 1, 35), (-5, 0, 0)]
        for c in cases {
            let split = DurationText.parts(minutes: c.minutes)
            #expect(split.hours == c.hours && split.minutes == c.rest, "\(c.minutes) min")
        }
    }

    /// The written output on a full hour: "1 Std.", never "1 Std. 0 Min."
    /// (the sleep menu's 60, a wait, a book of exactly two hours).
    @Test("a full hour stands as hours alone, never with zero minutes")
    func aFullHourStandsAlone() {
        for minutes in [60, 120, 180] {
            let length = DurationText.length(minutes: minutes)
            #expect(length == DurationText.hours(minutes / 60), "\(minutes) min as \(length)")
            #expect(!length.contains(" 0 "), "\(length)")
            let left = DurationText.remaining(minutes: minutes)
            #expect(!left.contains(" 0 "), "\(left)")
        }
        #expect(DurationText.length(minutes: 61).contains(" 1 "), "one minute past the hour stays written")
        #expect(DurationText.length(seconds: 7_200) == DurationText.hours(2))
        // The unit itself, in any language: two hours never read like two
        // minutes, so the hour form carries an hour unit, not a minute one.
        #expect(DurationText.length(minutes: 120) != DurationText.length(minutes: 2))
        #expect(DurationText.remaining(minutes: 120) != DurationText.remaining(minutes: 2))
        #expect(DurationText.hours(2) != DurationText.length(minutes: 2))
    }

    @Test("the line under the title names what ends: book, episode, collection, album; a song only its remaining time")
    func theRemainingLineNamesWhatEnds() {
        #expect(RemainingLine.form(isMusic: false, isPodcast: false, hasParts: false, chapterCount: 12) == .book)
        // A book in parts the app names itself ("Part 2 of 40").
        #expect(RemainingLine.form(isMusic: false, isPodcast: false, hasParts: false, chapterCount: 40,
                                   partsAreFallback: true) == .bookInParts)
        #expect(RemainingLine.form(isMusic: false, isPodcast: true, hasParts: false, chapterCount: 4) == .episode)
        #expect(RemainingLine.form(isMusic: false, isPodcast: false, hasParts: true, chapterCount: 30) == .collection)
        #expect(RemainingLine.form(isMusic: true, isPodcast: false, hasParts: false, chapterCount: 9) == .album)
        #expect(RemainingLine.form(isMusic: true, isPodcast: false, hasParts: false, chapterCount: 1) == .song)
    }

    @Test("every form of the line is in the built app in German and English, the one that says ends without what in neither",
          arguments: [("%@ in chapter · book ends %@", "%@ im Kapitel · Buch endet %@"),
                      ("%@ in part · book ends %@", "%@ im Teil · Buch endet %@"),
                      ("%@ in chapter · episode ends %@", "%@ im Kapitel · Folge endet %@"),
                      ("%@ in part · collection ends %@", "%@ im Teil · Sammlung endet %@"),
                      ("%@ · album ends %@", "%@ · Album endet %@"),
                      ("%@ in chapter · ends %@", "-"), ("%@ · ends %@", "-")])
    func theCatalogCarriesEveryForm(key: String, german: String) throws {
        let bundle = try #require(Bundle.main.path(forResource: "de", ofType: "lproj").flatMap(Bundle.init(path:)))
        #expect(bundle.localizedString(forKey: key, value: "-", table: "Localizable") == german)
    }

    @Test("a German duration has the one form, each unit with its period")
    func theGermanForms() {
        #expect(CountPluralTests.said("%lld hr %lld min", "de", 1, 35) == "1 Std. 35 Min.")
        #expect(CountPluralTests.said("%lld min", "de", 35) == "35 Min.")
        #expect(CountPluralTests.said("%lld hr", "de", 2) == "2 Std.")
        #expect(CountPluralTests.said("%lld hr %lld min left", "de", 1, 35) == "noch 1 Std. 35 Min.")
        #expect(CountPluralTests.said("%lld min left", "de", 35) == "noch 35 Min.")
        #expect(CountPluralTests.said("%lld hr left", "de", 2) == "noch 2 Std.")
    }
}
#endif
