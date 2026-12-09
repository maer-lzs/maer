// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Darwin
import Foundation

/// The lines the measuring app shows for a path: the kind of the local
/// address of a request, never the address itself, the flags of its
/// metrics, the reason of a failure and the state of the path monitor.
nonisolated enum PathReading {
    /// The kind of a local address: loopback, private, shared or link-local
    /// IPv4; loopback, link-local or ULA IPv6; every other address, public,
    /// multicast or reserved, as other IPv4 or other IPv6; "none" without an
    /// address and "unknown" for text that reads as no address. Pure.
    static func addressClass(_ address: String?) -> String {
        guard let address else { return "none" }
        let bare = address.split(separator: "%").first.map(String.init) ?? address
        if let octets = ipv4(bare) { return ipv4Class(octets) }
        if let bytes = ipv6(bare) { return ipv6Class(bytes) }
        return "unknown"
    }

    /// The path line of one request from its metrics. Pure.
    static func line(addressClass: String, proxy: Bool, cellular: Bool, constrained: Bool, expensive: Bool,
                     protocolName: String?) -> String {
        var parts = [addressClass]
        if proxy { parts.append("proxy") }
        if cellular { parts.append("cellular") }
        if constrained { parts.append("constrained") }
        if expensive { parts.append("expensive") }
        parts.append(protocolName ?? "protocol unknown")
        return parts.joined(separator: ", ")
    }

    /// The line of a failed request: its code and, when the system gives
    /// one, the reason the network is unavailable. Pure.
    static func failure(_ error: Error) -> String {
        let nsError = error as NSError
        guard nsError.domain == NSURLErrorDomain else { return "\(nsError.domain) \(nsError.code)" }
        guard let raw = nsError.userInfo[NSURLErrorNetworkUnavailableReasonKey] as? Int else {
            return "\(nsError.code), no reason"
        }
        return "\(nsError.code), reason \(reasonName(raw))"
    }

    /// The line of the path monitor: its state and its interfaces, sorted.
    /// Pure.
    static func monitorLine(satisfied: Bool, interfaces: [String]) -> String {
        let state = satisfied ? "satisfied" : "unsatisfied"
        return state + ", " + (interfaces.isEmpty ? "none" : interfaces.sorted().joined(separator: ", "))
    }

    /// The name of a reason the network is unavailable; a reason this list
    /// does not know shows its number.
    static func reasonName(_ raw: Int) -> String {
        switch URLError.NetworkUnavailableReason(rawValue: raw) {
        case .cellular: "cellular"
        case .expensive: "expensive"
        case .constrained: "constrained"
        default: "\(raw)"
        }
    }

    private static func ipv4(_ text: String) -> [UInt8]? {
        var address = in_addr()
        guard inet_pton(AF_INET, text, &address) == 1 else { return nil }
        return withUnsafeBytes(of: address) { Array($0) }
    }

    private static func ipv6(_ text: String) -> [UInt8]? {
        var address = in6_addr()
        guard inet_pton(AF_INET6, text, &address) == 1 else { return nil }
        return withUnsafeBytes(of: address) { Array($0) }
    }

    private static func ipv4Class(_ o: [UInt8]) -> String {
        switch (o[0], o[1]) {
        case (127, _): "loopback"
        case (10, _), (172, 16...31), (192, 168): "private IPv4"
        case (100, 64...127): "shared IPv4"
        case (169, 254): "IPv4 link-local"
        default: "other IPv4"
        }
    }

    private static func ipv6Class(_ b: [UInt8]) -> String {
        if b == [UInt8](repeating: 0, count: 15) + [1] { return "loopback" }
        if b[0] == 0xFE && (b[1] & 0xC0) == 0x80 { return "IPv6 link-local" }
        if (b[0] & 0xFE) == 0xFC { return "IPv6 ULA" }
        return "other IPv6"
    }
}
