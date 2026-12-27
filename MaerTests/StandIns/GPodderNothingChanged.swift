// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
@testable import Maer

/// A gpodder server of a case answers for every device and says that nothing
/// changed, unless the case gives an answer of its own.
extension GPodderSubscriptionTransport {
    var answersForEveryDevice: Bool { true }
    func subscriptionChanges(since: Int) async throws -> GPodderSubscriptionChanges {
        GPodderSubscriptionChanges(add: [], remove: [], timestamp: Int(Date().timeIntervalSince1970))
    }
    func notKept(add: [String], remove: [String]) async throws -> (add: Set<String>, remove: Set<String>) { ([], []) }
}
#endif
