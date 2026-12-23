// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The last step of a change of the car's stack, which a listed stack
    /// never takes: each change reaches its own call of the system and ends
    /// in a closure. Without one the system throws when it refuses a
    /// change, and the app ends in the car; the calls without a closure
    /// still compile.
    @Suite struct CarStackFenceTests {
        private static let door = "Sources/CarPlay/CarStack.swift"
        private static let scene = "Sources/CarPlay/CarPlaySceneDelegate.swift"

        private static let pairs = [
            "case .root(let template): setRootTemplate(template, animated: animated, completion: completion)",
            "case .push(let template): pushTemplate(template, animated: animated, completion: completion)",
            "case .back(let template): pop(to: template, animated: animated, completion: completion)",
            "case .present(let template): presentTemplate(template, animated: animated, completion: completion)",
            "case .dismiss: dismissTemplate(animated: animated, completion: completion)",
        ]

        @Test("each change of the stack reaches its own call of the system, with the closure")
        func eachChangeReachesItsCall() throws {
            let file = try Tree.shared.file(Self.door)
            Fence.eachFile([file], offenders: [
                file.replacing("pushTemplate(template, animated: animated, completion: completion)", with: "pushTemplate(template, animated: animated)"),
                file.replacing("presentTemplate(", with: "pushTemplate("),
                file.replacing("pop(to: template, animated: animated, completion: completion)", with: "popToRootTemplate(animated: animated, completion: completion)"),
            ]) { file in
                Self.pairs.filter { !file.squeezed.contains($0) }.map { "does not stand whole: \($0)" }
            }
        }

        /// A refusal leaves a line in the log: the scene's one closure.
        @Test("every change the scene asks for ends in the closure that logs a refusal")
        func everyChangeIsLogged() throws {
            let file = try Tree.shared.file(Self.scene)
            Fence.eachFile([file], offenders: [
                file.replacing("Self.settled(\"push\")", with: "{ _, _ in }"),
                file.appending("\nstack.change(.dismiss, animated: true, completion: Self.settled(\"another\"))\n"),
                TreeFile(path: file.path, text: "struct Emptied {}"),
            ]) { file in
                let asked = file.squeezed.components(separatedBy: ".change(").count - 1
                let logged = file.squeezed.matches(of: #/\.change\(\.[a-z]+(?:\((?:to: )?[A-Za-z]+\))?, animated: (?:true|false), completion: Self\.settled\("[^"]+"\)\)/#).count
                return (asked == 6 ? [] : ["\(asked) changes of the stack, not 6"])
                    + (logged == asked ? [] : ["\(asked - logged) changes end without the logging closure"])
            }
        }
    }
}
