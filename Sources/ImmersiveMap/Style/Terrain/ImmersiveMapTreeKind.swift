// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

/// The trees the engine has a model of. Which stands where follows the biome
/// of the ground, and is no setting of the style.
public enum ImmersiveMapTreeKind: Int, CaseIterable, Sendable {
    /// The temperate lands' tree.
    case broadleaf
    /// The deserts' tree, and one of the tropics' two.
    case palm
    /// The tree of the northern and the mountain forests.
    case conifer
    /// The Mediterranean lands' tree.
    case umbrellaPine
    /// The savannas' tree.
    case acacia

    /// The model's file in the package's resources, without its extension.
    var resourceName: String {
        switch self {
        case .broadleaf: return "tree_broadleaf"
        case .palm: return "tree_palm"
        case .conifer: return "tree_conifer"
        case .umbrellaPine: return "tree_umbrella_pine"
        case .acacia: return "tree_acacia"
        }
    }
}
