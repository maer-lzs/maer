// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import OSLog
import Testing
import UIKit
@testable import Maer

/// The drawn cover of a Musopen recording: a field whose colour belongs to
/// the composer, the same on every device, with the composer and the work
/// large on it in white. A recording without a composer shows its work.
/// The tile, the page and the player draw the same cover.
struct MusopenCoverArtTests {
    /// Composers of the stock (55 counted on 23.11.2026), their names as the
    /// source writes them; Beethoven was violet on violet before.
    static let composers = [
        "Ludwig van Beethoven", "Johann Sebastian Bach", "Wolfgang Amadeus Mozart", "Frédéric Chopin",
        "Johannes Brahms", "Franz Schubert", "Antonín Dvořák", "Pyotr Ilyich Tchaikovsky", "Giuseppe Verdi",
        "Felix Mendelssohn", "Robert Schumann", "Franz Liszt", "Claude Debussy", "Edvard Grieg", "Joseph Haydn",
        "George Frideric Handel", "Antonio Vivaldi", "Erik Satie", "Sergei Rachmaninoff", "Modest Mussorgsky",
        "Richard Wagner", "Gioachino Rossini", "Giacomo Puccini", "Georges Bizet", "Camille Saint-Saëns",
        "Maurice Ravel", "Edward Elgar", "Gustav Holst", "Johann Strauss II", "Johann Pachelbel", "Isaac Albeniz",
        "Gabriel Fauré", "Bedřich Smetana", "Jean Sibelius", "Gustav Mahler", "Anton Bruckner", "Hector Berlioz",
        "Carl Maria von Weber", "Niccolò Paganini", "Domenico Scarlatti", "Arcangelo Corelli", "Henry Purcell",
        "Georg Philipp Telemann", "Christoph Willibald Gluck", "Luigi Boccherini", "Muzio Clementi",
        "Nikolai Rimsky-Korsakov", "Alexander Borodin", "Enrique Granados", "Manuel de Falla", "Scott Joplin",
        "Gaetano Donizetti", "Vincenzo Bellini", "Jacques Offenbach", "Charles Gounod",
    ]

    @Test("a composer has one place of Goethe's circle and one cover, the same on every device and in every spelling")
    func onePlacePerComposer() {
        let mozart = MusopenCoverArt.art(composer: "Wolfgang Amadeus Mozart")
        // The source names one composer in several ways; the family name decides.
        for spelling in ["Mozart", "Mozart, Wolfgang Amadeus", "  wolfgang amadeus MOZART "] {
            #expect(MusopenCoverArt.art(composer: spelling) == mozart, "\(spelling)")
        }
        #expect(MusopenCoverArt.art(composer: nil) == MusopenCoverArt.art(composer: ""))
        #expect(MusopenCoverArt.goethePairs.count == 3)
        // Each pair stands roughly opposite on the circle.
        for pair in MusopenCoverArt.goethePairs {
            let apart = abs(pair.first - pair.second).truncatingRemainder(dividingBy: 360)
            #expect(min(apart, 360 - apart) >= 150, "\(pair)")
        }
        // The rule's place is the one its hue names (`GoetheCircleTests`).
        for name in Self.composers {
            let art = MusopenCoverArt.art(composer: name)
            #expect(GoetheCircleTests.place(ofHue: art.start[2]) == art.place, "\(name)")
            #expect(MusopenCoverArt.hue(place: art.place) == art.start[2])
        }
    }

    @Test("the two ends of every composer and of every place stand apart, the diagonal does not pass through grey, the text keeps 4.5:1")
    func colourRules() {
        for name in Self.composers + GoetheCircleTests.representatives.values.sorted() + ["", "x"] {
            let art = MusopenCoverArt.art(composer: name)
            let start = art.stops.first!, end = art.stops.last!
            #expect(MusopenCoverArt.distance(start, end) >= 0.18, "\(name): the two colours lie too close")
            #expect(abs(art.start[0] - art.end[0]) >= MusopenCoverArt.lightnessStep - 0.001, "\(name)")
            // Round the circle: every stop keeps colour, none is grey.
            for stop in art.stops {
                let lab = MusopenCoverArt.oklab(rgb: stop)
                #expect(sqrt(lab[1] * lab[1] + lab[2] * lab[2]) >= 0.04, "\(name): a stop is grey \(stop)")
            }
            // The text over the first half of the diagonal.
            let text = art.darkText ? MusopenCoverArt.darkText : [1, 1, 1]
            for stop in art.stops.prefix(art.stops.count / 2 + 1) {
                #expect(MusopenCoverArt.contrast(text, stop) >= 4.5, "\(name): text \(art.darkText ? "dark" : "white") on \(stop)")
            }
        }
        // The instrument: opposites of one lightness are far apart, a colour from itself not at all.
        #expect(MusopenCoverArt.distance([0.5, 0.2, 0.5], [0.5, 0.2, 0.5]) < 0.0001)
        #expect(MusopenCoverArt.contrast([1, 1, 1], [0, 0, 0]) > 20)
        #expect(MusopenCoverArt.letterOpacity > 0.1 && MusopenCoverArt.letterOpacity < 0.5, "the letter is no shade")
    }

    @Test("the initial is the family name's first letter, else the work's")
    func initial() {
        #expect(MusopenCoverArt.initial(composer: "Wolfgang Amadeus Mozart", title: "1st violin B 02") == "M")
        #expect(MusopenCoverArt.initial(composer: "Frédéric Chopin", title: "x") == "C")
        #expect(MusopenCoverArt.initial(composer: "dvořák", title: "x") == "D")
        #expect(MusopenCoverArt.initial(composer: nil, title: "nocturne") == "N")
        #expect(MusopenCoverArt.initial(composer: "  ", title: "") == "")
    }

    @Test("the composer above the work; without a composer the work alone")
    func lines() {
        let both = MusopenCoverArt.lines(title: "1st violin B 02", composer: "Wolfgang Amadeus Mozart")
        #expect(both.composer == "Wolfgang Amadeus Mozart")
        #expect(both.work == "1st violin B 02")
        let alone = MusopenCoverArt.lines(title: "Nocturne Op. 9 No. 2", composer: "  ")
        #expect(alone.composer == nil)
        #expect(alone.work == "Nocturne Op. 9 No. 2")
        #expect(MusopenCoverArt.applies(to: MusopenCatalog.prefix + "1"))
        #expect(!MusopenCoverArt.applies(to: FreeCatalog.archivePrefix + "x"))
    }

    @Test("a recording's cover is the drawn address of its title and composer, and no other source gets one")
    func theAddressIsDrawn() throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let provider = FreeCatalogProvider(ablage: Ablage(directory: own.url))
        let item = try #require(provider.remember(recording: MusopenSourceTests.recording))
        let drawn = try #require(provider.coverURL(forItemId: item.id).flatMap(DrawnCover.parts(of:)), "a recording has no drawn cover")
        #expect(drawn.title == item.title && drawn.composer == item.author)
        let work = try #require(provider.remember(gutenberg: GutenbergMusicTests.book(900_123)))
        #expect(provider.coverURL(forItemId: work.id).flatMap(DrawnCover.parts(of:)) == nil)
    }

    /// A long work shrinks to the picture: broken off, two works that differ
    /// only in their last word would have the same cover.
    @Test("the drawing carries the composer and the whole work, however long")
    func theDrawingCarriesItsText() throws {
        func drawn(_ title: String, _ composer: String?) throws -> Data {
            try #require(DrawnCoverRenderer.jpeg(for: DrawnCover.url(title: title, composer: composer)))
        }
        // The first pictures after a start of the simulator can come without
        // what the graphics service has not built yet. It has settled once
        // two pictures of one cover are the same.
        var settled = false
        for _ in 0..<10 where !settled {
            settled = try drawn("Ballade", "Chopin") == drawn("Ballade", "Chopin")
        }
        #expect(settled, "the precondition: one cover, one picture")
        // Two names of one family share the colours and the initial.
        #expect(MusopenCoverArt.art(composer: "Mozart") == MusopenCoverArt.art(composer: "Wolfgang Amadeus Mozart"))
        #expect(try drawn("Ballade", "Mozart") != drawn("Ballade", "Wolfgang Amadeus Mozart"), "the composer is not on the cover")
        let long = String(repeating: "Symphony in C minor, ", count: 6)
        #expect(try drawn(long + "one", "Chopin") != drawn(long + "two", "Chopin"), "a long work breaks off")
    }

    /// The rendered cover in grey, 0 to 1, row by row from the top.
    private static func grey(_ title: String, _ composer: String?) throws -> [Double] {
        let data = try #require(DrawnCoverRenderer.jpeg(for: DrawnCover.url(title: title, composer: composer)))
        let picture = try #require(UIImage(data: data)?.cgImage)
        let side = Int(DrawnCoverRenderer.side)
        let context = try #require(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                                             space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(picture, in: CGRect(x: 0, y: 0, width: side, height: side))
        let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        return (0..<side * side).map { Double(bytes[$0]) / 255 }
    }

    @Test("the text is dark on a light field and light on a dark one", arguments: [true, false])
    func theTextStandsOutFromItsField(light: Bool) throws {
        let composer = try #require(Self.composers.first { MusopenCoverArt.art(composer: $0).darkText == light })
        let field = try Self.grey("", composer), written = try Self.grey("IIII", composer)
        // Only what clearly changed; the noise of the JPEG along the edges
        // may fall the other way.
        let changes = zip(field, written).map { $1 - $0 }.filter { abs($0) > 0.2 }
        #expect(changes.count > 100, "\(composer): no text to be seen")
        let wrong = changes.count { light ? $0 > 0 : $0 < 0 }
        #expect(wrong * 50 < changes.count, "\(composer): the text has the brightness of its field")
    }

    /// Without a composer the initial comes from the work, and the colours
    /// stay the same.
    @Test("the initial stands large in the lower corner")
    func theInitialIsDrawn() throws {
        let side = Int(DrawnCoverRenderer.side)
        let one = try Self.grey("I", nil), other = try Self.grey("M", nil)
        let changed = (side * 6 / 10..<side).flatMap { y in (side * 6 / 10..<side).map { y * side + $0 } }
            .filter { abs(one[$0] - other[$0]) > 0.05 }
        #expect(changed.count > 100, "the lower corner shows no initial")
    }

    @Test("the drawn cover is drawn in one place: the renderer behind its address", .needsTheSources)
    func oneCover() throws {
        // No view decides by itself which recording gets the drawing.
        var drawers: [String] = []
        for file in ProjectFileIntegrityTests.sourceFiles() {
            let text = SyncContractFenceTests.stripped(try SourceTree.text(file))
            let count = text.components(separatedBy: "MusopenCover(").count - 1
            if count > 0 { drawers.append("\(file.lastPathComponent): \(count)") }
        }
        #expect(drawers == ["MusopenViews.swift: 1"], "a view draws the cover itself: \(drawers)")
    }

    /// The callers swallow the throw; without a line the missing cover had
    /// no trace.
    @Test("a drawn cover that does not render throws and leaves a line with its title")
    func aCoverThatDoesNotRenderSaysSo() async throws {
        let title = "Unrendered \(UUID().uuidString)"
        let since = Date()
        await #expect(throws: URLError.self) {
            _ = try await Artwork.bytes(from: DrawnCover.url(title: title, composer: nil), draw: { _ in nil })
        }
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        let lines = try store.getEntries(at: store.position(date: since)).compactMap { $0 as? OSLogEntryLog }
            .filter { $0.subsystem == AppLogSubsystem.value && $0.composedMessage == "COVER drawn not rendered: title=\(title)" }
        #expect(lines.count == 1 && lines.first?.level == .error, "the missing cover leaves no trace")
    }

    /// Every rule of the drawn cover has a caller in the app: a rule nobody
    /// calls describes a cover nobody draws. Read by name, so a call of
    /// another function of the same name counts too; the limit, named.
    @Test("every rule of the drawn cover has a caller", .needsTheSources)
    func everyRuleHasACaller() throws {
        let rules = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Models/MusopenCoverArt.swift"))
        let names = rules.matches(of: #/static func ([A-Za-z]+)/#).map { String($0.1) }
        #expect(names.count > 10, "the precondition: the rules were read, \(names.count)")
        let sources = ProjectFileIntegrityTests.sourceTexts().map(\.text).joined(separator: "\n")
        let uncalled = names.filter { sources.components(separatedBy: "\($0)(").count - 1 < 2 }
        #expect(uncalled.isEmpty, "a rule without a caller: \(uncalled)")
    }
}
#endif
