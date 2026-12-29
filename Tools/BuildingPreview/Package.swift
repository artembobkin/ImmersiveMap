// swift-tools-version: 6.0
// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import PackageDescription

let package = Package(
    name: "BuildingPreview",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "../..")],
    targets: [
        .executableTarget(
            name: "BuildingPreview",
            dependencies: [
                .product(name: "ImmersiveMap", package: "ImmersiveMap"),
                .product(name: "ModelTileFormat", package: "ImmersiveMap")
            ]
        )
    ]
)
