// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Synchronization
@testable import Maer

/// The small points of the collected slice, one witness each.
@MainActor
struct SammelGruenTests {
    @Test("a resume request is taken by one caller at a time; a second while it runs comes back")
    func resumeTakenOnce() {
        ResumeRequest.release()
        let first = ResumeRequest.take(), second = ResumeRequest.take()
        ResumeRequest.release()
        let third = ResumeRequest.take()
        ResumeRequest.release()
        #expect(first)
        #expect(!second, "two callers ran the same request")
        #expect(third)
    }

    /// The first caller waits inside for its title; a second that comes
    /// meanwhile runs nothing, and the request is free again after the first.
    @Test("a resume request runs once while it waits, and is free again when the wait ended")
    func resumeWhileItWaits() async {
        ResumeRequest.release()
        var runs: [String] = []
        await ResumeRequest.whileTaken {
            runs.append("first")
            await ResumeRequest.whileTaken { runs.append("second") }
        }
        #expect(runs == ["first"], "two callers ran the same request")
        await ResumeRequest.whileTaken { runs.append("third") }
        #expect(runs == ["first", "third"], "the request stays taken after its end")
    }

    @Test("a Gutenberg title with its subtitle after a line break shows only the title on tiles")
    func tileTitle() throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let catalog = FreeCatalogProvider(ablage: Ablage(directory: own.url))
        #expect(FreeCatalog.tileTitle("The Raven\nA Poem in Five Parts") == "The Raven")
        #expect(FreeCatalog.tileTitle("  Plain title ") == "Plain title")
        let book = GutenbergClient.Book(id: 17, title: "The Raven\nA Poem in Five Parts", authors: nil, languages: ["en"],
                                        formats: ["audio/mpeg": "https://www.gutenberg.org/files/17/17-m/17-m-001.mp3"], subjects: nil)
        #expect(catalog.remember(gutenberg: book)?.title == "The Raven")
        // The kept stock, the way of the main rows, too.
        let doc = ArchivePopularDoc(identifier: "gut:17", title: ArchiveStringList(["The Raven\nA Poem in Five Parts"]),
                                    creator: nil, downloads: 1, runtime: nil, licenseurl: nil, year: nil, subject: nil, collection: nil)
        #expect(catalog.remember(popular: doc)?.title == "The Raven", "a tile of the kept stock shows the subtitle")
    }

    @Test("the shorthand fence catches the forms the core found")
    func shorthandForms() {
        for form in ["5b-4", "8f-3", "D-12", "A-591", "P5-2", "G20-2"] {
            #expect(!ProjectFileIntegrityTests.letterShorthands(in: "see \(form) here").isEmpty, "\(form) slips through")
        }
        #expect(ProjectFileIntegrityTests.letterShorthands(in: "UTF-8 and HTTP-2").isEmpty)
    }

    @Test("a service without a catalogue is asked once a day, not once per source")
    func noCatalogOnce() async throws {
        let store = try await CatalogRowStore(connection: SQLiteConnection(path: ":memory:"))
        let asked = Mutex(0)
        let ask: CatalogIndexRun.Ask = { _ in asked.withLock { $0 += 1 }; return .absent }
        await CatalogIndexRun.runIfDue(store: store, ask: ask, sources: CatalogIndexSource.allCases)
        await CatalogIndexRun.runIfDue(store: store, ask: ask, sources: CatalogIndexSource.allCases)
        #expect(asked.withLock { $0 } == 1, "asked \(asked.withLock { $0 }) times")
    }

    @Test("the kept place is written again only when the part or the place moved by five seconds")
    func placeWritesSeldom() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("place-\(UUID().uuidString).sqlite").path
        let places = EstimatedPlace(database: MaerDatabase(path: path))
        places.note("gut:1", track: 2, offset: 10, atMs: 1)
        places.note("gut:1", track: 2, offset: 11, atMs: 2)
        places.note("gut:1", track: 2, offset: 12, atMs: 3)
        #expect(places.writes == 1, "written \(places.writes) times")
        places.note("gut:1", track: 2, offset: 16, atMs: 4)
        places.note("gut:1", track: 3, offset: 0, atMs: 5)
        #expect(places.writes == 3)
    }

    @Test("a player without a store of its own keeps the places in the app's one store")
    func onePlaceStore() {
        #expect(PlayerViewModel(provider: MockProvider(), stats: OwnStats.make()).estimatedPlaces === EstimatedPlace.shared)
    }

    /// Two works start estimated; the reads behind of the first stand still.
    @Test("a start inside a book waits for the reads behind of its own work only", .timeLimit(.minutes(1)))
    func theReadsBehindWaitPerWork() async throws {
        let sizes = [967_056] + Array(repeating: 2_000_000, count: 11)
        let (held, free) = (GutenbergFirstSoundTests.Reads(), GutenbergFirstSoundTests.Reads())
        // Three of its nine stand still: at most four files are read at once,
        // and the fourth place stays for the second work.
        held.holdFrom = 9
        for (index, size) in sizes.enumerated() {
            held.sizes[String(format: "9001-%03d.mp3", index)] = size
            free.sizes[String(format: "9002-%03d.mp3", index)] = size
        }
        let records = [9001: GutenbergFirstSoundTests.record(9001, sizes: sizes), 9002: GutenbergFirstSoundTests.record(9002, sizes: sizes)]
        let own = OwnDefaults()
        defer { own.remove() }
        let works = GutenbergWorks(wire: GutenbergWorks.Wire(
            record: { (records[$0] ?? Data(), 200) },
            duration: { $0.absoluteString.contains("9001") ? await held.read($0) : await free.read($0) }), suiteName: own.suite)
        #expect(try await works.start(number: 9001, atBeginning: true)?.estimated == Set(3..<12), "the first work reads behind")
        #expect(try await works.start(number: 9002, atBeginning: true)?.estimated == Set(3..<12), "the second work reads behind")
        // Returns although the first work's reads stand still.
        #expect(try await works.start(number: 9002, atBeginning: false)?.estimated == [])
        #expect(free.count == 12, "the second work read \(free.count) durations")
        held.open()
        #expect(try await works.start(number: 9001, atBeginning: false)?.estimated == [])
        #expect(held.count == 12, "the first work did not wait for its own reads and read \(held.count)")
    }
}
#endif
