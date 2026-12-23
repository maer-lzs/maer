// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import CarPlay

/// A change of the car's stack of templates.
enum CarStackChange {
    case root(CPTemplate)
    case push(CPTemplate)
    case back(to: CPTemplate)
    case present(CPTemplate)
    case dismiss
}

/// The car's stack of templates as the scene uses it: the system's
/// interface controller, or a list a witness reads. Every change goes
/// through the one door and ends in a closure: without one the system
/// throws when it refuses the change.
@MainActor
protocol CarStack: AnyObject {
    var templates: [CPTemplate] { get }
    var topTemplate: CPTemplate? { get }
    func change(_ change: CarStackChange, animated: Bool, completion: @escaping @Sendable (Bool, (any Error)?) -> Void)
}

extension CPInterfaceController: CarStack {
    func change(_ change: CarStackChange, animated: Bool, completion: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        switch change {
        case .root(let template): setRootTemplate(template, animated: animated, completion: completion)
        case .push(let template): pushTemplate(template, animated: animated, completion: completion)
        case .back(let template): pop(to: template, animated: animated, completion: completion)
        case .present(let template): presentTemplate(template, animated: animated, completion: completion)
        case .dismiss: dismissTemplate(animated: animated, completion: completion)
        }
    }
}
