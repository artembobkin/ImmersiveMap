// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import simd

/// What a curve runs through: a number or a colour.
public protocol ImmersiveMapCurveValue: Hashable, Sendable {
    /// The value `share` of the way from one to the other, evenly.
    static func curveValue(from: Self, to: Self, share: Float) -> Self
    /// The value `share` of the way from one to the other by an even ratio,
    /// nil where there is none: a value not above zero, a colour.
    static func curveValueByRatio(from: Self, to: Self, share: Float) -> Self?
}

extension ImmersiveMapCurveValue {
    public static func curveValueByRatio(from: Self, to: Self, share: Float) -> Self? {
        nil
    }
}

extension Float: ImmersiveMapCurveValue {
    public static func curveValue(from: Float, to: Float, share: Float) -> Float {
        from + (to - from) * share
    }

    public static func curveValueByRatio(from: Float, to: Float, share: Float) -> Float? {
        from > 0 && to > 0 ? from * pow(to / from, share) : nil
    }
}

extension SIMD3: ImmersiveMapCurveValue where Scalar == Float {
    public static func curveValue(from: SIMD3<Float>, to: SIMD3<Float>, share: Float) -> SIMD3<Float> {
        from + (to - from) * share
    }
}

extension SIMD4: ImmersiveMapCurveValue where Scalar == Float {
    public static func curveValue(from: SIMD4<Float>, to: SIMD4<Float>, share: Float) -> SIMD4<Float> {
        from + (to - from) * share
    }
}

/// How a curve runs between two stops.
public enum ImmersiveMapCurveInterpolation: String, Hashable, Sendable, CaseIterable {
    /// A smoothstep of the zoom from one value to the next: it starts and
    /// arrives at rest.
    case smooth
    /// Evenly with the zoom.
    case linear
    /// Not at all: a stop's value holds up to the next stop and changes
    /// there at once.
    case step
    /// The same ratio for every step of zoom, the way the map's scale
    /// changes (twice per zoom level): for a length on the ground, so two
    /// stops a few zooms apart follow the map in between. Runs as `smooth`
    /// where a stop is not above zero, and for a colour.
    case geometric
}

/// A value that follows the camera zoom: stops of a value at a zoom, and a
/// way to run between neighbouring stops (`ImmersiveMapCurveInterpolation`).
/// Below the first stop the value is the first stop's, above the last the
/// last's. A single value is a curve with one stop, the same at every zoom.
/// The zoom is all a curve follows: whether the map is a globe or a plane
/// at a zoom is nothing it knows.
///
/// Evaluated against the camera zoom each frame, so a zoom gesture plays
/// the change. The default run is `smooth`: a gesture crossing a stop sees
/// no kink, and a setting reached at a stop holds there instead of
/// overshooting it.
///
/// A literal writes the value or its stops, and another run is stated with
/// them:
///
///     let density: ImmersiveMapZoomCurve = 0.3
///     let height: ImmersiveMapZoomCurve = [13: 4, 14: 1, 15: 0.15]
///     let water: ImmersiveMapRGBACurve = [0.6, 0.78, 0.95, 1]
///     let names: ImmersiveMapRGBCurve = .init([0: [0, 0, 0], 5: [1, 1, 1], 7: [0.5, 0, 0.5]],
///                                             interpolation: .step)
public struct ImmersiveMapCurve<Value: ImmersiveMapCurveValue>: Hashable, Sendable {
    public typealias Interpolation = ImmersiveMapCurveInterpolation

    public struct Stop: Hashable, Sendable {
        public let zoom: Double
        public let value: Value

        public init(zoom: Double, value: Value) {
            self.zoom = zoom
            self.value = value
        }
    }

    /// The stops, in increasing zoom, never empty.
    public let stops: [Stop]
    /// How the curve runs between its stops.
    public let interpolation: Interpolation

    /// The same value at every zoom.
    public init(_ value: Value) {
        stops = [Stop(zoom: 0, value: value)]
        interpolation = .smooth
    }

    /// The stops in any order. Two stops never lie at one zoom: a jump is a
    /// curve in steps (`ImmersiveMapCurveInterpolation.step`).
    public init(stops: [Stop], interpolation: Interpolation = .smooth) {
        precondition(stops.isEmpty == false, "A zoom curve needs at least one stop")
        let sorted = stops.sorted { $0.zoom < $1.zoom }
        precondition(zip(sorted, sorted.dropFirst()).allSatisfy { $0.zoom < $1.zoom },
                     "A zoom curve's stops lie at distinct zooms")
        self.stops = sorted
        self.interpolation = interpolation
    }

    /// The stops as a literal, `[zoom: value, ...]` in any order, with the
    /// way to run between them.
    public init(_ stops: KeyValuePairs<Double, Value>, interpolation: Interpolation) {
        self.init(stops: stops.map { Stop(zoom: $0.key, value: $0.value) }, interpolation: interpolation)
    }

    /// The value at a camera zoom.
    public func value(atZoom zoom: Double) -> Value {
        // The segment the zoom lies in: the first stop past it and the one
        // before. A curve holds a handful of stops, so a linear scan.
        guard let upper = stops.firstIndex(where: { $0.zoom > zoom }) else { return stops[stops.count - 1].value }
        guard upper > 0 else { return stops[0].value }
        let from = stops[upper - 1]
        let to = stops[upper]
        let t = simd_clamp(Float((zoom - from.zoom) / (to.zoom - from.zoom)), 0, 1)
        func smooth() -> Value {
            Value.curveValue(from: from.value, to: to.value, share: t * t * (3 - 2 * t))
        }
        switch interpolation {
        case .smooth: return smooth()
        case .linear: return Value.curveValue(from: from.value, to: to.value, share: t)
        case .step: return from.value
        case .geometric: return Value.curveValueByRatio(from: from.value, to: to.value, share: t) ?? smooth()
        }
    }

    /// The value, when the curve is the same at every zoom.
    package var constantValue: Value? {
        stops.count == 1 ? stops[0].value : nil
    }

    /// The curve through every stop's value changed by `change`.
    public func map<Changed>(_ change: (Value) -> Changed) -> ImmersiveMapCurve<Changed> {
        ImmersiveMapCurve<Changed>(stops: stops.map { .init(zoom: $0.zoom, value: change($0.value)) },
                                   interpolation: interpolation)
    }

    /// The curve as it is read from a zoom on: the same values there, with
    /// the stops no zoom from it on reaches left out.
    func from(zoom: Double) -> Self {
        let first = stops.lastIndex { $0.zoom <= zoom } ?? 0
        return Self(stops: Array(stops[first...]), interpolation: interpolation)
    }
}

/// A number that follows the camera zoom.
public typealias ImmersiveMapZoomCurve = ImmersiveMapCurve<Float>
/// A colour that follows the camera zoom, RGB in 0...1.
public typealias ImmersiveMapRGBCurve = ImmersiveMapCurve<SIMD3<Float>>
/// A colour with its opacity that follows the camera zoom, RGBA in 0...1.
public typealias ImmersiveMapRGBACurve = ImmersiveMapCurve<SIMD4<Float>>

extension ImmersiveMapCurve: ExpressibleByFloatLiteral where Value == Float {
    public init(floatLiteral value: Float) {
        self.init(value)
    }
}

extension ImmersiveMapCurve: ExpressibleByIntegerLiteral where Value == Float {
    public init(integerLiteral value: Int) {
        self.init(Float(value))
    }
}

extension ImmersiveMapCurve: ExpressibleByArrayLiteral where Value: SIMD, Value.Scalar == Float {
    /// A colour at every zoom, `[red, green, blue]` with its alpha where the
    /// curve's colours have one.
    public init(arrayLiteral elements: Float...) {
        precondition(elements.count == Value.scalarCount, "A colour of this curve has \(Value.scalarCount) components")
        var value = Value()
        for (index, element) in elements.enumerated() {
            value[index] = element
        }
        self.init(value)
    }
}

extension ImmersiveMapCurve: ExpressibleByDictionaryLiteral {
    /// `[zoom: value, ...]`, in any order.
    public init(dictionaryLiteral elements: (Double, Value)...) {
        self.init(stops: elements.map { Stop(zoom: $0.0, value: $0.1) })
    }
}
