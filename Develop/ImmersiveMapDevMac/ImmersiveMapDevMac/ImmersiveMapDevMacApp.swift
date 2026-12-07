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
                // Chinese names, to look at the system's glyphs.
                .labelSettings(language: .chineseSimplified)
        }
        // A laptop's landscape window, 16:10. Every launch opens at it:
        // a size restored from the last run would win over the default.
        .defaultSize(width: 1280, height: 800)
        .restorationBehavior(.disabled)
    }
}
