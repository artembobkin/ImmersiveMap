// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

// The `VideoExport` folder: the AVFoundation side of offline tour video
// export, the public configuration, progress and error types and the
// QuickTime writer that encodes rendered frames (HEVC or H.264, fixed-step
// presentation times, BT.709). The rendering side (offscreen targets, the
// scripted clock, pixel-buffer textures) is `Render`, the recorder and the
// export frame loop are `UI`. No Metal here, no views, no camera, tile, label
// or pin state, no networking.

/// Configuration of an offline tour video export: output dimensions, frame
/// rate, codec, and readiness policy.
///
/// The output container is always QuickTime (`.mov`); it carries both
/// supported codecs natively.
public struct ImmersiveMapVideoExportConfiguration: Sendable, Equatable {
    public enum Codec: Sendable, Equatable {
        /// HEVC (H.265): what Apple devices record in the engine's style files. Smaller files
        /// at equal quality; slightly less universal outside the Apple
        /// ecosystem.
        case hevc
        /// H.264: maximum compatibility, larger files.
        case h264
    }

    /// Output width in pixels. Must be even, within 64...8192.
    public var width: Int
    /// Output height in pixels. Must be even, within 64...8192.
    public var height: Int
    /// Output frame rate. Must be within 1...120.
    public var framesPerSecond: Int
    public var codec: Codec
    /// Target average bit rate in bits per second. `nil` picks a default from
    /// the frame geometry: 0.10 bits/pixel for HEVC, 0.20 for H.264
    /// (~12 / ~25 Mbit/s at 1080p60).
    public var averageBitRate: Int?
    /// How long a single frame may wait for outstanding tiles, the map's,
    /// the terrain's and the model archive's, before it is captured with whatever has
    /// loaded. Also caps the pre-roll that settles
    /// the scene before the first frame.
    public var tileReadinessTimeout: TimeInterval
    /// Wall date used for the earth scene (sun position) across the whole
    /// export. `nil` fixes it to the moment the export starts.
    public var sceneDate: Date?
    /// Whether pins are rendered into the exported video. The export
    /// uses a detached copy of the pin state taken at export start, so live
    /// pin updates during the export are not captured.
    public var includesPins: Bool
    /// Whether SwiftUI annotations (`.annotations(...)`) are composited into the
    /// exported video. Marker views are rasterized once at export start and
    /// follow the same per-frame projection (including the globe-horizon fade)
    /// as on screen.
    public var includesAnnotations: Bool
    /// Rasterization scale of SwiftUI annotations, in pixels per point, against the
    /// export's own reference canvas rather than against its pixel dimensions.
    ///
    /// A marker view is laid out in points, exactly like a label, so it has to
    /// grow with the export the way the map does: the runtime multiplies this
    /// by the ratio between the export's pixels-per-point and the 2x reference.
    /// At the default `2` a marker therefore rasterizes at the same scale the
    /// map renders at, and keeps its size relative to the labels beside it in a
    /// 1080p and a 4K export alike. Raise it to oversample a marker whose
    /// artwork needs more resolution than the map. Allowed range 0.5...8.
    public var annotationScale: Double

    public static let `default` = ImmersiveMapVideoExportConfiguration()

    public init(width: Int = 1920,
                height: Int = 1080,
                framesPerSecond: Int = 60,
                codec: Codec = .hevc,
                averageBitRate: Int? = nil,
                tileReadinessTimeout: TimeInterval = 10,
                sceneDate: Date? = nil,
                includesPins: Bool = true,
                includesAnnotations: Bool = true,
                annotationScale: Double = 2.0) {
        self.width = width
        self.height = height
        self.framesPerSecond = framesPerSecond
        self.codec = codec
        self.averageBitRate = averageBitRate
        self.tileReadinessTimeout = tileReadinessTimeout
        self.sceneDate = sceneDate
        self.includesPins = includesPins
        self.includesAnnotations = includesAnnotations
        self.annotationScale = annotationScale
    }

    /// A video of `format`'s size, `.instagramReels` for 1080 × 1920. The
    /// encoder takes even sides only, so an odd side is one pixel smaller:
    /// `.linkedInLink`, 1200 × 627, is exported at 1200 × 626.
    public init(format: ImmersiveMapFrameFormat,
                framesPerSecond: Int = 60,
                codec: Codec = .hevc,
                averageBitRate: Int? = nil,
                tileReadinessTimeout: TimeInterval = 10,
                sceneDate: Date? = nil,
                includesPins: Bool = true,
                includesAnnotations: Bool = true,
                annotationScale: Double = 2.0) {
        self.init(width: Self.evenSide(format.pixelWidth),
                  height: Self.evenSide(format.pixelHeight),
                  framesPerSecond: framesPerSecond,
                  codec: codec,
                  averageBitRate: averageBitRate,
                  tileReadinessTimeout: tileReadinessTimeout,
                  sceneDate: sceneDate,
                  includesPins: includesPins,
                  includesAnnotations: includesAnnotations,
                  annotationScale: annotationScale)
    }

    /// The output size as a frame format. Setting it sets `width` and
    /// `height`, an odd side one pixel smaller, as `init(format:)` does.
    public var format: ImmersiveMapFrameFormat {
        get { ImmersiveMapFrameFormat(pixelWidth: width, pixelHeight: height) }
        set {
            width = Self.evenSide(newValue.pixelWidth)
            height = Self.evenSide(newValue.pixelHeight)
        }
    }

    /// A side the encoder takes: even, one pixel smaller when odd.
    private static func evenSide(_ side: Int) -> Int {
        side.isMultiple(of: 2) ? side : side - 1
    }

    var resolvedAverageBitRate: Int {
        if let averageBitRate {
            return averageBitRate
        }
        let bitsPerPixel: Double = codec == .hevc ? 0.10 : 0.20
        return Int(Double(width) * Double(height) * Double(framesPerSecond) * bitsPerPixel)
    }

    func validate() throws {
        let sizeRange = 64...8192
        guard sizeRange.contains(width), sizeRange.contains(height) else {
            throw ImmersiveMapVideoExportError.invalidConfiguration(
                "width and height must be within \(sizeRange), got \(width)×\(height)")
        }
        guard width.isMultiple(of: 2), height.isMultiple(of: 2) else {
            throw ImmersiveMapVideoExportError.invalidConfiguration(
                "width and height must be even, got \(width)×\(height)")
        }
        guard (1...120).contains(framesPerSecond) else {
            throw ImmersiveMapVideoExportError.invalidConfiguration(
                "framesPerSecond must be within 1...120, got \(framesPerSecond)")
        }
        if let averageBitRate, averageBitRate <= 0 {
            throw ImmersiveMapVideoExportError.invalidConfiguration(
                "averageBitRate must be positive, got \(averageBitRate)")
        }
        guard tileReadinessTimeout > 0 else {
            throw ImmersiveMapVideoExportError.invalidConfiguration(
                "tileReadinessTimeout must be positive, got \(tileReadinessTimeout)")
        }
        guard (0.5...8).contains(annotationScale) else {
            throw ImmersiveMapVideoExportError.invalidConfiguration(
                "annotationScale must be within 0.5...8, got \(annotationScale)")
        }
    }
}
