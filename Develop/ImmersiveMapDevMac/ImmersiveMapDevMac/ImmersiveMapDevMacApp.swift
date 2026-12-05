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
        }.windowFormat(.threadsVideo)
    }
}
