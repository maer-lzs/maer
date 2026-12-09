// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI
import WatchKit

/// The measuring app on the watch: four checks, each with its result, and
/// one button that hands all results on as text. Only for TestFlight; it
/// is a project of its own and never part of Mär's build.
@main
struct WatchProbeApp: App {
    var body: some Scene {
        WindowGroup { ProbeView() }
    }
}

struct ProbeView: View {
    @AppStorage("server") private var server = ""
    @AppStorage("stream") private var stream = Probes.defaultStream
    @AppStorage("feed") private var feed = Probes.defaultFeed
    @State private var results: [String: String] = [:]
    @State private var running: String?

    private let rows = [
        ("alone", "1 Server, watch alone"),
        ("phone", "2 Server, with iPhone"),
        ("radio", "3 Radio stream"),
        ("episode", "4 RSS episode"),
    ]

    var body: some View {
        List {
            Section("Server address") {
                TextField("https://abs.example.org", text: $server)
                    .textContentType(.URL)
            }
            ForEach(rows, id: \.0) { key, title in
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(results[key] ?? "not checked").font(.footnote).foregroundStyle(.secondary)
                    Button(running == key ? "Checking…" : "Check") { run(key) }
                        .disabled(running != nil)
                }
            }
            Section("Sources") {
                TextField("Stream", text: $stream)
                TextField("Feed", text: $feed)
            }
            ShareLink(item: summary) { Label("Share result", systemImage: "square.and.arrow.up") }
        }
    }

    private var summary: String {
        let device = WKInterfaceDevice.current()
        var lines = ["Mär Messung \(device.model) watchOS \(device.systemVersion) \(Date().formatted(date: .numeric, time: .shortened))"]
        for (key, title) in rows { lines.append("\(title): \(results[key] ?? "not checked")") }
        return lines.joined(separator: "\n")
    }

    private func run(_ key: String) {
        running = key
        Task {
            let network = await Probes.network()
            let line: String
            switch key {
            case "alone", "phone": line = await Probes.reachServer(server)
            case "radio": line = await Probes.play(stream, what: "radio")
            default: line = await Probes.playFeed(feed)
            }
            results[key] = network + " · " + line
            running = nil
        }
    }
}
