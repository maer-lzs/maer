// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What a music source still needs before it can be asked anything, and the
/// sentence that says it.
///
/// **Measured, which is why this is a rule and not a string.** The test
/// button on the Jellyfin page answered *„Enter server, username and
/// password"* to somebody whose server, username and password were all
/// filled in; what was missing was the source's own switch. The guard behind
/// it had TWO causes (switch off, address empty) and its sentence named
/// THREE other things, of which exactly one was checked.
///
/// The order is the order of the page, so the sentence always names the step
/// the person does NEXT: the address and the account are typed in, and the
/// switch sits above them.
nonisolated enum SourceReadiness: Equatable {
    case address
    /// An address stands in the field, but no server can be read from it:
    /// no host, not even read as https (`ServerAddressSwitch.address(of:)`).
    case unreadableAddress
    case account
    /// The source's OWN switch, the one on this page.
    case switchedOff
    /// The switch is on and the source is still not live: every area it
    /// feeds is switched off, or it feeds none. **This case exists because
    /// the value that decides is COMPOSED** (`tabEnabled && sourceEnabled`,
    /// for some sources plus "does it serve this kind at all"), and a
    /// sentence that named the switch for all of that told people their
    /// switched-on switch was off. What this page owns is resolved; the
    /// rest is left open rather than guessed.
    case noAreaOn
    /// The switch is on, and the source is set to serve no kind at all
    /// (both kinds deselected on its page). No area can help then, so the
    /// area sentence would send the person to the wrong switch.
    case servesNothing

    /// `nil` means the source can be asked. The switch is asked LAST on
    /// purpose: telling somebody to flip a switch while the fields below it
    /// are still empty would send them back down the page.
    /// `sourceEnabled` is the switch on THIS page, `active` the composed
    /// answer the provider hangs on. Both are needed: only their difference
    /// tells the switch apart from everything else that can switch a source
    /// off, and only one of the two may be named in a sentence.
    /// `servesAnything` is whether the source is set to serve at least one
    /// kind. It is asked before the areas, because the liveness gate falls on
    /// an empty set before it ever looks at an area.
    static func missing(active: Bool, sourceEnabled: Bool, servesAnything: Bool,
                        address: String, username: String) -> SourceReadiness? {
        if address.trimmingCharacters(in: .whitespaces).isEmpty { return .address }
        // An address stands, but no server reads from it: named, so the
        // page does not ask for an address the field already holds.
        if ServerAddressSwitch.address(of: address) == nil { return .unreadableAddress }
        if username.trimmingCharacters(in: .whitespaces).isEmpty { return .account }
        if !sourceEnabled { return .switchedOff }
        if !servesAnything { return .servesNothing }
        if !active { return .noAreaOn }
        return nil
    }

    /// Whether the page's test button can even form a request. The SWITCH is
    /// deliberately NOT part of this: a button that refuses without saying
    /// why is worse than one that answers with the reason, so the switch is
    /// answered by a sentence and not by a grey button.
    /// An unreadable address counts as filled for the same reason: the
    /// press answers with its sentence.
    static func fieldsFilled(address: String, username: String) -> Bool {
        let missing = missing(active: true, sourceEnabled: true, servesAnything: true,
                              address: address, username: username)
        return missing == nil || missing == .unreadableAddress
    }

    /// One sentence per cause, each naming what is really missing.
    var sentence: String {
        switch self {
        case .address: return String(localized: "Enter the server address.")
        case .unreadableAddress: return String(localized: "This address cannot be read. Enter it like https://music.example.org.")
        case .account: return String(localized: "Enter your username and password.")
        case .switchedOff: return String(localized: "Turn this source on first: the switch above is off.")
        case .noAreaOn:
            return String(localized: "This source is on, but none of the areas it feeds is switched on.")
        case .servesNothing:
            return String(localized: "This source is on, but it is set to serve neither music nor audiobooks.")
        }
    }
}
