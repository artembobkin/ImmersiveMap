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
        if args.contains("--close-viewers") {
            // Run only after the next app is built and signed. Limit this
            // to interactive viewers. A command-line export can finish.
            let viewers = NSRunningApplication.runningApplications(
                withBundleIdentifier: "dev.immersivemap.BuildingPreview"
            ).filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && $0.activationPolicy == .regular }
            for viewer in viewers { viewer.terminate() }
            let deadline = Date(timeIntervalSinceNow: 5)
            while viewers.contains(where: { !$0.isTerminated }) {
                if Date() >= deadline {
                    FileHandle.standardError.write(Data("The previous building viewer is still closing.\n".utf8))
                    exit(1)
                }
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            }
            return
        }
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
            var views: [(String, Hour, ImmersiveMapCameraPosition)] = [
                ("overview", .day, street.overview), ("street", .day, street.streetLevel), ("lights", .evening, street.streetLevel),
                ("roofs", .evening, street.roofs), ("evening", .evening, street.front),
                ("day", .day, street.front), ("night", .night, street.front)
            ]
            if street.isDistrict {
                for zoom in 11...16 {
                    views.append(("z" + String(zoom), .day, street.level(zoom)))
                }
            }
            if args.contains("--levels") {
                views.removeAll { !$0.0.hasPrefix("z") }
            }
            for (name, hour, camera) in views {
                let settings = try ImmersiveMapSettings(styleFile: hour == .day ? .day : .night)
                    .modelLighting(darkness: hour.darkness)
                    .labels(isEnabled: false)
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
    @State private var hour: Hour
    @State private var showStats: Bool
    @State private var frames = PreviewFrames()
    @State private var flight: UUID?
    @State private var showHouses = true
    @State private var showLabels = false
    @State private var camera = ImmersiveMapCameraController()
    @State private var models = ImmersiveMapModelTilesController()

    init(street: Street) {
        self.street = street
        _hour = State(initialValue: street.isDistrict ? .day : .evening)
        _showStats = State(initialValue: street.isDistrict)
    }

    private var map: ImmersiveMapView {
        let view = ImmersiveMapView(styleFile: hour == .day ? .day : .night)
            .modelLighting(darkness: hour.darkness)
            .labels(isEnabled: showLabels)
            .cameraPosition(street.front)
            .cameraController(camera)
            .modelTiles(models)
        guard showStats else { return view }
        return view.onFrameRendered { [frames] frame in frames.record(frame) }
    }

    // A single user-initiated move. Always begin from the same pose so
    // changing the lighting or hiding a layer does not change the route.
    private func toggleFlight() {
        if flight != nil {
            camera.cancelFlight()
            frames.finishFlight(completed: false)
            flight = nil
            return
        }
        let id = UUID()
        flight = id
        let options = CameraFlightOptions(duration: 18, passingThrough: [
            .init(at: 4, position: street.back),
            .init(at: 9, position: street.roofs),
            .init(at: 14, position: street.front)
        ])
        camera.jump(to: street.overview)
        if showStats { frames.beginFlight(houses: showHouses) }
        camera.fly(to: street.streetLevel, options: options) { completed in
            guard flight == id else { return }
            frames.finishFlight(completed: completed)
            flight = nil
        }
    }

    var body: some View {
        map
            .frame(minWidth: 870, minHeight: 520)
            .overlay(alignment: .topLeading) {
                if showStats { PreviewReadout(frames: frames, camera: camera) }
            }
            .onChange(of: showStats) { _, _ in frames.resetComparison() }
            .onChange(of: hour) { _, _ in frames.resetComparison() }
            .onChange(of: showLabels) { _, _ in frames.resetComparison() }
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { _ in
                frames.resetComparison()
            }
            .navigationSubtitle(street.tiles.isEmpty ? street.name + " · Общая карта" : street.name)
            .task {
                if !street.tiles.isEmpty { await models.setLocalTiles(buildings: street.tiles) }
            }
            .onChange(of: showHouses) { _, visible in
                frames.finishFlight(completed: false)
                frames.clear()
                models.setHiddenModelIDs(visible ? Set<String>() : street.ids)
            }
            .toolbar {
                ToolbarItem {
                    Toggle(isOn: $showHouses) {
                        Label("Дома", systemImage: showHouses ? "building.2.fill" : "building.2")
                    }
                    .toggleStyle(.button)
                    .labelStyle(.titleAndIcon)
                    .help("Показать или скрыть выбранные дома в том же тайле")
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
                ToolbarItem {
                    Menu("Зум", systemImage: "magnifyingglass") {
                        ForEach(11...16, id: \.self) { zoom in
                            Button("z\(zoom)") { camera.fly(to: street.level(zoom)) }
                                .keyboardShortcut(KeyEquivalent(Character(String(zoom - 10))), modifiers: [.command, .option])
                        }
                    }
                    .help("Показать один участок на зумах от 11 до 16")
                }
                ToolbarItemGroup {
                    Button(street.isDistrict ? "Район" : "Квартал", systemImage: "map") { camera.fly(to: street.overview) }
                        .help(street.isDistrict ? "Показать весь район" : "Показать квартал")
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
                ToolbarItemGroup {
                    Button(flight == nil ? "Пролёт" : "Остановить", systemImage: flight == nil ? "play.fill" : "stop.fill") {
                        toggleFlight()
                    }
                    .help(flight == nil ? "Пролететь от общего плана до витрин за 18 секунд" : "Остановить пролёт")
                    .keyboardShortcut("6", modifiers: [.command])
                    Toggle("FPS", systemImage: "speedometer", isOn: $showStats)
                        .toggleStyle(.button)
                        .labelStyle(.titleAndIcon)
                        .help("Кадры, переданные в Metal за секунду, время CPU и загруженные тайлы зданий")
                        .keyboardShortcut("i", modifiers: [.command])
                }
            }
    }
}
