// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import SwiftUI
import UIKit
@testable import Maer

/// A view on the screen of the test host, in a window of its own, so SwiftUI
/// really evaluates it and presents what it presents:
///
///     let hosted = HostedView(Color.clear.actionFailedAlert(.constant(refusal)))
///     defer { hosted.close() }
@MainActor
struct HostedView {
    private let window: UIWindow

    init(_ view: some View) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 800)
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        window.layoutIfNeeded()
    }

    /// The alert the view shows now; nil while it shows none.
    var alert: UIAlertController? { window.rootViewController?.presentedViewController as? UIAlertController }

    func close() {
        window.isHidden = true
        window.rootViewController = nil
    }
}
#endif
