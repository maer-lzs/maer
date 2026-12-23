// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The car's stack of templates: the player lies in it at most once, no
/// template goes beyond the limit, and every change ends in a closure.
struct CarPlayStackTests {

    @Test("the player on top stays where it is")
    func thePlayerOnTopStays() {
        #expect(CarPlayLayout.playerMove(playerOnTop: true, playerIndex: 3, depth: 4) == .stay)
        #expect(CarPlayLayout.playerMove(playerOnTop: true, playerIndex: nil, depth: 2) == .stay,
                "the system shows the player without the stack naming it")
        #expect(CarPlayLayout.playerMove(playerOnTop: false, playerIndex: 3, depth: 4) == .stay)
    }

    @Test("if the player lies under a list, the car goes back to it and does not push it anew")
    func thePlayerUnderAListIsGoneBackTo() {
        #expect(CarPlayLayout.playerMove(playerOnTop: false, playerIndex: 3, depth: 5) == .back)
        #expect(CarPlayLayout.playerMove(playerOnTop: false, playerIndex: 1, depth: 3) == .back)
    }

    @Test("if the player is not in the stack, it is pushed as long as there is room")
    func thePlayerOutsideTheStackIsLaidOn() {
        #expect(CarPlayLayout.playerMove(playerOnTop: false, playerIndex: nil, depth: 1) == .push)
        #expect(CarPlayLayout.playerMove(playerOnTop: false, playerIndex: nil, depth: CarPlayLayout.stackLimit - 1) == .push)
    }

    @Test("at the edge of the stack nothing more is pushed, neither the player nor a list")
    func atTheLimitNothingIsLaidOn() {
        #expect(CarPlayLayout.stackLimit == 5, "the tab bar, two levels, the player and its list")
        #expect(CarPlayLayout.playerMove(playerOnTop: false, playerIndex: nil, depth: CarPlayLayout.stackLimit) == .full)
        #expect(CarPlayLayout.mayPush(depth: CarPlayLayout.stackLimit - 1))
        #expect(!CarPlayLayout.mayPush(depth: CarPlayLayout.stackLimit))
        #expect(!CarPlayLayout.mayPush(depth: CarPlayLayout.stackLimit + 1))
    }

    /// The rule reads the stack as it stands, not the way it came to be.
    @Test("three ways to a stack: a second list of the player, a late page above the player, a stray page")
    func threeWaysToAStack() {
        // The tab bar, two levels, the player and its list: a second tap
        // on the player's list button finds the stack full.
        #expect(!CarPlayLayout.mayPush(depth: 5), "a second list of the player goes on as a sixth level")
        // A page that waited for its rows lies over the player, wherever
        // the player stands: the next playing row goes back to it.
        for (index, depth) in [(1, 2 + 1), (2, 4), (3, 5), (1, 5)] {
            #expect(CarPlayLayout.playerMove(playerOnTop: false, playerIndex: index, depth: depth) == .back,
                    "the player at \(index) of \(depth) is laid on again")
        }
        // A stray page without the player is one level more: the player
        // still goes on while there is room, and not beyond it.
        #expect(CarPlayLayout.playerMove(playerOnTop: false, playerIndex: nil, depth: 4) == .push)
        #expect(CarPlayLayout.playerMove(playerOnTop: false, playerIndex: nil, depth: 5) == .full)
        #expect(CarPlayLayout.playerMove(playerOnTop: false, playerIndex: nil, depth: 6) == .full)
    }

    @Test("Equality of two references: none is no match")
    @MainActor
    func theSameObject() {
        let one = NSObject(), other = NSObject()
        #expect(CarPlaySceneDelegate.isSame(one, one))
        #expect(!CarPlaySceneDelegate.isSame(one, other))
        #expect(!CarPlaySceneDelegate.isSame(nil, one) && !CarPlaySceneDelegate.isSame(one, nil) && !CarPlaySceneDelegate.isSame(nil, nil))
    }
}
#endif
