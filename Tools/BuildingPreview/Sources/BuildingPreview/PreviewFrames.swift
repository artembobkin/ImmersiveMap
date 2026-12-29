// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import ImmersiveMap
import QuartzCore
import SwiftUI

/// Count actual submissions to Metal. The map renders on demand. A display
/// link would measure the display, and forcing redraws would change the load.
@MainActor
final class PreviewFrames {
    private var times: [(at: CFTimeInterval, cpu: TimeInterval)] = []
    private var last: ImmersiveMapRenderedFrame?

    private struct Flight {
        let houses: Bool
        let start = CACurrentMediaTime()
        var count = 0
    }
    private var flight: Flight?
    private(set) var withHouses: Double?
    private(set) var withoutHouses: Double?

    func beginFlight(houses: Bool) {
        clear()
        flight = Flight(houses: houses)
    }

    func finishFlight(completed: Bool) {
        defer { flight = nil }
        guard completed, let flight, flight.count > 1 else { return }
        let rate = Double(flight.count) / max(0.001, CACurrentMediaTime() - flight.start)
        if flight.houses { withHouses = rate } else { withoutHouses = rate }
    }

    func resetComparison() {
        flight = nil
        withHouses = nil
        withoutHouses = nil
        clear()
    }

    func clear() {
        times.removeAll(keepingCapacity: true)
        last = nil
    }

    func record(_ frame: ImmersiveMapRenderedFrame) {
        flight?.count += 1
        let now = CACurrentMediaTime()
        if let previous = times.last, now - previous.at > 0.8 || frame.frameIndex < (last?.frameIndex ?? 0) {
            clear()
        }
        if times.count >= 256 { times.removeFirst(128) }
        times.append((now, frame.cpuDuration))
        last = frame
    }

    struct Reading {
        var active = false
        var fps: Int?
        var cpu: Double?
        var tiles = 0
        var ready = 0
    }

    func reading() -> Reading {
        guard let frame = last, let end = times.last else { return Reading() }
        var result = Reading(active: CACurrentMediaTime() - end.at < 0.8,
                             tiles: frame.buildingTileCount,
                             ready: max(0, frame.buildingTileCount - frame.pendingBuildingTileCount))
        // Keep the last sample visible when the map stops asking for frames.
        let recent = times.suffix(from: times.lastIndex { end.at - $0.at >= 0.65 } ?? 0)
        if let first = recent.first, end.at - first.at >= 0.2 {
            result.fps = Int((Double(recent.count - 1) / (end.at - first.at)).rounded())
            result.cpu = recent.reduce(0.0) { $0 + $1.cpu } * 1_000 / Double(recent.count)
        }
        return result
    }
}

/// Only this view updates for the readout. The counters do no UI work
/// inside the engine's frame callback.
struct PreviewReadout: View {
    let frames: PreviewFrames
    let camera: ImmersiveMapCameraController

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.35)) { _ in
            let reading = frames.reading()
            VStack(alignment: .leading, spacing: 6) {
                live(reading)
                if frames.withHouses != nil || frames.withoutHouses != nil {
                    HStack(spacing: 12) {
                        Text("Пролёт").foregroundStyle(.secondary)
                        if let fps = frames.withHouses {
                            Text(String(format: "С моделями %.1f FPS", fps))
                        }
                        if let fps = frames.withoutHouses {
                            Text(String(format: "Без моделей %.1f FPS", fps))
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                }
            }
            .font(.system(size: 12, design: .rounded))
            .monospacedDigit()
            .padding(14)
        }
        .allowsHitTesting(false)
    }

    private func live(_ reading: PreviewFrames.Reading) -> some View {
        HStack(spacing: 12) {
            Circle()
                .fill(reading.active ? Color.mint : Color.gray)
                .frame(width: 7, height: 7)
            Text(reading.fps.map { "\($0) FPS" } ?? "··· FPS")
                .fontWeight(.semibold)
            Text(reading.cpu.map { String(format: "CPU %.1f мс", $0) } ?? "CPU ···")
            Divider().frame(height: 13)
            if let zoom = camera.currentCameraPosition()?.zoom {
                Text(String(format: "z%.1f", zoom))
            }
            Text("Тайлы зданий \(reading.ready)/\(reading.tiles)")
            if !reading.active && reading.fps != nil {
                Text("Последние кадры").foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: Capsule())
    }
}
