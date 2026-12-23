// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Network
import Synchronization

/// The one listener every loopback server of the witnesses opens: bound to
/// the address the witnesses ask (127.0.0.1) and nowhere else. Bound to
/// every address, the port of one witness could be the port of another
/// listener on IPv4, and a request reached that one (a sign-in answered
/// 401 from 127.0.0.1 while its own server saw no request). A witness that
/// asks `localhost` as a second host reaches it over IPv4 as well.
nonisolated enum LoopbackListener {
    /// `parameters`: plain TCP, or TLS with an identity for a witness about https.
    static func make(_ parameters: NWParameters = .tcp) throws -> NWListener {
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        return try NWListener(using: parameters)
    }
}

/// The connections a loopback host took. A cancelled listener leaves them
/// open, and a request without its answer then outlives its case and takes a
/// place among the few the process loads at a time. The host ends them in
/// its `stop()`.
nonisolated final class OpenConnections: Sendable {
    /// Nil once ended.
    private let held = Mutex<[NWConnection]?>([])

    func hold(_ connection: NWConnection) {
        let late = held.withLock { held in
            held?.append(connection)
            return held == nil
        }
        if late { connection.cancel() }
    }

    /// One that is over is let go.
    func release(_ connection: NWConnection) {
        held.withLock { $0?.removeAll { $0 === connection } }
    }

    /// Ends those under way and goes on taking new ones.
    func drop() {
        let open = held.withLock { held in
            defer { if held != nil { held = [] } }
            return held ?? []
        }
        open.forEach { $0.cancel() }
    }

    /// Ends all, and from now on every new one at once.
    func end() {
        let open = held.withLock { held in
            defer { held = nil }
            return held ?? []
        }
        open.forEach { $0.cancel() }
    }
}
#endif
