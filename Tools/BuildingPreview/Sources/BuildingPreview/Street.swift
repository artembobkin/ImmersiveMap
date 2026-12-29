// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import ImmersiveMap
import ModelTileFormat

/// A .tiles export from the recipe compiler. The map reads the same
/// building file as it would over the network, alongside its other tiles.
struct Street {
    private struct Manifest: Decodable {
        let at: [Double]
        let bearing: Double
    }

    let tiles: [ImmersiveMapLocalTile]
    let ids: Set<String>
    let name: String
    let roofs: ImmersiveMapCameraPosition
    let front: ImmersiveMapCameraPosition
    let overview: ImmersiveMapCameraPosition
    let back: ImmersiveMapCameraPosition

    init(directory: URL) throws {
        let data = try Data(contentsOf: directory.appendingPathComponent("manifest.json"))
        let manifest = try JSONDecoder().decode(Manifest.self, from: data)
        let tiles = try ImmersiveMapLocalTile.generatedBuildings(in: directory)
        guard manifest.at.count == 2, abs(manifest.at[0]) <= 85, abs(manifest.at[1]) <= 180,
              let zoom = tiles.map(\.z).max() else { throw CocoaError(.fileReadCorruptFile) }
        let lat = manifest.at[0], lon = manifest.at[1]
        let rad = Double.pi / 180, angle = -manifest.bearing * rad
        let world = 40_075_016.686 * cos(lat * rad)
        let side = Double(1 << zoom)
        let centerX = (lon + 180) * side / 360
        let centerY = (1 - asinh(tan(lat * rad)) / .pi) * side / 2
        let metres = world / side

        // Fit all pieces, including a street split between two tiles.
        var identifiers: Set<String> = []
        var highPoint = SIMD3<Double>.zero
        var west = Double.infinity, south = Double.infinity
        var east = -Double.infinity, north = -Double.infinity, height = 0.0
        for t in tiles where t.z == zoom {
            guard let bytes = try BuildingTileModels.models(of: t.data) else { throw CocoaError(.fileReadCorruptFile) }
            let models = try CompactModelTile(decoding: bytes)
            identifiers.formUnion(models.models.map(\.id))
            let lo = models.boundsMinimum, hi = models.boundsMaximum
            let x = Double(t.x) - centerX, y = centerY - Double(t.y + 1)
            for model in models.models {
                let peak = Double(model.boundsMaximum.z) * metres / 4096
                if peak > highPoint.z {
                    let mid = (model.boundsMinimum + model.boundsMaximum) / 2
                    highPoint = SIMD3((x + Double(mid.x) / 4096) * metres,
                                      (y + Double(mid.y) / 4096) * metres, peak)
                }
            }
            west = min(west, (x + Double(lo.x) / 4096) * metres)
            east = max(east, (x + Double(hi.x) / 4096) * metres)
            south = min(south, (y + Double(lo.y) / 4096) * metres)
            north = max(north, (y + Double(hi.y) / 4096) * metres)
            height = max(height, Double(hi.z) / 4096 * metres)
        }
        guard !identifiers.isEmpty, west < east, south < north else { throw CocoaError(.fileReadCorruptFile) }
        self.ids = identifiers
        self.tiles = tiles
        self.name = identifiers.first?.split(separator: "/").dropFirst().first
            .map { $0.replacingOccurrences(of: "-", with: " ").capitalized } ?? ""
        let radius = try ImmersiveMapSettings(styleFile: .day).presentation.globeRadiusScale
        let span = max(hypot(east - west, north - south), 2 * height)
        let center = SIMD3((west + east) / 2, (south + north) / 2, height * 0.365)
        func view(_ direction: Double, pitch: Double, width: Double, target: SIMD3<Double>) -> ImmersiveMapCameraPosition {
            // Project the point of interest down the viewing ray onto the ground.
            let reach = target.z * tan(pitch)
            let x = target.x - sin(direction) * reach
            let y = target.y + cos(direction) * reach
            let z = ImmersiveMapCameraPosition.zoom(metersPerPoint: width / 800, latitudeDegrees: lat,
                                                   viewHeight: 800, globeRadiusScale: radius) ?? 18
            return ImmersiveMapCameraPosition(latitudeDegrees: lat + 360 * cos(lat * rad) * y / world,
                                              longitudeDegrees: lon + 360 * x / world,
                                              zoom: min(20, z),
                                              bearing: Float(atan2(sin(direction), cos(direction))),
                                              pitch: Float(pitch))
        }
        front = view(angle - 0.36, pitch: 0.96, width: span * 1.06, target: center)
        back = view(angle + .pi - 0.39, pitch: 0.92, width: span * 1.08, target: center)
        overview = view(angle, pitch: 0.39, width: max(210, span * 3.1), target: center)
        // Include the next roof along the street when the high point is at an end.
        let along = (highPoint.x - center.x) * cos(angle) + (highPoint.y - center.y) * sin(angle)
        let context = min(4.8, max(-4.8, along))
        highPoint -= SIMD3(cos(angle) * context, sin(angle) * context, highPoint.z * 0.38)
        roofs = view(angle - 0.59, pitch: 1.02, width: max(38, height * 2.28), target: highPoint)
    }
}
