// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Network

/// One-shot snapshot of the network a download would run over. Not a
/// continuous monitor, just a brief look before a download.
enum NetworkStatus {
    /// Guards against resolving the continuation twice if the path handler
    /// fires more than once before the monitor is cancelled. An actor rather
    /// than lock+flag so access stays cleanly isolated under Swift 6
    /// concurrency checking.
    private actor ResumeGuard {
        private var didResume = false
        func tryResume() -> Bool {
            guard !didResume else { return false }
            didResume = true
            return true
        }
    }

    /// What a download would run over now. A phone's hotspot reaches the
    /// device as Wi-Fi and spends mobile data: the system calls that Wi-Fi
    /// expensive. It does so for the hotspot of an iPhone or iPad, not
    /// surely for a mobile Wi-Fi router.
    enum Path: Sendable, Equatable {
        case wiFi, hotspot, other
    }

    nonisolated static func path(usesWiFi: Bool, isExpensive: Bool) -> Path {
        guard usesWiFi else { return .other }
        return isExpensive ? .hotspot : .wiFi
    }

    /// Whether something may load over this network now without being asked
    /// for: the one question of every automatic download.
    static func mayLoadByItself() async -> Bool { await path() == .wiFi }

    static func path() async -> Path {
        let resumeGuard = ResumeGuard()
        return await withCheckedContinuation { continuation in
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { path in
                Task {
                    if await resumeGuard.tryResume() {
                        continuation.resume(returning: Self.path(usesWiFi: path.usesInterfaceType(.wifi), isExpensive: path.isExpensive))
                        monitor.cancel()
                    }
                }
            }
            // queue because NWPathMonitor starts on a DispatchQueue; the handler hops into a Task at once.
            monitor.start(queue: DispatchQueue.global(qos: .utility))
        }
    }

    /// Detects pure network unreachability (no net, timeout, DNS failure …).
    /// As opposed to real errors like 401 or a broken server format, which must
    /// NOT be mistaken for "offline". The set lives in `NetworkReach` (Models),
    /// which the error sentence asks too.
    static func isOfflineError(_ error: Error) -> Bool {
        // A renewal without an answer is a server not reached.
        if case APIError.accessNotRenewed = error { return true }
        // The Subsonic client says a server not reached in its own word.
        switch error as? SubsonicClient.SubsonicError {
        case .network, .neverSent, .unreached: return true
        default: break
        }
        // So does the Jellyfin client.
        switch error as? JellyfinClient.JellyfinError {
        case .network, .neverSent, .unreached: return true
        default: break
        }
        return NetworkReach.isOffline(error as NSError)
    }
}
