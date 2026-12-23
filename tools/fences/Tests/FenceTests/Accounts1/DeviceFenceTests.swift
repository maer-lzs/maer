// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Whether the app runs on a Mac is one question with one answer, and
    /// the name of this device asks it.
    @Suite struct DeviceFenceTests {
        @Test("only PlatformIdiom asks the system whether the app runs on a Mac")
        func oneQuestionForTheMac() throws {
            let files = try Tree.shared.sources().filter { $0.name != "PlatformScrubber.swift" }
            Fence.eachFile(files, offenders: ["isiOSAppOnMac", "isMacCatalystApp"].map {
                TreeFile(path: "Sources/X.swift", text: "let isMac = ProcessInfo.processInfo.\($0)")
            }) { file in
                ["isiOSAppOnMac", "isMacCatalystApp"].filter(file.code.contains)
            }
        }

        @Test("a surface that names this device takes the one name, not the system's, which calls a Mac an iPad")
        func theSystemsNameIsReadInOnePlace() throws {
            let files = try Tree.shared.sources().filter { $0.name != "DeviceIdentity.swift" }
            Fence.eachFile(files, offenders: [
                TreeFile(path: "Sources/X.swift", text: "let caption = UIDevice.current.name"),
            ]) { file in
                file.code.contains("UIDevice.current.name") ? ["names the device by the system's name"] : []
            }
        }

        @Test("the name of this device asks the one question for the Mac")
        func theNameAsksTheOneQuestion() throws {
            let identity = try Tree.shared.file("Sources/DeviceIdentity.swift")
            Fence.eachFile([identity], offenders: [
                identity.replacing("onMac: PlatformIdiom.isAppOnMac", with: "onMac: false"),
            ]) { file in
                let named = file.squeezed.matches(of: #/name\(system: UIDevice\.current\.name, onMac: ([\w.]+)\)/#).map { String($0.output.1) }
                return named == ["PlatformIdiom.isAppOnMac"] ? [] : ["the name asks \(named)"]
            }
        }
    }
}
