// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import SwiftUI
import ImmersiveMap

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
    typealias Weather = ImmersiveMapSettings.PostProcessingSettings.Weather

    @State private var weather: Weather = .rain
    @State private var intensity = 0.7
    @State private var wind = 0.25

    var body: some View {
        ImmersiveMapView()
            .cameraPosition(ImmersiveMapCameraPosition(latitudeDegrees: 40.715,
                                                       longitudeDegrees: -74.011,
                                                       zoom: 15, bearing: -1.06, pitch: 0.88))
            .weather(weather, intensity: intensity, wind: wind)
            .toolbar {
                ToolbarItem {
                    Picker("Weather", selection: $weather) {
                        Label("Clear", systemImage: "sun.max").tag(Weather.clear)
                        Label("Rain", systemImage: "cloud.rain").tag(Weather.rain)
                        Label("Snow", systemImage: "snowflake").tag(Weather.snow)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                ToolbarItem {
                    HStack {
                        Image(systemName: "drop")
                        Slider(value: $intensity, in: 0...1) { Text("Intensity") }
                            .labelsHidden()
                            .frame(width: 110)
                    }
                    .padding(.horizontal, 8)
                    .disabled(weather == .clear)
                    .help("Precipitation intensity")
                }
                ToolbarItem {
                    HStack {
                        Image(systemName: "wind")
                        Slider(value: $wind, in: -1...1) { Text("Wind") }
                            .labelsHidden()
                            .frame(width: 110)
                    }
                    .padding(.horizontal, 8)
                    .disabled(weather == .clear)
                    .help("Wind direction and strength, calm in the middle")
                }
            }
    }
}
