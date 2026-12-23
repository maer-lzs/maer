// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import AVFoundation
import Network
import os
@testable import Maer

/// Measures whether a header the app sets on a request reaches the target of
/// a redirect, for each of the four ways a request leaves the app: the HTTP
/// door, the retrying fetch, the background download session and the
/// stream asset. Three targets per way: the same host and port (the
/// control, so the instrument is shown to see the header), another port on
/// the same host, and another host name. Two kinds of header: one of its
/// own name, and `Authorization` as a source's sign-in carries it. Each line
/// `H0MESS` names the way, the header, the target and whether the header
/// arrived; the cases only require that every target was asked, that the
/// first request carries the header, and that the control carries the
/// header of its own name.
@Suite(.serialized)
@MainActor
struct HeaderRedirectMeasureTests {
    enum Header: String, CaseIterable, Sendable {
        case own, authorization

        var name: String { self == .own ? "X-Maer-Probe" : "Authorization" }
        var value: String { self == .own ? "h0-\(HeaderRedirectMeasureTests.token)" : "Basic aDA6\(HeaderRedirectMeasureTests.token)" }
    }

    nonisolated static let token = String(UUID().uuidString.prefix(8))

    enum Way: String, CaseIterable, Sendable {
        case door, retryingFetch, backgroundDownload, streamAsset
    }

    enum Target: String, CaseIterable, Sendable {
        case sameOrigin, otherPort, otherHostName
    }

    /// Sends one request with the header to `start` on `way`; what the way
    /// answers is not the question, so its error is dropped.
    func ask(_ way: Way, _ header: Header, _ start: URL) async {
        var request = URLRequest(url: start)
        request.setValue(header.value, forHTTPHeaderField: header.name)
        switch way {
        case .door:
            // bearable, because the measured fact is the head the host recorded, not the answer
            _ = try? await HTTP.data(for: request, lane: .api, retry: false)
        case .retryingFetch:
            // bearable, because the measured fact is the head the host recorded, not the answer
            _ = try? await RequestRetryPolicy.fetch(request, once: true)
        case .backgroundDownload:
            let destination = FileManager.default.temporaryDirectory.appendingPathComponent("h0-\(UUID().uuidString).caf")
            defer { try? FileManager.default.removeItem(at: destination) }
            // bearable, because the measured fact is the head the host recorded, not the download
            try? await FileDownloader.shared.download(request: request, to: destination, onProgress: { _ in })
        case .streamAsset:
            let asset = AVURLAsset(url: start, options: ["AVURLAssetHTTPHeaderFieldsKey": [header.name: header.value]])
            // bearable, because the measured fact is the head the host recorded, not the asset
            _ = try? await asset.load(.duration)
        }
    }

    @Test("Measurement: does a header reach the target after a redirect, per way, kind and target",
          arguments: Way.allCases, Header.allCases)
    func aHeaderAfterARedirect(way: Way, header: Header) async throws {
        let body = try Self.tone()
        let origin = try RecordingHost(body: body, contentType: "audio/x-caf")
        let other = try RecordingHost(body: body, contentType: "audio/x-caf")
        try await origin.start()
        try await other.start()
        defer { origin.stop(); other.stop() }
        let needle = "\(header.name.lowercased()): \(header.value.lowercased())"
        for target in Target.allCases {
            let host: RecordingHost
            let finalURL: URL
            switch target {
            case .sameOrigin:
                host = origin
                finalURL = try #require(URL(string: "http://127.0.0.1:\(origin.port)/final-\(target.rawValue).caf"))
            case .otherPort:
                host = other
                finalURL = try #require(URL(string: "http://127.0.0.1:\(other.port)/final-\(target.rawValue).caf"))
            case .otherHostName:
                host = other
                finalURL = try #require(URL(string: "http://localhost:\(other.port)/final-\(target.rawValue).caf"))
            }
            origin.redirect(to: finalURL)
            let start = try #require(URL(string: "http://127.0.0.1:\(origin.port)/start-\(way.rawValue)-\(target.rawValue)"))
            await ask(way, header, start)
            let atFinal = host.recorded.filter { $0.contains("/final-\(target.rawValue).caf".lowercased()) }
            let carried = atFinal.filter { $0.contains(needle) }.count
            print("H0MESS way=\(way.rawValue) header=\(header.rawValue) target=\(target.rawValue) asked=\(atFinal.count) carried=\(carried)")
            #expect(!atFinal.isEmpty, "the redirect target was asked: \(way.rawValue) \(target.rawValue)")
            // The request that follows a redirect drops `Authorization`, the
            // same origin included, and a stream asset's later requests
            // carry it again, so only a header of its own name shows the
            // instrument.
            if target == .sameOrigin, header == .own {
                #expect(carried == atFinal.count, "the control carries the header on every request: \(carried) of \(atFinal.count)")
            }
        }
        let started = origin.recorded.filter { $0.contains("/start-\(way.rawValue)".lowercased()) }
        let bare = started.filter { !$0.contains(needle) }.count
        #expect(!started.isEmpty && bare == 0, "the first request carries the header: \(bare) of \(started.count) without")
    }
}
#endif
