// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import ImmersiveMap

public extension ImmersiveMapTextGlyphs {
    /// The glyphs of the atlases this product ships: Noto Sans in two
    /// weights, as multi-channel distance fields, the same letters on
    /// every system and every version of it. They hold Latin and
    /// Cyrillic alone, so a name in another script is shown by its
    /// international or Latin name where the tile has one
    /// (`ImmersiveMapSettings.LabelSettings.fallbackPolicy`), and not at
    /// all where it has none.
    ///
    /// ```swift
    /// import ImmersiveMapBakedText
    ///
    /// ImmersiveMapView()
    ///     .labels(glyphs: .baked)
    /// ```
    ///
    /// The atlases travel in this product's resource bundle, which an app
    /// that links the product carries in its resources. An app without
    /// the bundle draws with the system's fonts.
    static let baked = ImmersiveMapTextGlyphs(identity: "baked") {
        guard let bundle = BakedTextResourceBundle.bundle() else {
            return ImmersiveMapTextGlyphs.system.makeSource()
        }
        return BakedGlyphSource(bundle: bundle)
    }
}

/// The product's resource bundle, `ImmersiveMap_ImmersiveMapBakedText.bundle`:
/// the two atlases, their JSON and their pixels. Found by the rule of the
/// engine's own bundle (`PackageResourceBundle`).
enum BakedTextResourceBundle {
    static let bundleName = "ImmersiveMap_ImmersiveMapBakedText.bundle"

    /// Nil in an app that does not hold the bundle.
    static func bundle() -> Bundle? {
        located
    }

    private static let located = PackageResourceBundle.locate(named: bundleName) { Bundle.module }
}
