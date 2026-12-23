// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// MetricKit's receiver: it measures only behind its gate, sends
    /// nothing, and nothing asks a person to sign in to the App Store.
    @Suite struct MetricFenceTests {
        static let receiver = "Sources/Networking/MetricReceiver.swift"

        /// `first` stands before `then` in the code of the file.
        static func order(_ first: String, _ then: String, _ file: TreeFile) -> [String] {
            guard let before = file.squeezed.range(of: first), let after = file.squeezed.range(of: then) else {
                return ["\(first) or \(then) is gone"]
            }
            return before.upperBound <= after.lowerBound ? [] : ["\(then) stands before \(first)"]
        }

        static func inTheReceiver(_ file: TreeFile) -> [String] {
            let code = file.squeezed
            return ["decision = on ? .open : .closed", "isOn = true subscribe() }"].enumerated().flatMap { index, step in
                index == 0 ? order(step, "guard on else { return }", file) : order("guard on else { return }", step, file)
            } + order("MetricGate.asksTheStore(carriesProfile: carriesProfile)", "await AppTransaction.shared", file)
                + ["URLSession", "HTTP."].filter(code.contains).map { "the receiver sends: \($0)" }
        }

        @Test("the gate decides first: then the switch, the subscription and the store; the receiver sends nothing")
        func theReceiverStandsBehindTheGate() throws {
            let file = try Tree.shared.file(Self.receiver)
            Fence.eachFile([file], offenders: [
                file.replacing("        guard on else { return }\n        isOn = true\n", with: "        isOn = true\n        guard on else { return }\n"),
                file.replacing("        decision = on ? .open : .closed\n        guard on else { return }\n",
                               with: "        guard on else { return }\n        decision = on ? .open : .closed\n"),
                file.replacing("        guard MetricGate.asksTheStore(carriesProfile: carriesProfile) else { return .xcode }\n", with: ""),
                file.appending("\nlet s = URLSession.shared"),
            ], rule: Self.inTheReceiver)
        }

        /// What the app does in one place, and what must stand before it there.
        static let once: [(call: String, path: String, before: String?)] = [
            ("MXMetricManager.shared.add(", receiver, nil),
            ("await AppTransaction.shared", receiver, nil),
            ("MetricRecordsView()", "Sources/Views/DiagnosticsView.swift", "if MetricReceiver.isOn {"),
            ("RadioDiagnostics.compareICYName(", "Sources/Providers/RadioProvider.swift", "if MetricReceiver.isOn {"),
            ("MetricReceiver.startIfAllowed(", "Sources/ViewModels/AppHousekeeping.swift", nil),
        ]

        @Test("the page of the measurements and the check of the radio stand at one place each, behind the gate; no refresh asks for a sign-in")
        func everythingAsksTheGate() throws {
            let files = try Tree.shared.shipped()
            let radio = try files.at("Sources/Providers/RadioProvider.swift")
            Fence.wholeSet(files, offenders: [
                TreeFile(path: "Sources/X.swift", text: "NavigationLink { MetricRecordsView() }"),
                TreeFile(path: "Sources/X.swift", text: "try await AppTransaction.refresh()"),
                radio.replacing("if MetricReceiver.isOn {", with: "do {"),
                radio.appending("\nlet wait = await MetricReceiver.startIfAllowed()"),
            ]) { files in
                Self.once.flatMap { rule -> [String] in
                    let places = files.filter { $0.squeezed.contains(rule.call) }
                    let count = places.reduce(0) { $0 + $1.squeezed.components(separatedBy: rule.call).count - 1 }
                    guard count == 1, let place = places.first, place.path == rule.path else {
                        return ["\(rule.call) stands \(count) times: \(places.map(\.path))"]
                    }
                    return rule.before.map { Self.order($0, rule.call, place) } ?? []
                } + files.filter { $0.squeezed.contains("AppTransaction.refresh") }.map { "\($0.path) asks the person to sign in" }
            }
        }

        static let radio = "Sources/Providers/RadioProvider.swift"

        @Test("a play never waits for the gate: without the check its line says what the gate said, undecided until the start has read")
        func aPlayNeverWaitsForTheGate() throws {
            let files = try Tree.shared.files([Self.radio, Self.receiver])
            let (radio, receiver) = (files[0], files[1])
            Fence.wholeSet(files, offenders: [
                radio.replacing("RADIO icy-check skipped gate=", with: "RADIO icy-check skipped "),
                radio.replacing("        if MetricReceiver.isOn {", with: "        _ = await MetricReceiver.records()\n        if MetricReceiver.isOn {"),
                receiver.replacing("MetricGate.Decision = .undecided", with: "MetricGate.Decision = .closed"),
            ]) { files in
                var found: [String] = []
                for file in files {
                    if file.path == Self.radio {
                        if !file.code.contains(#"RADIO icy-check skipped gate=\(MetricReceiver.decision.rawValue"#) { found.append("a play without the check is silent") }
                        if file.code.contains("await MetricReceiver") { found.append("a play waits for the gate") }
                    } else if !file.squeezed.contains("static var decision: MetricGate.Decision = .undecided") {
                        found.append("the gate says a decision before the start has read")
                    }
                }
                return found
            }
        }
    }
}
