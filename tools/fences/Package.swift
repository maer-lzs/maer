// swift-tools-version: 6.2
// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import PackageDescription

/// The fences: rules over the whole source tree, run on the Mac without the
/// app and without a simulator. The package lies outside the folders the
/// Xcode project synchronizes, so nothing of it reaches the app.
let package = Package(
    name: "fences",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "TreeReader"),
        .testTarget(name: "FenceTests", dependencies: ["TreeReader"]),
    ],
    swiftLanguageModes: [.v6]
)
