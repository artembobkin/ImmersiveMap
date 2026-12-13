// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

/// A setting of a style file in the engines' shared shape, which every
/// port reads a file into (the core's `to_engine_json`): a group an object of
/// its settings by name, a colour `[r, g, b]`, a curve `{ "15": 0.2 }`
/// with its `interpolation` where it is not `smooth`, a colour's curve the
/// same or the bare colour where it is one at every zoom, a union `{ "kind": "elastic", … }`, a list an array, and `null` where a
/// setting is set to none.
indirect enum StyleFileValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([StyleFileValue])
    case object([String: StyleFileValue])

    var object: [String: StyleFileValue]? {
        if case .object(let object) = self { return object }
        return nil
    }

    var number: Double? {
        if case .number(let number) = self { return number }
        return nil
    }

    var string: String? {
        if case .string(let string) = self { return string }
        return nil
    }

    /// The key of a curve's interpolation among its stops.
    static let interpolationKey = "interpolation"
    /// The interpolation of a curve that states none.
    static let smoothInterpolation = ImmersiveMapCurveInterpolation.smooth.rawValue
    /// The interpolation no colour runs by.
    static let geometricInterpolation = ImmersiveMapCurveInterpolation.geometric.rawValue

    /// A number as the engine writes a stop's zoom and a map's key: a whole
    /// one without a point (`"15"`, `"15.5"`).
    static func numberKey(_ value: Double) -> String {
        if value.rounded() == value, abs(value) < 1e15 {
            return String(Int64(value))
        }
        return String(value)
    }
}

/// A value a file may not hold, at its path in the settings, as every port
/// writes it (`scene.groundFog.maximumOpacity[zoom 10]`).
public struct ImmersiveMapStyleFileProblem: Equatable, Sendable, CustomStringConvertible {
    public let path: String
    public let message: String

    public init(path: String, message: String) {
        self.path = path
        self.message = message
    }

    public var description: String { "\(path): \(message)" }

    static func join(_ path: String, _ key: String) -> String {
        path.isEmpty ? key : "\(path).\(key)"
    }
}
