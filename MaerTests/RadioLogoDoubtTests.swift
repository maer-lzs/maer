// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import UIKit
import os
@testable import Maer

/// Which logo a station gets, and when "there is none" may be said.
struct RadioLogoDoubtTests {
    /// A wire with one answer per request. An answer of nil is no answer at
    /// all (transport).
    nonisolated private static func wire(_ answer: @escaping @Sendable (URL) -> (status: Int, body: Data)?) -> RadioLogoService.Wire {
        { request in
            let url = try #require(request.url)
            guard let (status, body) = answer(url) else { throw URLError(.networkConnectionLost) }
            return (body, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
        }
    }

    private static func png(side: Int = 128) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: side, height: side)
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.red.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    nonisolated private static let nobody = Data(#"{"search":[]}"#.utf8)
    nonisolated private static let bare = Data("<html><head></head></html>".utf8)

    nonisolated enum Doubt: String, CaseIterable, Sendable {
        case nothing, root, rootIcon, siblingIcon, wikidataSearch, wikidataEntity
    }

    /// A site and a catalog in which every stage answers "none", and the one
    /// stage of `doubt` gives no answer, or none that reads.
    nonisolated private static func world(_ doubt: Doubt) -> RadioLogoService.Wire {
        wire { url in
            if url.host == "www.wikidata.org" {
                let isEntity = url.path.contains("EntityData")
                switch doubt {
                case .wikidataSearch: return (200, Data("<html>busy</html>".utf8))
                case .wikidataEntity:
                    return (200, isEntity ? Data("<html>busy</html>".utf8)
                        : Data(#"{"search":[{"id":"Q1","label":"Zzzunknownwave"}]}"#.utf8))
                default: return (200, nobody)
                }
            }
            if url.path == "/json/stations/search" {
                guard doubt == .siblingIcon else { return (200, Data("[]".utf8)) }
                return (200, Data(#"[{"stationuuid":"s","name":"Zzzunknownwave","url":"https://s.test/x","favicon":"https://icons.test/a.png","homepage":"https://www.radio.test/live"}]"#.utf8))
            }
            if url.host == "icons.test" { return nil }
            switch url.path {
            case "/live": return (doubt == .root || doubt == .rootIcon ? 404 : 200, bare)
            case "", "/":
                if doubt == .root { return nil }
                return (200, Data(#"<head><link rel="apple-touch-icon" href="/touch.png"></head>"#.utf8))
            case "/touch.png": return nil
            default: return (404, Data())
            }
        }
    }

    @Test("a stage that gave no answer, or none that reads, leaves no clean no", arguments: Doubt.allCases)
    func aDoubtIsNoNo(_ doubt: Doubt) async {
        let service = RadioLogoService(wire: Self.world(doubt), suite: "radio-doubt-\(UUID().uuidString)")
        let said = await service.auditChain(name: "Zzzunknownwave", homepage: "https://www.radio.test/live", stream: nil)
        if doubt == .nothing {
            #expect(said == "KEIN TREFFER (alle Stufen sauber durchlaufen)", "\(said)")
        } else {
            #expect(said.hasPrefix("FEHLSCHLAG"), "\(doubt.rawValue): \(said)")
        }
    }

    /// A wire that writes down which host it was asked for.
    nonisolated private static func noting(_ asked: OSAllocatedUnfairLock<[String]>,
                                           _ wire: @escaping RadioLogoService.Wire) -> RadioLogoService.Wire {
        { request in
            let host = request.url?.host ?? "-"
            asked.withLock { $0.append(host) }
            return try await wire(request)
        }
    }

    @Test("with the radio catalog off no station's name leaves for it and nothing is booked; switched on, it is asked",
          .ownStores, arguments: ["https://www.radio.test/live", nil])
    func theCatalogSwitchHoldsTheChain(_ homepage: String?) async {
        let asked = OSAllocatedUnfairLock(initialState: [String]())
        let on = OSAllocatedUnfairLock(initialState: false)
        let service = RadioLogoService(wire: Self.noting(asked, Self.world(.nothing)), catalogOn: { on.withLock { $0 } })
        func ask() async -> [String] {
            asked.withLock { $0 = [] }
            _ = await service.logoURL(stationID: "one", name: "Zzzunknownwave", homepage: homepage, stream: "https://s.test/x")
            return asked.withLock { $0 }
        }
        let theirs = Set(ExternalSources.radioBrowser.hosts)
        let first = await ask()
        #expect(first.contains("www.wikidata.org"), "the chain did not run: \(first)")
        #expect(theirs.isDisjoint(with: first), "the name went to the catalog that is switched off")
        let stored = Artwork.Memo.answers(prefix: "radio|", under: RadioLogoService.gateSignature)
        #expect(stored.isEmpty, "a run without the catalog was booked")
        #expect(await ask().isEmpty, "the run without a find is repeated at every look")
        on.withLock { $0 = true }
        #expect(await !theirs.isDisjoint(with: ask()), "the station stays without a logo although the catalog is on again")
    }

    @Test("a run under way asks Wikimedia nothing more once its switch is off, and books nothing", .ownStores)
    func aRunUnderWayHearsTheSwitch() async {
        let asked = OSAllocatedUnfairLock(initialState: [String]())
        let on = OSAllocatedUnfairLock(initialState: true)
        let world = Self.world(.nothing)
        let service = RadioLogoService(wire: Self.noting(asked) { request in
            on.withLock { $0 = false }
            return try await world(request)
        }, switchOn: { on.withLock { $0 } })
        _ = await service.logoURL(stationID: "one", name: "Zzzunknownwave", homepage: "https://www.radio.test/live", stream: nil)
        #expect(asked.withLock { $0.filter { $0 == "www.wikidata.org" }.count } == 1, "a second search left with the switch off")
        let stored = Artwork.Memo.answers(prefix: "radio|", under: RadioLogoService.gateSignature)
        #expect(stored.isEmpty, "a run the switch cut short was booked")
    }

    @Test("runs the switch cut short leave no strike: with the switch on again the station is asked", .ownStores)
    func aRunCutShortIsNoStrike() async {
        let asked = OSAllocatedUnfairLock(initialState: [String]())
        let on = OSAllocatedUnfairLock(initialState: true), goesOff = OSAllocatedUnfairLock(initialState: true)
        let world = Self.world(.nothing)
        let service = RadioLogoService(wire: Self.noting(asked) { request in
            if goesOff.withLock({ $0 }) { on.withLock { $0 = false } }
            return try await world(request)
        }, switchOn: { on.withLock { $0 } })
        func ask() async -> Bool {
            on.withLock { $0 = true }
            asked.withLock { $0 = [] }
            _ = await service.logoURL(stationID: "one", name: "Zzzunknownwave", homepage: "https://www.radio.test/live", stream: nil)
            return asked.withLock { !$0.isEmpty }
        }
        for round in 1...3 { #expect(await ask(), "run \(round) was not made") }
        #expect(await service.sessionState().failed.isEmpty, "the switch counts as a failure of the station")
        goesOff.withLock { $0 = false }
        #expect(await ask(), "the station is given up for the session because the switch was off for a moment")
    }

    @Test("a run that went to its end with a doubt is not repeated in the session", .ownStores)
    func aDoubtIsAskedOnce() async {
        let asked = OSAllocatedUnfairLock(initialState: [String]())
        let service = RadioLogoService(wire: Self.noting(asked, Self.world(.siblingIcon)))
        for _ in 0..<2 {
            #expect(await service.logoURL(stationID: "one", name: "Zzzunknownwave",
                                          homepage: "https://www.radio.test/live", stream: nil) == nil)
        }
        #expect(asked.withLock { $0.filter { $0 == "icons.test" }.count } == 1, "the whole chain ran again for a host that is gone")
    }

    @Test("a logo of the table that gave no answer is no dead one: it stands again after the outage", .ownStores)
    func anOutageTakesNoTableLogo() async throws {
        let service = RadioLogoService(wire: Self.wire { url in
            if RadioLogoService.isWikimedia(url) { return nil }
            return (404, Data())
        })
        func ask() async -> URL? {
            await service.logoURL(stationID: "one", name: "Deutschlandfunk", homepage: "https://www.radio.test/", stream: nil)
        }
        let first = await ask()
        let table = try #require(first)
        try #require(RadioLogoService.isWikimedia(table), "the precondition: the table answers first")
        for _ in 0..<2 { await service.noteDisplayFailure(stationID: "one", shown: table) }
        #expect(await ask() == nil, "the chain did not ask the file")
        #expect(await ask() == table, "one outage took the logo for the session")
    }

    @Test("a stage without an answer does not keep a later one from its logo")
    func aLaterStageStillFinds() async {
        let icon = Self.png()
        let service = RadioLogoService(wire: Self.wire { url in
            if url.host == "www.wikidata.org" { return (200, Data("busy".utf8)) }
            if url.path == "/icon.png" { return (200, icon) }
            return (200, Data(#"<head><link rel="apple-touch-icon" href="/icon.png"></head>"#.utf8))
        }, suite: "radio-doubt-\(UUID().uuidString)")
        let said = await service.auditChain(name: "Zzzunknownwave", homepage: "https://www.radio.test/", stream: nil)
        #expect(said.hasPrefix("TREFFER stufe=homepage"), "\(said)")
    }

    /// Two stations of one name, the Spanish one named first; each entity
    /// states its countries as Wikidata does.
    nonisolated private static func namesakes(_ icon: Data) -> RadioLogoService.Wire {
        wire { url in
            if url.host == "www.wikidata.org" {
                func entity(_ id: String, _ file: String, _ countries: [String]) -> Data {
                    let stated = countries.map { #"{"mainsnak":{"datavalue":{"value":{"id":"\#($0)"}}}}"# }.joined(separator: ",")
                    return Data(#"{"entities":{"\#(id)":{"claims":{"P154":[{"mainsnak":{"datavalue":{"value":"\#(file)"}}}],"P17":[\#(stated)]}}}}"#.utf8)
                }
                if url.path.contains("Q100") { return (200, entity("Q100", "Zzzwave FM es.svg", ["Q29", "Q228"])) }
                if url.path.contains("Q200") { return (200, entity("Q200", "Zzzwave FM ro.svg", ["Q218"])) }
                return (200, Data(#"{"search":[{"id":"Q100","label":"Zzzwave FM"},{"id":"Q200","label":"Zzzwave FM"}]}"#.utf8))
            }
            return url.host == "commons.wikimedia.org" ? (200, icon) : (200, bare)
        }
    }

    @Test("of two stations of one name Wikidata gives the logo of the one in the station's country; one abroad gives none, and without a known country the first counts",
          arguments: [("RO", "ro"), ("es", "es"), ("AD", "es"), (nil, "es"), ("", "es"), ("GP", "es"), ("FR", nil)] as [(String?, String?)])
    func aNamesakeAbroadGivesNoLogo(country: String?, logo: String?) async {
        let service = RadioLogoService(wire: Self.namesakes(Self.png()), suite: "radio-doubt-\(UUID().uuidString)")
        let said = await service.auditChain(name: "Zzzwave FM", countryCode: country, homepage: "https://www.radio.test/", stream: nil)
        #expect(said.contains("datei=Zzzwave FM") == (logo != nil), "\(said)")
        if let logo { #expect(said.contains("Zzzwave FM \(logo).svg"), "\(said)") }
    }

    @Test("an entity counts as abroad only where all its countries are known and none is the station's")
    func whatIsAbroad() {
        func abroad(_ countries: [String], _ code: String?) -> Bool {
            let stated = countries.map { #"{"mainsnak":{"datavalue":{"value":{"id":"\#($0)"}}}}"# }.joined(separator: ",")
            let data = Data(#"{"entities":{"Q1":{"claims":{"P17":[\#(stated)]}}}}"#.utf8)
            return RadioLogoLookup.isAbroad(entityData: data, entity: "Q1", countryCode: code)
        }
        #expect(abroad(["Q29"], "RO") && abroad(["Q29", "Q228"], "ro"))
        #expect(!abroad(["Q29", "Q218"], "RO") && !abroad([], "RO") && !abroad(["Q29"], nil) && !abroad(["Q29"], "ZZ"))
        // A state of the past, or a part of a kingdom, is no known country.
        #expect(!abroad(["Q713750"], "DE") && !abroad(["Q29999"], "NL") && !abroad(["Q55"], "NL"))
        #expect(!abroad(["Q142"], "GP"), "an overseas part of a country lies in it")
    }

    @Test("a name of the table counts in its own country; without a known country the name decides")
    func theTableKnowsItsCountries() throws {
        let spanish = try #require(RadioLogoData.commonsFile(forName: "Europa FM"), "the name left the table: choose another one")
        #expect(RadioLogoService.curatedFile(forName: "Europa FM", countryCode: "ES") == spanish)
        #expect(RadioLogoService.curatedFile(forName: "Europa FM", countryCode: nil) == spanish)
        #expect(RadioLogoService.curatedFile(forName: "Europa FM", countryCode: "") == spanish)
        #expect(RadioLogoService.curatedFile(forName: "Europa FM", countryCode: "RO") == nil, "a Romanian station wears the Spanish logo")
        // The head of a family stands for its own country too.
        #expect(RadioLogoService.curatedFile(forName: "SWR3 Elchradio", countryCode: "de") != nil)
        #expect(RadioLogoService.curatedFile(forName: "SWR3 Elchradio", countryCode: "BR") == nil)
        #expect(RadioLogoService.curatedFile(forName: "Ö3", countryCode: "AT") != nil, "a second name of a listed station")
    }

    @Test("a logo of the table that did not load twice in a row gives way to the station's own, and comes back when it serves", .ownStores)
    func aDeadTableLogoGivesWay() async throws {
        try #require(AppStorageKeys.radioLogoChainEnabledValue, "the precondition: the chain is switched on")
        let icon = Self.png()
        let serves = OSAllocatedUnfairLock(initialState: false)
        let service = RadioLogoService(wire: Self.wire { url in
            if url.host == "www.wikidata.org" { return (200, Self.nobody) }
            if RadioLogoService.isWikimedia(url) { return serves.withLock { $0 } ? (200, icon) : (404, Data()) }
            if url.path == "/icon.png" { return (200, icon) }
            return (200, Data(#"<head><link rel="apple-touch-icon" href="/icon.png"></head>"#.utf8))
        })
        func ask(_ id: String) async -> URL? {
            await service.logoURL(stationID: id, name: "Deutschlandfunk", homepage: "https://www.radio.test/", stream: nil)
        }
        let first = await ask("one")
        let table = try #require(first)
        try #require(RadioLogoService.isWikimedia(table), "the precondition: the table answers first")
        await service.noteDisplayFailure(stationID: "one", shown: table)
        await service.noteDisplayed(stationID: "one", shown: table)
        await service.noteDisplayFailure(stationID: "one", shown: table)
        #expect(await ask("one") == table, "one failure at a time counts as two")
        await service.noteDisplayFailure(stationID: "one", shown: table)
        #expect(await ask("one")?.path == "/icon.png", "the letters stay: the dead address is handed out again")
        serves.withLock { $0 = true }
        _ = await service.auditChain(name: "Deutschlandfunk", homepage: nil, stream: nil)
        #expect(await ask("one")?.path == "/icon.png", "the audit changed what it measures")
        #expect(await ask("two") == table, "the file serves again and stays passed over")
        #expect(await ask("one") == table, "the station keeps its substitute although the file serves again")
    }

    @Test("with the Wikimedia switch off the provider hands out no icon of its hosts", .ownStores)
    func theProviderAsksTheSwitch() {
        let own = OwnDefaults()
        defer { own.remove() }
        let provider = RadioProvider(defaults: own.defaults)
        let theirs = "https://upload.wikimedia.org/wikipedia/commons/\(UUID().uuidString).png"
        provider.remember([RadioStation(id: "radio:rb:theirs", name: "A", streamURL: "https://s.test/a", faviconURL: theirs),
                           RadioStation(id: "radio:rb:own", name: "B", streamURL: "https://s.test/b", faviconURL: "https://b.test/i.png")])
        #expect(provider.coverURL(forItemId: "radio:rb:theirs")?.absoluteString == theirs)
        AppStorageKeys.store.set(false, forKey: AppStorageKeys.radioLogoChainEnabled)
        #expect(provider.coverURL(forItemId: "radio:rb:theirs") == nil, "the player loads the icon past the switch")
        #expect(provider.coverURL(forItemId: "radio:rb:own") != nil, "the station's own site is not theirs to hold")
    }

    @Test("an answer that does not read is no missing cover, an empty one is", .ownStores)
    func anUnreadableAnswerBooksNoCover() async {
        let asked = OSAllocatedUnfairLock(initialState: 0)
        let service = RadioArtworkService(lookUp: { request in
            let turn = asked.withLock { count -> Int in
                count += 1
                return count
            }
            let url = try #require(request.url)
            return (Data((turn == 1 ? "<html>sign in</html>" : #"{"recordings":[]}"#).utf8),
                    HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        }, verdict: { _ in .unanswered })
        for _ in 0..<3 { _ = await service.artwork(artist: "Witness Artist", title: "Witness Title") }
        #expect(asked.withLock { $0 } == 2, "the sign-in page was booked as no cover, or the real no was not")
    }
}
#endif
