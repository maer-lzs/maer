// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import CoreGraphics
import ImageIO
import os
@testable import Maer

/// The negative cache poisoned itself. A transport failure was
/// written down as "this station has no logo" and held for 14 days, so ONE
/// disturbed phase (the RB outage on 03.08.) wiped every logo. These tests
/// fence the rule: only a clean run that found nothing may be booked.
struct RadioLogoCacheTests {
    @Test("a failed fetch is not a finding — only a clean no-hit may be booked")
    func failureIsNotANegative() throws {
        // The rule as a pure decision, so it holds independently of the network.
        let logo = try #require(URL(string: "https://logo.example/a.png"))
        #expect(RadioLogoService.booking(.failed("wikidata-search")) == .skip(stage: "wikidata-search"))
        #expect(RadioLogoService.booking(.noHit) == .store(nil, commonsFile: nil))
        #expect(RadioLogoService.booking(.hit(logo, commonsFile: "A.png", stage: "p154"))
                == .store(logo, commonsFile: "A.png"))
    }

    /// A wide word mark as numbers: DLF Kultur's logo measures 960×110. At
    /// the portrait width of 400 the render's short side lands at 46 px and
    /// the gate rejects it; at the width the logos ask it clears the gate.
    @Test("the requested width keeps wide wordmark logos above the gate")
    func requestedWidthClearsTheGate() {
        func shortSide(renderWidth: Int, logoW: Double, logoH: Double) -> Int {
            Int(Double(renderWidth) * min(logoW, logoH) / max(logoW, logoH))
        }
        #expect(!RadioFaviconGate.acceptable(
            pixelWidth: 400, pixelHeight: shortSide(renderWidth: 400, logoW: 960, logoH: 110)))
        let asked = RadioLogoService.commonsWidth
        #expect(RadioFaviconGate.acceptable(
            pixelWidth: asked, pixelHeight: shortSide(renderWidth: asked, logoW: 960, logoH: 110)))
        // The address carries the width.
        let url = ArtistPortraitLookup.commonsThumbURL(fileName: "X.svg", width: asked)
        #expect(url?.query?.contains("width=\(asked)") == true)
    }
}
#endif

// MARK: - A verdict holds only under its gate

struct RadioLogoGateVersioningTests {
    /// The SRF 1 case: the chain delivers (463 px), but a NO stored under
    /// the 64 px gate blocked the retry, so a threshold change never reached
    /// the device. The same class as the baked-in width, for verdicts
    /// instead of URLs.
    @Test("the gate signature derives from the thresholds, no hand-kept counter")
    func signatureFollowsTheThresholds() {
        let signature = RadioLogoService.gateSignature
        #expect(signature.contains("\(RadioFaviconGate.minSide)"))
        #expect(signature.contains("\(RadioFaviconGate.touchIconMinSide)"))
        // A changed threshold changes the signature with it, so no version
        // has to be bumped by hand (the 400 to 800 width change missed one).
        #expect(signature == "\(RadioFaviconGate.minSide)-\(RadioFaviconGate.touchIconMinSide)-no:\(RadioLogoService.noRule)")
    }

    /// The rule of a no is read off the booking: today only a clean no-hit
    /// books one, a run without an address and a failure do not.
    @Test("the rule of a stored no names the outcomes that book one")
    func theRuleOfANoIsReadOffTheBooking() {
        #expect(RadioLogoService.noRule == "noHit")
        for kind in RadioLogoService.OutcomeKind.allCases {
            #expect(kind.sample.kind == kind, "the sample of \(kind) is another kind")
        }
    }

    /// A no stored before a run without an address stopped booking one says
    /// nothing under today's rule: it opens once; a found logo stays.
    @Test("a no stored under the rule before is open again, a found logo stays")
    func aNoOfTheRuleBeforeOpensOnce() {
        let suite = "radio-logo-rule-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let before = "\(RadioFaviconGate.minSide)-\(RadioFaviconGate.touchIconMinSide)"
        let now = Date().timeIntervalSince1970
        Artwork.Memo.remember("radio|no", value: nil, until: now + 86_400, under: before, now: now, defaults: defaults)
        Artwork.Memo.remember("radio|yes", value: "https://logo.test/a.png", until: nil, under: before, now: now,
                              defaults: defaults)
        let answers = Artwork.Memo.answers(prefix: "radio|", under: RadioLogoService.gateSignature, defaults: defaults)
        #expect(answers["no"] == nil, "a no of the rule before still blocks the chain")
        #expect(answers["yes"] != nil, "a found logo was dropped with the old rule")
    }
}

// MARK: - The generated data is the first stage

struct RadioLogoDataTests {
    @Test("the table carries FILE NAMES, never finished URLs")
    func storesFileNamesOnly() throws {
        try #require(!RadioLogoData.commonsFiles.isEmpty, "the table is empty: the loop below would prove nothing")
        // No entry is a URL; a URL would bake the width in again.
        for (_, file) in RadioLogoData.commonsFiles {
            #expect(!file.contains("http"))
            #expect(!file.contains("width="))
        }
    }

    @Test("core stations are answered without the network")
    func coreStationsResolveOffline() {
        // Samples from the DACH cores, each bound to its station object.
        // They are why the table exists: the device does not run the chain
        // for them.
        let hits = ["SWR3", "WDR 2", "Ö3", "1LIVE"]
            .compactMap { RadioLogoData.commonsFile(forName: $0) }
        #expect(hits.count >= 3, "the heads of the core families are missing from the table")
        #expect(RadioLogoData.commonsFile(forName: "Ein Sender ohne Eintrag") == nil)
    }

    /// Family stage of the table: a variant name carries the family
    /// head's mark. Measured 12/122 initial-showing core stations covered,
    /// 0 false heads. The guards ARE the test surface.
    @Test("the head of a family covers its variants; an entry of its own wins; only at a word boundary")
    func familyHeadCoversVariants() {
        // The variant has no own entry. The family mark answers. The fence
        // rides on a family whose mark is an SVG and scales; a 256×37 raster
        // entry can never render and would fall at the quality gate.
        #expect(RadioLogoData.commonsFile(forName: "SWR3 Elchradio") == nil)
        let head = RadioLogoData.commonsFile(forName: "SWR3")
        #expect(head?.lowercased().hasSuffix(".svg") == true)
        #expect(RadioLogoService.curatedFile(forName: "SWR3 Elchradio") == head)
        // An OWN entry always wins (the DLF-Kultur guard, by order):
        #expect(RadioLogoService.curatedFile(forName: "Deutschlandfunk Kultur")
                == RadioLogoData.commonsFile(forName: "Deutschlandfunk Kultur"))
        // The two stations carry their house's square mark, not the word
        // mark their object declares.
        #expect(RadioLogoData.commonsFile(forName: "Deutschlandfunk") == "Deutschlandfunk Logo klein.png")
        #expect(RadioLogoData.commonsFile(forName: "Deutschlandfunk Kultur") == "Deutschlandfunk Kultur Logo klein.png")
        // Word boundary: a name CONTINUING the head in the same word is no kin.
        #expect(RadioLogoService.curatedFile(forName: "SWR3X") == nil)
        // No head, no answer.
        #expect(RadioLogoService.curatedFile(forName: "Völlig Unbekannt 9000") == nil)
        // The gate corpse itself stays OUT: bigFM has no table entry any
        // more, so the healed sibling favicon is visible again.
        #expect(RadioLogoData.commonsFile(forName: "bigFM") == nil)
        #expect(RadioLogoService.curatedFile(forName: "bigFM Deutsch Rap") == nil)
    }

    /// The display re-opens the decision. An undersized stored
    /// positive discards immediately, a dead address after TWO consecutive
    /// load failures; one failure is never a verdict, success clears strikes.
    @Test @MainActor func displayReDecision() async {
        // The stored results live in the door's directory under `radio|`.
        func write(_ entries: [String: String], to defaults: UserDefaults) {
            for (id, url) in entries {
                Artwork.Memo.remember("radio|" + id, value: url, until: nil, defaults: defaults)
            }
        }
        func read(_ defaults: UserDefaults) -> [String: Artwork.Memo.Entry] {
            Artwork.Memo.entries(prefix: "radio|", defaults: defaults)
        }
        let suite = "radio-logo-redecide-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let id = "radio:rb:redecide-\(UUID().uuidString)"
        write([id: "https://dead.example/v5.176/icon.png"], to: defaults)

        // First failure: entry stays (Negativ-Cache-Regel one level up).
        #expect(!RadioLogoService.registerDisplayFailure(stationID: id, defaults: defaults))
        #expect(read(defaults)[id] != nil)
        // A success in between clears the strike …
        RadioLogoService.clearDisplayStrikes(stationID: id, defaults: defaults)
        #expect(!RadioLogoService.registerDisplayFailure(stationID: id, defaults: defaults))
        #expect(read(defaults)[id] != nil, "strikes must be consecutive")
        // … two consecutive failures discard, re-opening the chain.
        #expect(RadioLogoService.registerDisplayFailure(stationID: id, defaults: defaults))
        #expect(read(defaults)[id] == nil)

        // Undersized: deterministic, discards on the first look.
        let small = "radio:rb:small-\(UUID().uuidString)"
        write([small: "https://x.example/apple-icon-57x57.png"], to: defaults)
        #expect(RadioLogoService.discardStoredEntry(stationID: small, defaults: defaults))
        #expect(read(defaults)[small] == nil)
    }
}

// MARK: - Bundesliga streams

struct RadioLogoBundesligaTests {

    /// BOTH Bundesliga families carry the Bundesliga logo, through ONE
    /// curated entry that the prefix rule in `curatedFile` hands to both.
    /// The tiles are named "Fußball-Bundesliga: Spiel 1" and
    /// "Fußball-Bundesliga 2: Spiel 1". A second entry would be a second
    /// truth for the same assignment. No radio station object carries this
    /// logo, so the entry stands in belegt.json as the one entry without a
    /// binding.
    @Test("one entry carries both Bundesliga families")
    func oneEntryCarriesBothFamilies() {
        let expected = "Bundesliga logo.svg"
        #expect(RadioLogoData.commonsFile(forName: "Fußball-Bundesliga") == expected)
        for name in ["Fußball-Bundesliga: Spiel 1",
                     "Fußball-Bundesliga: Konferenz",
                     "Fußball-Bundesliga 2: Spiel 1",
                     "Fußball-Bundesliga 2: Konferenz"] {
            #expect(RadioLogoService.curatedFile(forName: name) == expected,
                    "\(name) does not inherit the Bundesliga logo")
        }
    }

    /// The prefix rule is not "happens to start alike": the rest MUST begin
    /// at a word boundary (a text match carries no meaning, measured on
    /// laut.fm names).
    @Test("a continued word does NOT inherit")
    func aContinuedWordIsNoFamily() {
        #expect(RadioLogoService.curatedFile(forName: "Fußball-Bundesligahasser") == nil)
    }

    /// The entry must pass the tile gate. Checkable on the data is the one
    /// condition under which it ALWAYS holds: MediaWiki never upscales a
    /// raster, an SVG renders at every width. A raster here would need a
    /// network measurement, and that belongs in the generator
    /// (`renders_at_tile_size`), not in the fence.
    @Test("the entry cannot die at the gate")
    func theEntryCannotBeAGateCorpse() {
        let file = RadioLogoData.commonsFile(forName: "Fußball-Bundesliga")
        #expect(file?.lowercased().hasSuffix(".svg") == true,
                "a raster can fall at the gate; only an SVG renders at every width")
    }
}

/// The booking probe: reachable is not usable. Every chain stage runs its
/// answer through the SAME probe before a positive is written down, so an
/// error page with status 200 or an undersized stamp can no longer become
/// a stored "logo" that the display then refuses forever.
struct RadioLogoBookingProbeTests {
    private func pngData(width: Int, height: Int) -> Data {
        let ctx = CGContext(data: nil, width: width, height: height,
                            bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        CGImageDestinationFinalize(dest)
        return data as Data
    }

    @Test("a body that is no image never books, whatever the status said")
    func nonImageBodiesAreRefused() {
        let softErrorPage = Data("<html><body>Not found</body></html>".utf8)
        #expect(!RadioLogoLookup.usableLogo(softErrorPage))
        #expect(!RadioLogoLookup.usableLogo(Data()))
    }

    @Test("the probe applies the display's own floor, so booking and showing agree")
    func theGateDecides() {
        // 57 px is the classic touch-icon stock and clears the floor of 48;
        // a 20 px stamp is exactly what the display would refuse later.
        #expect(RadioLogoLookup.usableLogo(pngData(width: 57, height: 57)))
        #expect(!RadioLogoLookup.usableLogo(pngData(width: 20, height: 20)))
    }

    @Test("the pixel reading is exact, not a decode guess")
    func pixelReadingIsExact() {
        let pixels = ImageProbe.pixels(in:pngData(width: 100, height: 60))
        #expect(pixels?.width == 100)
        #expect(pixels?.height == 60)
    }
}

/// A refusal is not a finding. Before this rule every non-2xx below 500
/// became a clean "no logo" and was booked for the whole negative span, so
/// a throttled or blocking host took a station's logo away for two weeks.
/// The rule is pure; the second witness runs the WHOLE chain over a fake
/// host and reads the store, so the rule cannot drift from the booking.
struct RadioLogoRefusalTests {
    @Test("only a real not-there is a clean no; a refusal and a server error say nothing")
    func theStatusRule() {
        #expect(RadioLogoService.fetchResult(forStatus: 404) == .empty)
        #expect(RadioLogoService.fetchResult(forStatus: 410) == .empty)
        for refused in [401, 403, 429] {
            #expect(RadioLogoService.fetchResult(forStatus: refused) == .failed, "\(refused) is a refusal, not a no")
        }
        for server in [500, 502, 503] {
            #expect(RadioLogoService.fetchResult(forStatus: server) == .failed, "\(server) says nothing about the station")
        }
        #expect(RadioLogoService.fetchResult(forStatus: 400) == .failed)
    }

    /// A host that answers every question with the one status it was given.
    private actor Host {
        let status: Int
        private(set) var asked = 0
        init(status: Int) { self.status = status }
        func answer(_ request: URLRequest) -> (Data, HTTPURLResponse?) {
            asked += 1
            return (Data(), HTTPURLResponse(url: request.url!, statusCode: status,
                                            httpVersion: nil, headerFields: nil))
        }
    }

    @Test("over the carrier: a 404 books a no, a 429 and a 500 book nothing", .ownStores)
    @MainActor func aRefusalLeavesNoNegativeMemo() async throws {
        let defaults = try #require(OwnStores.current).defaults
        try #require(AppStorageKeys.radioLogoChainEnabledValue, "the precondition: the chain is switched on")

        func run(status: Int, station: String,
                 homepage: String? = "https://www.radio.test/") async -> (booked: Bool, asked: Int) {
            let host = Host(status: status)
            let service = RadioLogoService(wire: { await host.answer($0) })
            // A one-word name the curated table does not know, with a
            // homepage, so every stage runs and a clean no is one.
            _ = await service.logoURL(stationID: station, name: "Zzzunknownwave", homepage: homepage, stream: nil)
            // The store lists its entries without the namespace prefix.
            let entry = Artwork.Memo.entries(prefix: "radio|", defaults: defaults)[station]
            return (entry != nil, await host.asked)
        }
        // 404 first: it proves the chain reaches the host and the booking,
        // so the two legs after it cannot pass by never getting there.
        let notThere = await run(status: 404, station: "s404")
        #expect(notThere.asked > 0, "the chain must have asked the host")
        #expect(notThere.booked, "a clean not-there is booked as a no")
        let throttled = await run(status: 429, station: "s429")
        #expect(throttled.asked > 0)
        #expect(!throttled.booked, "a refusal leaves no negative memo")
        let broken = await run(status: 500, station: "s500")
        #expect(broken.asked > 0)
        #expect(!broken.booked, "a server error leaves no negative memo")
        // Without homepage and stream the stages that need an address do
        // not run: Wikidata is asked, and its clean not-there is no no.
        let unaddressed = await run(status: 404, station: "s-none", homepage: nil)
        #expect(unaddressed.asked > 0, "the chain did not ask Wikidata")
        #expect(!unaddressed.booked, "a run without an address booked a no")
    }

    @Test("over the carrier: a logo the chain finds is kept for good and answers the next look without a question; with the switch off nothing is asked", .ownStores)
    @MainActor func aFoundLogoIsKept() async throws {
        let stores = try #require(OwnStores.current)
        let html = #"<html><head><link rel="apple-touch-icon" sizes="512x512" href="https://file.radio.test/icon.png"></head></html>"#
        let site = Site(page: 200, root: 200, rootHTML: html, icon: png(side: 512))
        func look() async -> URL? {
            await RadioLogoService(wire: { await site.answer($0) })
                .logoURL(stationID: "found", name: "Zzzunknownwave", homepage: "https://www.radio.test/", stream: nil)
        }
        stores.defaults.set(false, forKey: AppStorageKeys.radioLogoChainEnabled)
        #expect(await look() == nil)
        #expect(await site.asked.isEmpty, "the chain ran with its switch off")
        stores.defaults.set(true, forKey: AppStorageKeys.radioLogoChainEnabled)
        #expect(await look()?.absoluteString == "https://file.radio.test/icon.png")
        let entry = try #require(Artwork.Memo.entries(prefix: "radio|", defaults: stores.defaults)["found"], "the found logo was not kept")
        #expect(entry.value == "https://file.radio.test/icon.png" && entry.until == nil, "kept as \(entry)")
        // A new service on the same store, as after a restart of the app.
        let asked = await site.asked.count
        #expect(await look()?.absoluteString == "https://file.radio.test/icon.png")
        #expect(await site.asked.count == asked, "a kept logo asked the net again")
    }

    @Test("a run without homepage and stream writes down nothing and says so")
    func aRunWithoutAnAddressKeepsNothing() async {
        #expect(RadioLogoService.booking(.unaddressed) == .keep)
        let host = Host(status: 404)
        let service = RadioLogoService(wire: { await host.answer($0) }, suite: "radio-logo-none-\(UUID().uuidString)")
        let said = await service.auditChain(name: "Zzzunknownwave", homepage: nil, stream: nil)
        #expect(said == "OHNE ADRESSE (Homepage und Stream fehlen)", "\(said)")
    }

    /// The switch promises that new stations get initials: an address of
    /// its hosts is not handed out, from the table or from the store, unless
    /// the picture already stands on this device.
    @Test("with the Wikimedia switch off no address of its hosts is handed out to load; a logo on the device stays, and one of the station's own site too")
    @MainActor func theSwitchHoldsTheTableToo() async throws {
        let suite = "radio-logo-off-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        // A file of its own, so no picture another case left answers here.
        let stored = "Witness \(UUID().uuidString).svg"
        let storedURL = try #require(ArtistPortraitLookup.commonsThumbURL(fileName: stored, width: RadioLogoService.commonsWidth))
        let curatedFile = try #require(RadioLogoService.curatedFile(forName: "Deutschlandfunk"))
        let curated = try #require(ArtistPortraitLookup.commonsThumbURL(fileName: curatedFile, width: RadioLogoService.commonsWidth))
        defer {
            defaults.removePersistentDomain(forName: suite)
            ImageCache.shared.invalidate(url: storedURL)
        }
        try #require(!Artwork.holds(curated), "the precondition: no picture of the table's address on this device")
        let now = Date().timeIntervalSince1970
        for (id, value) in [("commons", "commons:" + stored), ("site", "https://www.radio.test/icon.png")] {
            Artwork.Memo.remember("radio|" + id, value: value, until: nil,
                                  under: RadioLogoService.gateSignature, now: now, defaults: defaults)
        }
        let host = Host(status: 404)
        // The switch of this case alone: the app's own is shared with the
        // cases that run beside this one.
        let on = OSAllocatedUnfairLock(initialState: true)
        let service = RadioLogoService(wire: { await host.answer($0) }, suite: suite, switchOn: { on.withLock { $0 } })
        func asks(_ id: String, _ name: String) async -> URL? {
            await service.logoURL(stationID: id, name: name, homepage: nil, stream: nil)
        }

        #expect(await asks("dlf", "Deutschlandfunk") == curated, "with the switch on the table answers")
        #expect(await asks("commons", "Zzzunknownwave") == storedURL)

        on.withLock { $0 = false }
        #expect(await asks("dlf", "Deutschlandfunk") == nil, "the table's address was handed out with the switch off")
        #expect(await asks("commons", "Zzzunknownwave") == nil, "a stored address was handed out with the switch off")
        #expect(await asks("site", "Zzzunknownwave")?.host == "www.radio.test", "the station's own icon is not Wikimedia's")
        try #require(ImageCache.shared.testPlaceInCache(Data([1]), for: storedURL))
        #expect(await asks("commons", "Zzzunknownwave") == storedURL, "a logo already on the device went")
        #expect(await host.asked == 0, "the chain ran")
    }

    @Test("a catalog icon on a Wikimedia host passes the same switch")
    @MainActor func aCatalogIconOnWikimediaPassesTheSwitch() throws {
        let theirs = try #require(URL(string: "https://upload.wikimedia.org/wikipedia/commons/\(UUID().uuidString).png"))
        let own = try #require(URL(string: "https://www.radio.test/icon.png"))
        #expect(!RadioLogoService.mayLoad(theirs, switchOn: false) && RadioLogoService.mayLoad(own, switchOn: false))
        #expect(RadioLogoService.mayLoad(theirs, switchOn: true))
    }

    /// The player's colour, the lock screen and the car ask the source.
    @Test("with the switch off the radio source names no cover on a Wikimedia host, and keeps the station's own", .ownStores)
    @MainActor func theSourceNamesNoWikimediaCover() throws {
        let theirs = "https://upload.wikimedia.org/wikipedia/commons/\(UUID().uuidString).png", own = "https://www.radio.test/icon.png"
        let provider = RadioProvider(defaults: AppStorageKeys.store)
        provider.remember([
            RadioStation(id: "radio:rb:theirs", name: "Theirs", streamURL: "https://stream.example/a", faviconURL: theirs),
            RadioStation(id: "radio:rb:own", name: "Own", streamURL: "https://stream.example/b", faviconURL: own),
        ])
        AppStorageKeys.set(true, for: AppStorageKeys.radioLogoChainEnabled)
        #expect(provider.coverURL(forItemId: "radio:rb:theirs")?.absoluteString == theirs, "the precondition: with the switch on the icon is named")
        AppStorageKeys.set(false, for: AppStorageKeys.radioLogoChainEnabled)
        #expect(provider.coverURL(forItemId: "radio:rb:theirs") == nil, "the player asks a Wikimedia host with the switch off")
        #expect(provider.largeCoverURL(forItemId: "radio:rb:theirs") == nil, "the large cover goes past the switch")
        #expect(provider.coverURL(forItemId: "radio:rb:own")?.absoluteString == own, "the station's own icon is not Wikimedia's")
    }

    @Test("every load of a catalog icon asks the switch", .needsTheSources)
    func theCatalogIconsAskTheSwitch() throws {
        let artwork = try FetchAnswerTests.squeezedSource("Sources/Views/Radio/RadioArtwork.swift")
        #expect(artwork.contains("let url = url.flatMap { RadioLogoService.mayLoad($0) ? $0 : nil } if let url, let loaded = await Artwork.loaded(for: url)"),
                "a tile loads the catalog's icon past the switch")
        #expect(artwork.contains("static func iconURL(of station: RadioStation) -> URL? { station.faviconURL.flatMap { URL(string: $0) }.flatMap { RadioLogoService.mayLoad($0) ? $0 : nil } }"),
                "the icon's address for a colour goes past the switch")
        #expect(artwork.contains("?? iconURL(of: station) }"), "the logo falls back on the icon past the switch")
        let card = try FetchAnswerTests.squeezedSource("Sources/Views/Radio/RadioComponents.swift")
        #expect(card.contains("let url = await RadioArtwork.logoURL(of: station)") && card.contains("await colorLoader.load(from: url)"),
                "the card's colour loads the catalog's icon past the switch")
        let ground = try FetchAnswerTests.squeezedSource("Sources/Views/CoverGround.swift")
        #expect(ground.contains("await loader.load(from: RadioArtwork.iconURL(of: station)) await loader.load(from: RadioArtwork.logoURL(of: station))")
                && !ground.contains("faviconURL"), "the colour of a station's page loads the catalog's icon past the switch")
    }

    @Test("two tiles of one station that stand at once run one chain", .ownStores)
    @MainActor func twoTilesOfOneStationRunOneChain() async throws {
        try #require(AppStorageKeys.radioLogoChainEnabledValue, "the precondition: the chain is switched on")
        let homepage = "https://www.radio.test/"
        // One tile alone, outside any stay: what one chain asks.
        let alone = Host(status: 404)
        let one = RadioLogoService(wire: { await alone.answer($0) })
        _ = await one.logoURL(stationID: "alone", name: "Zzzunknownwave", homepage: homepage, stream: nil)
        let once = await alone.asked
        try #require(once > 0, "the precondition: the chain asks the host")
        // Two tiles of one station wait out their stay on a clock the case
        // moves, and the host answers only once a chain stands at it. The
        // station has an address, so its "none" is kept: a second tile that
        // wakes only after the first chain finds the answer, as in the app.
        let both = TwoTilesAskOnceTests.HeldHost(status: 404), pace = TileDwellTests.HandPace()
        let shared = RadioLogoService(wire: { await both.answer($0) })
        let tiles = (0..<2).map { _ in
            Task {
                await TileDwell.standing(pace: pace.pace) {
                    _ = await shared.logoURL(stationID: "twice", name: "Zzzunknownwave", homepage: homepage, stream: nil)
                }
            }
        }
        await eventually("both tiles stand at once") { pace.waits.count == 2 }
        #expect(both.asked == 0, "a tile asked before its stay")
        pace.advance(to: TileDwell.lookup)
        await eventually("a chain stands at the host") { both.asked > 0 }
        for _ in 0..<100 { await Task.yield() }
        both.open()
        for tile in tiles { await tile.value }
        let asked = both.asked
        #expect(asked == once, "two tiles ran two chains: \(asked) questions, one chain asks \(once)")
    }

    @Test("the root of the host is the address without a path, a page at the root has none")
    func theRootOfTheHost() {
        let deep = URL(string: "https://www.radio.test/webradio/deutschrap?x=1#top")!
        #expect(RadioLogoLookup.rootPageURL(of: deep)?.absoluteString == "https://www.radio.test/")
        for root in ["https://www.radio.test", "https://www.radio.test/"] {
            #expect(RadioLogoLookup.rootPageURL(of: URL(string: root)!) == nil, "\(root) is asked twice")
        }
        #expect(RadioLogoLookup.rootPageURL(of: URL(string: "https://www.radio.test/?stream=1")!)?.absoluteString
                == "https://www.radio.test/")
    }

    /// A site whose station page refuses while its root page declares an
    /// icon on another host; everything else is not there.
    private actor Site {
        let page: Int
        let root: Int
        let rootHTML: String
        let icon: Data
        private(set) var asked: [String] = []
        init(page: Int, root: Int, rootHTML: String, icon: Data) {
            self.page = page
            self.root = root
            self.rootHTML = rootHTML
            self.icon = icon
        }
        func answer(_ request: URLRequest) -> (Data, HTTPURLResponse?) {
            let url = request.url!
            asked.append(url.absoluteString)
            func reply(_ status: Int, _ body: Data = Data()) -> (Data, HTTPURLResponse?) {
                (body, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
            }
            switch (url.host, url.path) {
            case ("www.radio.test", "/webradio/deutschrap"): return reply(page)
            case ("www.radio.test", "/"): return reply(root, Data(rootHTML.utf8))
            case ("file.radio.test", "/icon.png"): return reply(200, icon)
            default: return reply(404)
            }
        }
    }

    private func png(side: Int) -> Data {
        let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        CGImageDestinationFinalize(dest)
        return data as Data
    }

    /// The station page refuses (403) and the root of the same host
    /// declares an icon: the logo comes from the root. A refusing root, or
    /// one without an icon, leaves the refusal as it was: nothing booked.
    @Test("a page that refuses takes the icon of the root of the same host, and a refusal stays without a finding")
    func aRefusingPageTakesTheIconOfItsRoot() async {
        let declared = #"<html><head><link rel="apple-touch-icon" sizes="512x512" href="https://file.radio.test/icon.png"></head></html>"#
        let icon = png(side: 512)
        #expect(RadioLogoLookup.usableLogo(icon), "the precondition: the icon clears the gate")
        let homepage = "https://www.radio.test/webradio/deutschrap"
        func audit(page: Int, root: Int, html: String) async -> (said: String, asked: [String]) {
            let site = Site(page: page, root: root, rootHTML: html, icon: icon)
            let service = RadioLogoService(wire: { await site.answer($0) }, suite: "radio-logo-root-\(UUID().uuidString)")
            let said = await service.auditChain(name: "Zzzunknownwave Rap", homepage: homepage, stream: nil)
            return (said, await site.asked)
        }
        let taken = await audit(page: 403, root: 200, html: declared)
        #expect(taken.said == "TREFFER stufe=wurzel datei=https://file.radio.test/icon.png", "\(taken.said)")
        #expect(taken.asked.contains("https://www.radio.test/webradio/deutschrap"), "the chain never asked the page")
        let refused = await audit(page: 403, root: 403, html: declared)
        #expect(refused.said == "FEHLSCHLAG stufe=homepage", "a refusing root: \(refused.said)")
        let bare = await audit(page: 403, root: 200, html: "<html></html>")
        #expect(bare.said == "FEHLSCHLAG stufe=homepage", "a root without an icon books a no: \(bare.said)")
        let open = await audit(page: 200, root: 200, html: declared)
        #expect(!open.asked.contains("https://www.radio.test/"), "a page that answers asks the root: \(open.asked)")
        // A page that names nothing asks the root too; a host that asked
        // for a pause or fails is not asked once more.
        for gone in [404, 410] {
            let found = await audit(page: gone, root: 200, html: declared)
            #expect(found.said == "TREFFER stufe=wurzel datei=https://file.radio.test/icon.png", "\(gone): \(found.said)")
        }
        for quiet in [429, 503] {
            let held = await audit(page: quiet, root: 200, html: declared)
            #expect(held.said == "FEHLSCHLAG stufe=homepage", "\(quiet): \(held.said)")
            #expect(!held.asked.contains("https://www.radio.test/"), "\(quiet) asks the root: \(held.asked)")
        }
    }

    /// When the root is asked, by the page's status alone.
    @Test("the root is asked after a refusal and after not found, not after a pause, a server error and no answer")
    func whenTheRootIsAsked() {
        let table: [(Int?, Bool)] = [(401, true), (403, true), (404, true), (410, true),
                                     (429, false), (500, false), (503, false), (200, false), (nil, false)]
        for (status, asks) in table {
            #expect(RadioLogoLookup.asksRoot(afterPageStatus: status) == asks, "\(String(describing: status))")
        }
    }

    /// A family's site whose catalog search names a kin entry with the
    /// site as its homepage; everything else is not there.
    private actor StreamSite {
        let search: Data
        let page: Data
        let icon: Data
        private(set) var asked: [String] = []
        init(search: Data, page: Data, icon: Data) {
            self.search = search
            self.page = page
            self.icon = icon
        }
        func answer(_ request: URLRequest) -> (Data, HTTPURLResponse?) {
            let url = request.url!
            asked.append(url.absoluteString)
            func reply(_ status: Int, _ body: Data = Data()) -> (Data, HTTPURLResponse?) {
                (body, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
            }
            if url.path == "/json/stations/search" { return reply(200, search) }
            switch (url.host, url.path) {
            case ("www.bigfm.test", "/"): return reply(200, page)
            case ("file.bigfm.test", "/icon.png"): return reply(200, icon)
            default: return reply(404)
            }
        }
    }

    /// A station without a homepage whose stream runs on the family's site
    /// takes the site's icon through the kin entry; a stream elsewhere asks
    /// no site and stays without a finding.
    @Test("a station without a homepage reaches the site of its stream through a kin entry, a stream elsewhere does not")
    func aStationWithoutAHomepageReachesTheSiteOfItsStream() async {
        let declared = #"<html><head><link rel="apple-touch-icon" sizes="512x512" href="https://file.bigfm.test/icon.png"></head></html>"#
        let search = #"[{"stationuuid":"a","name":"bigFM Oldschool Rap & Hip-Hop","url":"https://streams.bigfm.test/x","favicon":"","homepage":"https://www.bigfm.test/","votes":40}]"#
        let icon = png(side: 512)
        func audit(stream: String) async -> (said: String, asked: [String]) {
            let site = StreamSite(search: Data(search.utf8), page: Data(declared.utf8), icon: icon)
            let service = RadioLogoService(wire: { await site.answer($0) }, suite: "radio-logo-stream-\(UUID().uuidString)")
            let said = await service.auditChain(name: "bigFM Oldschool Rap", homepage: nil, stream: stream)
            return (said, await site.asked)
        }
        let lent = await audit(stream: "https://streams.bigfm.test/bigfm-oldschool-128-mp3")
        #expect(lent.said == "TREFFER stufe=homepage datei=https://file.bigfm.test/icon.png", "\(lent.said)")
        #expect(lent.asked.contains("https://www.bigfm.test/"), "the site of the kin entry was never asked: \(lent.asked)")
        let elsewhere = await audit(stream: "https://sc2.flamebox.test/bigfm-hd")
        #expect(elsewhere.said == "KEIN TREFFER (alle Stufen sauber durchlaufen)", "\(elsewhere.said)")
        #expect(!elsewhere.asked.contains("https://www.bigfm.test/"), "a stream elsewhere asked the site: \(elsewhere.asked)")
    }

    /// A search answer that cannot be read is a failure of the chain, not a
    /// clean no: the run books nothing and the next look tries again. Both
    /// places that read the search say so.
    @Test("an unreadable search answer fails the chain where the homepage is lent and where siblings are asked")
    func anUnreadableSearchFailsTheChain() async {
        let broken = Data("<html>busy</html>".utf8)
        let icon = png(side: 512)
        func audit(homepage: String?, stream: String) async -> String {
            let site = StreamSite(search: broken, page: Data("<html></html>".utf8), icon: icon)
            let service = RadioLogoService(wire: { await site.answer($0) }, suite: "radio-logo-broken-\(UUID().uuidString)")
            return await service.auditChain(name: "bigFM Oldschool Rap", homepage: homepage, stream: stream)
        }
        let lent = await audit(homepage: nil, stream: "https://streams.bigfm.test/x")
        #expect(lent == "FEHLSCHLAG stufe=lent-homepage", "\(lent)")
        let siblings = await audit(homepage: "https://www.other.test/", stream: "https://streams.bigfm.test/x")
        #expect(siblings == "FEHLSCHLAG stufe=siblings", "\(siblings)")
    }

    /// The step that lends a homepage and the sibling stage search the
    /// same terms; one chain asks each search once and shares its answer.
    @Test("one chain asks each search of the catalog once")
    func oneChainAsksEachSearchOnce() async {
        let search = #"[{"stationuuid":"a","name":"bigFM Oldschool Rap & Hip-Hop","url":"https://streams.bigfm.test/x","favicon":"","homepage":"https://www.bigfm.test/","votes":40}]"#
        let site = StreamSite(search: Data(search.utf8), page: Data("<html></html>".utf8), icon: png(side: 512))
        let service = RadioLogoService(wire: { await site.answer($0) }, suite: "radio-logo-once-\(UUID().uuidString)")
        let said = await service.auditChain(name: "bigFM Oldschool Rap", homepage: nil,
                                            stream: "https://streams.bigfm.test/x")
        let searches = await site.asked.filter { $0.contains("/json/stations/search") }
        #expect(said == "KEIN TREFFER (alle Stufen sauber durchlaufen)", "the chain did not run through: \(said)")
        #expect(searches.count == Set(searches).count, "a search asked twice: \(searches)")
    }
}

