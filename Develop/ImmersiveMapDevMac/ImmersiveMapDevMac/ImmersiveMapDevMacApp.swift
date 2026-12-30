// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import SwiftUI
import ImmersiveMap
import ImmersiveMapDebug

@main
struct ImmersiveMapDevMacApp: App {
    var body: some Scene {
        WindowGroup("ImmersiveMap Dev") {
            MapScreen()
        }
        // A laptop's landscape window, 16:10. Every launch opens at it:
        // a size restored from the last run would win over the default.
        .defaultSize(width: 1280, height: 800)
        .restorationBehavior(.disabled)
    }
}

private struct MapScreen: View {
    private static let globe = ImmersiveMapCameraPosition(latitudeDegrees: 32, longitudeDegrees: -25, zoom: 1.7)
    private static let city = ImmersiveMapCameraPosition(latitudeDegrees: 40.715, longitudeDegrees: -74.011,
                                                        zoom: 15, bearing: -1.06, pitch: 0.88)
    @State private var camera = ImmersiveMapCameraController()

    var body: some View {
        ImmersiveMapView()
            .cameraPosition(Self.globe)
            .cameraController(camera)
            .debugPanel(.hud)
            .toolbar {
                ToolbarItemGroup {
                    Button("Globe", systemImage: "globe.europe.africa") {
                        camera.fly(to: Self.globe, options: .init(duration: 5))
                    }
                    .help("Fly out to the globe")
                    Button("City", systemImage: "building.2") {
                        camera.fly(to: Self.city, options: .init(duration: 5))
                    }
                    .help("Fly to Manhattan")
                }
            }
    }
}
