// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import CoreGraphics
@testable import Maer

/// What the car costs: the server is asked again only when the sources or
/// the playing title change, a picture goes to a row in the size the car
/// asks, and the player's speed has one subscription per player.
struct CarPlayCostTests {
    private func car() throws -> String {
        try FetchAnswerTests.squeezedSource("Sources/CarPlay/CarPlaySceneDelegate.swift")
    }

    // MARK: The server's answers across rebuilds

    @Test("play and pause rebuild from the device; a new source, a new title or a failure ask the server")
    func theServerIsAskedOnlyOnAChange() {
        let key = CarPlayRebuild.FetchKey(sources: 3, playing: "li_a")
        #expect(!CarPlayRebuild.refetches(last: key, now: key, lastFailed: false),
                "every play and pause asks the server again")
        #expect(CarPlayRebuild.refetches(last: key, now: .init(sources: 4, playing: "li_a"), lastFailed: false))
        #expect(CarPlayRebuild.refetches(last: key, now: .init(sources: 3, playing: "li_b"), lastFailed: false))
        #expect(CarPlayRebuild.refetches(last: key, now: key, lastFailed: true), "a failed answer stands until the title changes")
        #expect(CarPlayRebuild.refetches(last: nil, now: key, lastFailed: false))
    }

    @Test("the rebuild keeps the server's answers by the rule, the page a person opens asks anew", .needsTheSources)
    func theRebuildAsksTheRule() throws {
        let code = try car()
        let rebuild = code.components(separatedBy: "private func rebuild() async {").dropFirst().first?
            .components(separatedBy: "private func tabLayout").first ?? ""
        #expect(rebuild.contains("CarPlayRebuild.refetches(last:"), "the rebuild clears the server's answers every time")
        #expect(!rebuild.contains("recentAnswer = nil coversAsked"), "the recent albums are asked again on every rebuild")
        #expect(code.contains("playlistsAnswer"), "the server's playlists are asked again on every rebuild")
    }

    // MARK: The size of a row's picture

    @Test("a row's picture fits the car's size in proportion and is never enlarged")
    func aPictureFitsTheRow() {
        let maximum = CGSize(width: 44, height: 44)
        #expect(CarPlayRebuild.fitted(CGSize(width: 400, height: 400), within: maximum) == CGSize(width: 44, height: 44),
                "a picture goes to the car in its own size")
        #expect(CarPlayRebuild.fitted(CGSize(width: 100, height: 50), within: maximum) == CGSize(width: 44, height: 22))
        #expect(CarPlayRebuild.fitted(CGSize(width: 20, height: 30), within: maximum) == CGSize(width: 20, height: 30))
        #expect(CarPlayRebuild.fitted(.zero, within: maximum) == .zero)
    }

    @Test("every row's picture goes through the car's size", .needsTheSources)
    func everyRowAsksTheSize() throws {
        let code = try car()
        #expect(code.contains("CPListItem.maximumImageSize"), "nobody asks the size a row's picture may have")
        let rows = code.components(separatedBy: "CPListItem(").dropFirst()
        let withPicture = rows.filter { $0.prefix(200).contains("image: ") }
        let fitted = withPicture.filter { $0.prefix(200).contains("image: Self.rowImage(") || $0.prefix(200).contains("image: rowImage(") }
        #expect(withPicture.count == fitted.count, "\(withPicture.count - fitted.count) rows hand their picture over in its own size")
    }

    // MARK: The player's speed

    @Test("the speed is subscribed anew only for another player")
    func oneSubscriptionPerPlayer() {
        let a = NSObject()
        let b = NSObject()
        #expect(!CarPlayRebuild.resubscribes(current: ObjectIdentifier(a), new: ObjectIdentifier(a)),
                "every change of the title or the orders subscribes the speed anew")
        #expect(CarPlayRebuild.resubscribes(current: ObjectIdentifier(a), new: ObjectIdentifier(b)))
        #expect(CarPlayRebuild.resubscribes(current: ObjectIdentifier(a), new: nil))
        #expect(CarPlayRebuild.resubscribes(current: nil, new: ObjectIdentifier(b)))
        withExtendedLifetime((a, b)) {}
    }

    @Test("the player's extras update once per signal", .needsTheSources)
    func theExtrasUpdateOnce() throws {
        let code = try car()
        #expect(code.contains("CarPlayRebuild.resubscribes(current:"), "the speed is subscribed anew on every signal")
        #expect(code.contains(".dropFirst()"), "a new subscription fires at once beside the signal's own update")
    }
}
#endif
