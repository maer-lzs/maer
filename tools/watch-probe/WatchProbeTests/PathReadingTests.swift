// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing

/// The measuring app names the path of every request by the kind of its
/// local address and the flags of its metrics, so a run tells the watch's
/// own network from the way through the phone. `PathReading.swift` of the
/// watch app compiles into this iOS bundle too: the rule is plain Swift, so
/// it runs on an iOS simulator without a watchOS runtime.
struct PathReadingTests {
    @Test("private and shared IPv4 addresses read as their kind")
    func privateAndSharedIPv4() {
        #expect(PathReading.addressClass("192.168.1.20") == "private IPv4")
        #expect(PathReading.addressClass("10.0.0.5") == "private IPv4")
        #expect(PathReading.addressClass("172.16.0.1") == "private IPv4")
        #expect(PathReading.addressClass("100.64.0.7") == "shared IPv4")
    }

    @Test("IPv6 link-local and ULA read as their kind, any other address as other IPv4 or IPv6, and no address as none")
    func theOtherKinds() {
        #expect(PathReading.addressClass("fe80::1") == "IPv6 link-local")
        #expect(PathReading.addressClass("fd12::1") == "IPv6 ULA")
        #expect(PathReading.addressClass("2a01::1") == "other IPv6")
        #expect(PathReading.addressClass("8.8.8.8") == "other IPv4")
        #expect(PathReading.addressClass("224.0.0.1") == "other IPv4", "a multicast address reads as public")
        #expect(PathReading.addressClass(nil) == "none")
    }

    @Test("loopback reads as loopback, and what reads as no address is unknown, never other")
    func loopbackAndUnknown() {
        #expect(PathReading.addressClass("127.0.0.1") == "loopback")
        #expect(PathReading.addressClass("::1") == "loopback")
        #expect(PathReading.addressClass("169.254.3.4") == "IPv4 link-local", "a self-assigned address reads as other")
        #expect(PathReading.addressClass("not an address") == "unknown")
        #expect(PathReading.addressClass("") == "unknown")
    }

    @Test("the path line names the kind, every flag and the protocol, and never an address")
    func theLineNamesEveryFlag() {
        let plain = PathReading.line(addressClass: PathReading.addressClass("192.168.1.20"), proxy: false,
                                     cellular: false, constrained: false, expensive: false, protocolName: "h2")
        #expect(plain == "private IPv4, h2")
        #expect(!plain.contains("192.168"), "the address stands in the line")
        let all = PathReading.line(addressClass: "IPv6 ULA", proxy: true, cellular: true, constrained: true,
                                   expensive: true, protocolName: nil)
        #expect(all == "IPv6 ULA, proxy, cellular, constrained, expensive, protocol unknown")
    }

    @Test("a failure names its code and the reason the network is unavailable, when there is one")
    func theFailureNamesItsReason() {
        let reason = URLError.NetworkUnavailableReason.cellular.rawValue
        let refused = URLError(.notConnectedToInternet, userInfo: [NSURLErrorNetworkUnavailableReasonKey: reason])
        #expect(PathReading.failure(refused) == "-1009, reason cellular")
        #expect(PathReading.failure(URLError(.notConnectedToInternet)) == "-1009, no reason")
    }

    @Test("the monitor line names its state and its interfaces, sorted")
    func theMonitorLine() {
        #expect(PathReading.monitorLine(satisfied: false, interfaces: []) == "unsatisfied, none")
        #expect(PathReading.monitorLine(satisfied: true, interfaces: ["wifi"]) == "satisfied, wifi")
        #expect(PathReading.monitorLine(satisfied: true, interfaces: ["wifi", "other"]) == "satisfied, other, wifi")
    }
}
