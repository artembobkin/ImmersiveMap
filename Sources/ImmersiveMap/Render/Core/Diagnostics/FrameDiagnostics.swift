// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

//
//  FrameDiagnostics.swift
//  ImmersiveMap
//

import Foundation

final class FrameDiagnostics: FrameDiagnosticsService {
    enum Counter: String, CaseIterable {
        case visibleTiles
        case requestedTiles
        case readyTiles
        case renderedTiles
        case retainedTiles
        /// Scene models the frame wanted to draw whose mesh has not finished
        /// loading. Meshes arrive on a detached task and raise no animation
        /// activity, so without this counter nothing downstream can tell
        /// "there are no models" from "the models are not here yet".
        case pendingSceneModelMeshes
        /// The model tiles the frame wants under the map
        /// tiles in view, at the level of detail it shows
        /// (`ModelTileRenderSubsystem`). Zero on a map without an archive
        /// and below the models' zoom.
        case modelTiles
        /// Those of `modelTiles` that are not loaded yet. A model tile
        /// loads off the main thread and raises no animation activity, so
        /// a capture reads this to know the city's models are in.
        case pendingModelTiles
        /// The road tiles the frame wants that are not loaded yet
        /// (`RoadTileRenderSubsystem`): they load off the main thread and
        /// raise no animation activity, so a capture reads this to know
        /// the roads are in. Zero on a map without a source of road tiles.
        case pendingRoadTiles
        /// The tiles the frame draws buildings of
        /// (`BuildingExtrusionRenderSubsystem`). Zero on a map without a
        /// source of buildings, on the globe and below the buildings' zoom.
        case buildingTiles
        /// The closer building tiles that are not loaded yet
        /// (`BuildingTileStore`, the others come with the map's): they load off
        /// the main thread and raise no animation activity, so a capture
        /// reads this to know the buildings are in.
        case pendingBuildingTiles
        /// The terrain tiles the frame wants that are not in yet, on the
        /// relief (`GroundReliefStore.pendingWantedCount`): a tile is
        /// placed with its terrain or not at all, so a frame whose terrain
        /// is on its way shows no ground where it waits, and nothing else
        /// in the counters says so, since the map tiles may all be in.
        case pendingTerrainTiles
        /// The layers of the app's data whose mesh is not built yet, or is
        /// still the mesh of what the layer was before a change
        /// (`LayerMeshStore`). A mesh is built off the main thread and
        /// raises no animation activity, so without this counter a still
        /// capture cannot tell "all the layers are drawn" from "some are
        /// on their way".
        case pendingLayerMeshes
        case baseLabelCount
        /// The base labels the frame worked on (`LabelActiveSpans`), out
        /// of `baseLabelCount`.
        case baseLabelActiveCount
        case roadLabelGlyphCount
        case roadLabelInstanceCount
        case roadLabelNearCameraCulledPathCount
        case roadLabelNearCameraCulledAnchorCount
        case encodedPasses
        case globeCullingVisitedNodes
        case globeCullingFrustumRejects
        case globeCullingHorizonRejects
        case globeCullingPlacedTiles
        case globeCullingAcceptedWholeSubtrees
    }

    enum Measurement: String, CaseIterable {
        case globeCullingDurationMs
        case gpuFrameDurationMs
    }

    private(set) var frameIndex: UInt64
    private(set) var reusedWorldTexture = false
    /// Seconds between this frame and the previous one; 0 for the first frame
    /// of a renderer, so consumers must treat non-positive values as "unknown".
    private(set) var frameDeltaTime: TimeInterval
    private(set) var stageDurations: [FrameStage: TimeInterval] = [:]
    private(set) var metalPassDurations: [RenderPassName: TimeInterval] = [:]
    private(set) var layerDurations: [RenderLayer: TimeInterval] = [:]
    private(set) var counters: [Counter: Int] = [:]
    private(set) var measurements: [Measurement: Double] = [:]
    private(set) var skipReasons: Set<RenderSkipReason> = []
    /// CPU seconds each render subsystem spent in the frame's update and
    /// prepareGPU calls together, by the subsystem's name.
    private(set) var subsystemDurations: [String: TimeInterval] = [:]

    init(frameIndex: UInt64, frameDeltaTime: TimeInterval) {
        self.frameIndex = frameIndex
        self.frameDeltaTime = frameDeltaTime
        for counter in Counter.allCases {
            counters[counter] = 0
        }
        for measurement in Measurement.allCases {
            measurements[measurement] = 0
        }
    }

    func recordStage(_ stage: FrameStage, duration: TimeInterval) {
        stageDurations[stage] = duration
    }

    /// The tiles and labels on screen are the same. Passes and timings
    /// belong to the new tick alone.
    func reuseSceneCounters(from scene: FrameDiagnostics) {
        reusedWorldTexture = true
        counters = scene.counters
        counters[.encodedPasses] = 0
        counters[.renderedTiles] = 0
    }

    func recordSubsystem(_ name: String, duration: TimeInterval) {
        subsystemDurations[name, default: 0] += duration
    }

    func recordLayer(_ layer: RenderLayer, duration: TimeInterval) {
        layerDurations[layer] = duration
    }

    func recordMetalPass(_ pass: RenderPassName, duration: TimeInterval) {
        metalPassDurations[pass] = duration
        incrementCounter(.encodedPasses, by: 1)
    }

    func incrementCounter(_ counter: Counter, by value: Int = 1) {
        counters[counter, default: 0] += value
    }

    func setCounter(_ counter: Counter, value: Int) {
        counters[counter] = value
    }

    func counterValue(_ counter: Counter) -> Int {
        counters[counter, default: 0]
    }

    func setMeasurement(_ measurement: Measurement, value: Double) {
        measurements[measurement] = value
    }

    func measurementValue(_ measurement: Measurement) -> Double {
        measurements[measurement, default: 0]
    }

    func recordSkipReason(_ reason: RenderSkipReason) {
        skipReasons.insert(reason)
    }

    func summaryLine() -> String {
        let updateMs = (stageDurations[.updateScene] ?? 0) * 1000.0
        let prepareMs = (stageDurations[.prepareGPU] ?? 0) * 1000.0
        let encodeMs = (stageDurations[.encodePasses] ?? 0) * 1000.0
        let presentMs = (stageDurations[.presentFrame] ?? 0) * 1000.0
        let tileSummary = "tiles v:\(counterValue(.visibleTiles)) r:\(counterValue(.readyTiles)) q:\(counterValue(.requestedTiles))"
        let labelSummary = "labels b:\(counterValue(.baseLabelActiveCount))/\(counterValue(.baseLabelCount)) rg:\(counterValue(.roadLabelGlyphCount)) rc:\(counterValue(.roadLabelNearCameraCulledPathCount))/\(counterValue(.roadLabelNearCameraCulledAnchorCount))"
        let globeSummary = "globeCull ms:\(String(format: "%.2f", measurementValue(.globeCullingDurationMs))) n:\(counterValue(.globeCullingVisitedNodes)) f:\(counterValue(.globeCullingFrustumRejects)) h:\(counterValue(.globeCullingHorizonRejects)) l:\(counterValue(.globeCullingPlacedTiles)) a:\(counterValue(.globeCullingAcceptedWholeSubtrees))"
        let metalPassSummary = metalPassDurations
            .sorted { $0.key.rawValue < $1.key.rawValue }
            .map { "\($0.key.rawValue):\(String(format: "%.2f", $0.value * 1000.0))" }
            .joined(separator: ",")
        let layerSummary = layerDurations
            .sorted { $0.key.rawValue < $1.key.rawValue }
            .map { "\($0.key.rawValue):\(String(format: "%.2f", $0.value * 1000.0))" }
            .joined(separator: ",")
        return "frame=\(frameIndex) \(tileSummary) \(labelSummary) \(globeSummary) stageMs[u:\(String(format: "%.2f", updateMs)) p:\(String(format: "%.2f", prepareMs)) e:\(String(format: "%.2f", encodeMs)) pr:\(String(format: "%.2f", presentMs))] metalPassMs[\(metalPassSummary)] layerMs[\(layerSummary)]"
    }
}
