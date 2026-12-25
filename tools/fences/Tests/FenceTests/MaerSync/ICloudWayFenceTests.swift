// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Three doors lead to iCloud: the shared key-value store, the CloudKit
    /// zones and the iCloud keychain. Each asks `ICloudWay`, and nobody goes
    /// past one.
    @Suite struct ICloudWayFenceTests {
        static let store = "Sources/Networking/CloudKeyValue.swift"
        static let zones = "Sources/Networking/CloudZoneDatabase.swift"
        static let keychain = "Sources/Networking/SharedKeychain.swift"
        static let claim = "Sources/Networking/ClaimCarrier.swift"

        /// What opens a way to iCloud, and the files that may say it.
        static let ways: [(form: String, files: Set<String>)] = [
            (#"NSUbiquitousKeyValueStore\.default"#, [store]),
            (#"\bCKContainer\("#, [zones]),
            (#"synchronizable:\s*true\b"#, [keychain]),
            (#"in:\s*(?:KeychainStore\.Place)?\.iCloud\b"#, [keychain]),
            (#"setPastTheSwitch\("#, [store, claim]),
        ]

        static func findings(_ files: [TreeFile]) -> [String] {
            var found: [String] = []
            for file in files {
                for way in ways where !way.files.contains(file.path) && CodeReader.count(way.form, in: file.code) > 0 {
                    found.append("\(file.path): goes past a door to iCloud, \(way.form)")
                }
                // A zone is made only behind the switch.
                let made = CodeReader.count(#"\bCK(?:Zone|Stand|Stats|Choice|Playlist)Database(?:<\w+>)?\("#, in: file.code)
                let switched = CodeReader.count(#"SwitchedZoneDatabase\(CK(?:Stand|Stats|Choice|Playlist)Database\(\)\)"#, in: file.code)
                if made != switched { found.append("\(file.path): a CloudKit zone without the switch") }
            }
            for door in [store, zones, keychain] where files.first(where: { $0.path == door })?.code.contains("ICloudWay.isOpen()") != true {
                found.append("\(door): the door does not ask for the way")
            }
            if files.first(where: { $0.path == store })?.squeezed.contains("return SwitchedCloudStore(NSUbiquitousKeyValueStore.default)") != true {
                found.append("the store of the app stands before the switch")
            }
            return found
        }

        @Test("every way to iCloud leads through a door that asks whether iCloud is on")
        func noWayPastTheDoors() throws {
            let files = try Tree.shared.shipped()
            let store = try files.at(Self.store), stand = try files.at("Sources/Networking/StandCarrier.swift")
            try Fence.wholeSet(files, offenders: [
                TreeFile(path: "Sources/X.swift", text: "let far = NSUbiquitousKeyValueStore.default"),
                TreeFile(path: "Sources/X.swift", text: "let container = CKContainer(identifier: \"x\")"),
                TreeFile(path: "Sources/X.swift", text: "KeychainStore.save(value, forKey: account, synchronizable: true)"),
                TreeFile(path: "Sources/X.swift", text: "KeychainStore.delete(forKey: account, in: .iCloud)"),
                TreeFile(path: "Sources/X.swift", text: "cloud.setPastTheSwitch(blob, forKey: key)"),
                stand.replacing("SwitchedZoneDatabase(CKStandDatabase())", with: "CKStandDatabase()"),
                store.replacing("SwitchedCloudStore(NSUbiquitousKeyValueStore.default)", with: "NSUbiquitousKeyValueStore.default"),
                store.replacing("ICloudWay.isOpen()", with: "true"),
                try files.at(Self.zones).replacing("ICloudWay.isOpen()", with: "true"),
                try files.at(Self.keychain).replacing("ICloudWay.isOpen()", with: "true"),
            ], rule: Self.findings)
        }
    }
}
