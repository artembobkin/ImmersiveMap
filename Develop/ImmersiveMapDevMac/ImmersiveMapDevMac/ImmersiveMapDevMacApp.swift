// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import SwiftUI
import ImmersiveMap

@main
struct ImmersiveMapDevMacApp: App {
    var body: some Scene {
        WindowGroup("ImmersiveMap Dev") {
            ImmersiveMapView()
                .modelArchive(ImmersiveMapTilesService.modelArchiveURL)
                .cameraPosition(.city(.newYork))
                // Chinese names, and the local name where there is none,
                // to look at the system's glyphs in every script.
                .labelSettings(language: .chineseSimplified, fallbackPolicy: .localFirst)
        }
        // A laptop's landscape window, 16:10. Every launch opens at it:
        // a size restored from the last run would win over the default.
        .defaultSize(width: 1280, height: 800)
        .restorationBehavior(.disabled)
    }
}
