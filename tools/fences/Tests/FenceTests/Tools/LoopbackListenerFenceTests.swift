// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import TreeReader

extension SourceFences {
    /// Every loopback server of the witnesses listens through the one listener,
    /// which binds 127.0.0.1 alone. Bound to every address, the port of one
    /// witness can be the port of another, and a request reaches that one.
    @Suite struct LoopbackListenerFenceTests {
        @Test("no witness opens a listener of its own")
        func noListenerOfItsOwn() throws {
            // The one listener itself is the one exception.
            try Fence.eachFile(Tree.shared.files(in: ["MaerTests"]).filter { $0.name != "LoopbackListener.swift" },
                               offenders: [.planted("let l = try NWListener(using: .tcp)", at: "MaerTests/Planted.swift")]) { file in
                file.count(of: "NWListener(") > 0 ? ["opens a listener"] : []
            }
        }
    }
}
