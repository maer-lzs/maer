// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The device name the system hands out reaches the sync code as an
    /// input, the default of a seam, so a test can run two devices. The one
    /// exception is the key-value carrier's fallback for an entry written
    /// without a name.
    @Suite struct DeviceNameSeamFenceTests {
        static let exception = "Sources/Networking/PlaylistCarrier.swift"

        static func rule(_ files: [TreeFile]) -> [String] {
            var found: [String] = []
            var seams = 0
            var exceptions = 0
            for file in files {
                for line in file.code.components(separatedBy: "\n") where line.contains("DeviceIdentity.name") {
                    let squeezed = line.filter { !$0.isWhitespace }
                    if squeezed.contains("@escaping()->String={DeviceIdentity.name}") {
                        seams += 1
                    } else if file.path == exception, squeezed == "staticvardeviceName:String{DeviceIdentity.name}" {
                        exceptions += 1
                    } else {
                        found.append("\(file.path) reads the device name past a seam: \(line.trimmingCharacters(in: .whitespaces))")
                    }
                }
            }
            // The playlist runner, the claim runner and gpodder's caption.
            if seams != 3 { found.append("\(seams) seams take the device name, not 3") }
            if exceptions != 1 { found.append("the exception stands \(exceptions) times, not once") }
            return found
        }

        @Test("the device name is read only as the default of a seam or at the one exception")
        func theDeviceNameIsReadOnlyAtASeam() throws {
            let direct = TreeFile(path: "Sources/X.swift", text: "let name = DeviceIdentity.name")
            let third = TreeFile(path: "Sources/X.swift", text: "init(n: @escaping () -> String = { DeviceIdentity.name }) {}")
            let gone = TreeFile(path: Self.exception, text: "import Foundation")
            try Fence.wholeSet(Tree.shared.sources(), offenders: [direct, third, gone], rule: Self.rule)
        }
    }
}
