// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import SwiftUI
import ImmersiveMap
import ImmersiveMapDebug

@main
struct ImmersiveMapDevIOSApp: App {
    var body: some Scene {
        WindowGroup {
            MapScreen()
        }
    }
}

private struct MapScreen: View {
    var body: some View {
        ImmersiveMapView()
            // New York, Central Park: the trees up close.
            .cameraPosition(ImmersiveMapCameraPosition(latitudeDegrees: 40.7725,
                                                       longitudeDegrees: -73.9712,
                                                       zoom: 17,
                                                       pitch: 1.0))
    }
}
