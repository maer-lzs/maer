// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What a device does with what the service answers for a document of the
/// account. One rule for every kind: a document that is lost or does not
/// read is never replaced by what a device can build again by itself. That
/// is less than the document held: subscriptions that wait for a sign-in,
/// the marks of what was removed, statements of a newer build.
nonisolated enum MaerSyncDocumentRule {
    /// What the service answered.
    enum Served: Equatable, Sendable {
        /// It holds no document of this kind.
        case none
        /// It holds one that does not read.
        case unreadable
        case readable(version: String)
    }

    enum Step: Equatable, Sendable {
        /// What the device holds goes out: its copy of the document, or
        /// its own state where the account never had a document.
        case send
        /// Nothing goes out until a document reads again. A device that
        /// still holds a copy brings it back; one alone never starts anew by
        /// itself.
        case hold
        /// What this device holds is laid under the document served, and
        /// both go out: a body still waits to be taken by the service, or
        /// the document was begun again without what the copy holds.
        case join
        /// The document served takes the copy's place.
        case take
    }

    /// `copyRead` says whether what the device holds rests on a document of
    /// the service (read from it, or accepted by it); a body a device wrote
    /// before its first read is no copy. `version` is the one the copy was
    /// last known at, nil when the document went or the version was dropped.
    /// `waits` says whether a body of this device was not taken yet: it is
    /// owed until the service has it, so it joins every document served,
    /// however often another device writes in between. `startsAnew` says that
    /// the person asked for it (`offersANewStart`); no device does by itself.
    static func step(_ served: Served, copyRead: Bool, version: String?, waits: Bool = false, startsAnew: Bool = false) -> Step {
        switch served {
        case .none: return .send
        case .unreadable: return copyRead || startsAnew ? .send : .hold
        case .readable(let now):
            if waits { return .join }
            guard copyRead else { return .take }
            guard let version else { return .join }
            return wentBack(from: version, to: now) ? .join : .take
        }
    }

    /// Whether the person may begin the held kinds anew with what this device
    /// has. A kind is held only once the service served bytes that do not
    /// read, never for want of an answer. The documents of another device do
    /// not end the offer, for that device may be gone for good; the question
    /// names it, so it waits until the other devices were asked for (nil).
    static func offersANewStart(held: Set<String>, otherDevices: Int?) -> Bool {
        !held.isEmpty && otherDevices != nil
    }

    /// Whether a document's version count began again: a service set up
    /// anew, or put back to an earlier day. Versions that are no numbers
    /// have no order.
    static func wentBack(from held: String, to served: String) -> Bool {
        guard let held = Int(held), let served = Int(served) else { return false }
        return served < held
    }
}
