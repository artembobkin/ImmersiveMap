// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import AppKit
import ImmersiveMap
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

@main
@MainActor
enum PreviewLauncher {
    static func loadStreet() throws -> Street {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--tiles"), i + 1 < args.count {
            return try Street(directory: URL(fileURLWithPath: args[i + 1], isDirectory: true))
        }
        if let live = Bundle.main.url(forResource: "Server", withExtension: "json") {
            return try Street(guide: live)
        }
        guard let url = Bundle.main.url(forResource: "Preview", withExtension: "tiles") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try Street(directory: url)
    }

    static func main() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--save-guide") {
            do {
                guard i + 1 < args.count else { throw CocoaError(.fileWriteInvalidFileName) }
                try loadStreet().saveGuide(to: URL(fileURLWithPath: args[i + 1]))
                return
            } catch {
                FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                exit(1)
            }
        }
        // AppKit owns the main run loop in interactive mode. Only the
        // command-line exporter needs to run an asynchronous task here.
        guard CommandLine.arguments.contains("--export") else {
            BuildingPreview.main()
            return
        }
        Task { await exportViews() }
        dispatchMain()
    }

    private static func exportViews() async {
        let args = CommandLine.arguments
        do {
            guard let i = args.firstIndex(of: "--export"), i + 1 < args.count else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
            let street = try loadStreet()
            let recorder = ImmersiveMapStillRecorder()
            let views: [(String, Hour, ImmersiveMapCameraPosition)] = [
                ("street", .day, street.streetLevel), ("lights", .evening, street.streetLevel),
                ("roofs", .evening, street.roofs), ("evening", .evening, street.front),
                ("day", .day, street.front), ("night", .night, street.front)
            ]
            for (name, hour, camera) in views {
                let settings = try ImmersiveMapSettings(styleFile: hour == .day ? .day : .night)
                    .modelLighting(darkness: hour.darkness)
                    .labels(isEnabled: false)
                    .buildingTiles(street.source)
                let image = try await recorder.capture(
                    settings: settings, camera: camera, localBuildingTiles: street.tiles,
                    configuration: ImmersiveMapStillConfiguration(width: 1920, height: 1200, pixelsPerPoint: 1.5))
                let url = URL(fileURLWithPath: args[i + 1] + ".swift-" + name + ".png")
                guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
                else { throw CocoaError(.fileWriteUnknown) }
                CGImageDestinationAddImage(destination, image, nil)
                guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
                print(url.path)
            }
            exit(0)
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }
}

struct BuildingPreview: App {
    private let street = Result { try PreviewLauncher.loadStreet() }

    var body: some Scene {
        Window("Нью-Йорк", id: "street") {
            switch street {
            case let .success(model):
                StreetView(street: model)
            case let .failure(error):
                ContentUnavailableView("Не удалось открыть слой", systemImage: "building.2.crop.circle",
                                       description: Text(error.localizedDescription))
            }
        }
        .defaultSize(width: 1280, height: 800)
        .restorationBehavior(.disabled)
    }
}

private enum Hour: String, CaseIterable {
    case day = "День"
    case evening = "Вечер"
    case night = "Ночь"

    var darkness: Double {
        switch self {
        case .day: 0
        case .evening: 0.55
        case .night: 1
        }
    }
}

private struct StreetView: View {
    let street: Street
    @State private var hour = Hour.evening
    @State private var showHouses = true
    @State private var showLabels = false
    @State private var camera = ImmersiveMapCameraController()
    @State private var models = ImmersiveMapModelTilesController()

    var body: some View {
        ImmersiveMapView(styleFile: hour == .day ? .day : .night)
            .modelLighting(darkness: hour.darkness)
            .labels(isEnabled: showLabels)
            .buildingTiles(street.source)
            .cameraPosition(street.front)
            .cameraController(camera)
            .modelTiles(models)
            .frame(minWidth: 870, minHeight: 520)
            .navigationSubtitle(street.tiles.isEmpty ? street.name + " · Сервер" : street.name)
            .task {
                if !street.tiles.isEmpty { await models.setLocalTiles(buildings: street.tiles) }
            }
            .onChange(of: showHouses) { _, visible in
                models.setHiddenModelIDs(visible ? Set<String>() : street.ids)
            }
            .toolbar {
                ToolbarItem {
                    Toggle(isOn: $showHouses) {
                        Label("Дома", systemImage: showHouses ? "building.2.fill" : "building.2")
                    }
                    .toggleStyle(.button)
                    .labelStyle(.titleAndIcon)
                    .help("Показать или скрыть выбранную застройку")
                    .keyboardShortcut("b", modifiers: [.command])
                }
                ToolbarItem {
                    Toggle("Подписи", systemImage: "textformat", isOn: $showLabels)
                        .toggleStyle(.button)
                        .help("Показать или скрыть подписи карты")
                }
                ToolbarItem {
                    Picker("Время суток", selection: $hour) {
                        ForEach(Hour.allCases, id: \.self) { hour in
                            Text(hour.rawValue).tag(hour)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                ToolbarItemGroup {
                    Button("Квартал", systemImage: "map") { camera.fly(to: street.overview) }
                        .help("Показать квартал")
                        .keyboardShortcut("1", modifiers: [.command])
                    Button("Фасад", systemImage: "storefront") { camera.fly(to: street.front) }
                        .help("Вернуться к фасадам")
                        .keyboardShortcut("2", modifiers: [.command])
                    Button("Двор", systemImage: "arrow.trianglehead.2.clockwise.rotate.90") { camera.fly(to: street.back) }
                        .help("Показать со двора")
                        .keyboardShortcut("3", modifiers: [.command])
                    Button("Крыши", systemImage: "house.lodge") { camera.fly(to: street.roofs) }
                        .help("Рассмотреть крышу самого высокого дома")
                        .keyboardShortcut("4", modifiers: [.command])
                    Button("Витрины", systemImage: "door.left.hand.open") { camera.fly(to: street.streetLevel) }
                        .help("Рассмотреть фасады с улицы")
                        .keyboardShortcut("5", modifiers: [.command])
                }
            }
    }
}
