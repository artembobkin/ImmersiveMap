// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import SwiftUI
import ImmersiveMap

@main
struct ImmersiveMapDevMacApp: App {
    /// The style being worked on: `develop.imstyle` in the Downloads folder,
    /// read once at launch. Without the file the map is the defaults.
    private let style = DevelopStyle.load()

    var body: some Scene {
        WindowGroup("ImmersiveMap Dev") {
            map
        }
        // A laptop's landscape window, 16:10. Every launch opens at it:
        // a size restored from the last run would win over the default.
        .defaultSize(width: 1280, height: 800)
        .restorationBehavior(.disabled)
    }

    @ViewBuilder
    private var map: some View {
        switch style {
        case .some(.success(let file)):
            ImmersiveMapView().styleFile(file)
        case .some(.failure(let error)):
            ImmersiveMapView().overlay(alignment: .top) {
                Text("develop.imstyle: \(String(describing: error))")
                    .padding(8)
                    .background(.red.opacity(0.85), in: .rect(cornerRadius: 6))
                    .foregroundStyle(.white)
                    .padding()
            }
        case .none:
            ImmersiveMapView()
        }
    }
}

private enum DevelopStyle {
    static func load() -> Result<ImmersiveMapStyleFile, any Error>? {
        guard let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return nil }
        let url = downloads.appending(path: "develop.imstyle")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return Result { try ImmersiveMapStyleFile(contentsOf: url) }
    }
}
