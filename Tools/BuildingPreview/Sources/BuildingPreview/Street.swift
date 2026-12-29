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
        let ids: [String]?
    }

    let tiles: [ImmersiveMapLocalTile]
    let source: ImmersiveMapBuildingTileSource
    let ids: Set<String>
    let name: String
    let streetLevel: ImmersiveMapCameraPosition
    let roofs: ImmersiveMapCameraPosition
    let front: ImmersiveMapCameraPosition
    let overview: ImmersiveMapCameraPosition
    let back: ImmersiveMapCameraPosition

    // The live app ships just a URL, five camera poses and the ids used by
    // the visibility toggle. No copy of the buildings is available at run time.
    private struct Camera: Codable {
        let latitude, longitude, zoom: Double
        let bearing, pitch: Float
        init(_ p: ImmersiveMapCameraPosition) {
            (latitude, longitude, zoom) = (p.latitudeDegrees, p.longitudeDegrees, p.zoom)
            (bearing, pitch) = (p.bearing, p.pitch)
        }
        var position: ImmersiveMapCameraPosition {
            .init(latitudeDegrees: latitude, longitudeDegrees: longitude, zoom: zoom, bearing: bearing, pitch: pitch)
        }
    }

    private struct Guide: Codable {
        let template, name: String
        let ids: [String]
        let streetLevel, roofs, front, overview, back: Camera
    }

    private static func validServer(_ template: String) -> Bool {
        guard ["{z}", "{x}", "{y}"].allSatisfy({ template.contains($0) }),
              let url = URL(string: template), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return false }
        return true
    }

    func saveGuide(to url: URL) throws {
        guard tiles.isEmpty, case let .tileURLTemplate(template) = source, Self.validServer(template) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let guide = Guide(template: template, name: name, ids: ids.sorted(),
                          streetLevel: Camera(streetLevel), roofs: Camera(roofs), front: Camera(front),
                          overview: Camera(overview), back: Camera(back))
        try JSONEncoder().encode(guide).write(to: url, options: .atomic)
    }

    init(guide url: URL) throws {
        let guide = try JSONDecoder().decode(Guide.self, from: Data(contentsOf: url))
        guard Self.validServer(guide.template), !guide.ids.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        tiles = []
        source = .tileURLTemplate(guide.template)
        ids = Set(guide.ids)
        name = guide.name
        streetLevel = guide.streetLevel.position
        roofs = guide.roofs.position
        front = guide.front.position
        overview = guide.overview.position
        back = guide.back.position
    }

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
        let selected = manifest.ids.map { Set($0) }
        var highPoint = SIMD3<Double>.zero
        var entrance = SIMD3<Double>.zero, nearest = Double.infinity
        var west = Double.infinity, south = Double.infinity
        var east = -Double.infinity, north = -Double.infinity, height = 0.0
        for t in tiles where t.z == zoom {
            guard let bytes = try BuildingTileModels.models(of: t.data) else { continue }
            let models = try CompactModelTile(decoding: bytes)
            let x = Double(t.x) - centerX, y = centerY - Double(t.y + 1)
            for model in models.models where selected?.contains(model.id) ?? model.id.hasPrefix("nyc/") {
                identifiers.insert(model.id)
                let lo = model.boundsMinimum, hi = model.boundsMaximum
                west = min(west, (x + Double(lo.x) / 4096) * metres)
                east = max(east, (x + Double(hi.x) / 4096) * metres)
                south = min(south, (y + Double(lo.y) / 4096) * metres)
                north = max(north, (y + Double(hi.y) / 4096) * metres)
                height = max(height, Double(hi.z) / 4096 * metres)
                let peak = Double(model.boundsMaximum.z) * metres / 4096
                // Surveyed model origins are the middle of the street facade.
                let dx = (model.longitude - lon) * world / 360
                let dy = (model.latitude - lat) * world / (360 * cos(lat * rad))
                if hypot(dx, dy) < nearest {
                    nearest = hypot(dx, dy)
                    entrance = SIMD3(dx, dy, peak * 0.39)
                }
                if peak > highPoint.z {
                    let mid = (model.boundsMinimum + model.boundsMaximum) / 2
                    highPoint = SIMD3((x + Double(mid.x) / 4096) * metres,
                                      (y + Double(mid.y) / 4096) * metres, peak)
                }
            }
        }
        guard !identifiers.isEmpty, west < east, south < north else { throw CocoaError(.fileReadCorruptFile) }
        self.ids = identifiers
        // A live layer uses the export for framing only. No local models
        // may enter the renderer when inspecting what the server publishes.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--source") {
            guard i + 1 < args.count, ["{z}", "{x}", "{y}"].allSatisfy({ args[i + 1].contains($0) }) else {
                throw CocoaError(.fileReadInvalidFileName)
            }
            self.source = .tileURLTemplate(args[i + 1])
            self.tiles = []
        } else {
            self.source = .tileURLTemplate(ImmersiveMapTilesService.buildingTileURLTemplate)
            self.tiles = tiles
        }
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
        streetLevel = view(angle - 0.23, pitch: 1.13, width: max(42, height * 2.5), target: entrance)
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
