// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Audiobookshelf as the first AudioProvider. The conformance is deliberately
/// almost empty: the protocol was cut along the existing APIClient surface. A
/// dedicated wrapper type only comes once a second provider surfaces real
/// conflicts.
extension APIClient: AudioProvider {
    var providerId: String { "abs" }

    var keepsMarksOnDevice: Bool { false }
    func serverPlace(itemId: String) -> ServerPlace { .kept }
    var capabilities: ProviderCapabilities {
        [.progressSync, .bookmarks, .passwordLogin, .downloadable, .downloadsTheOriginalFile]
    }

    /// The access as the header of a stream or a download: only for an
    /// address the consent allows, as every address of the server is built
    /// (`streamURL`), so no caller can carry it past the door.
    var streamAuthHeaders: [String: String] {
        guard let authorization, CleartextConsent.mayReach(baseURL.absoluteString) else { return [:] }
        return ["Authorization": authorization]
    }

    /// The token travels only to this server: an absolute address the
    /// server names on another host is asked without it.
    func streamAuthHeaders(forItemId itemId: String, to url: URL) -> [String: String]? {
        SignInReach.mayCarry(own: baseURL, target: url) ? streamAuthHeaders : [:]
    }

    /// The probe renews an expired access; a refusal raises the doubt as on
    /// every request.
    func confirmAccess() async {
        if await probeAuthorization() == .rejected { onUnauthorized?() }
    }
}
