// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import simd

/// A setting's value as the engine holds it, made from its value in a
/// style file.
protocol StyleFileScalar {
    /// The value, nil where the file's is not one of this kind.
    init?(styleFile value: StyleFileValue)
    /// What the file's value should have been, for a problem's message.
    static var styleFileExpectation: String { get }
}

/// An enum of the engine's settings, named in a file by the engine's
/// literal of each case, the schema's (`"topLeading"`, `"64"`).
protocol StyleFileLiteral: StyleFileScalar {
    static var styleFileLiterals: [String: Self] { get }
}

extension StyleFileLiteral {
    init?(styleFile value: StyleFileValue) {
        let literal: String
        switch value {
        case .string(let string):
            literal = string
        case .number(let number):
            literal = StyleFileValue.numberKey(number)
        default:
            return nil
        }
        guard let known = Self.styleFileLiterals[literal] else { return nil }
        self = known
    }

    static var styleFileExpectation: String {
        "one of " + styleFileLiterals.keys.sorted().joined(separator: ", ")
    }
}

extension Bool: StyleFileScalar {
    init?(styleFile value: StyleFileValue) {
        guard case .bool(let bool) = value else { return nil }
        self = bool
    }

    static var styleFileExpectation: String { "true or false" }
}

extension Double: StyleFileScalar {
    init?(styleFile value: StyleFileValue) {
        guard let number = value.number else { return nil }
        self = number
    }

    static var styleFileExpectation: String { "a number" }
}

extension Float: StyleFileScalar {
    init?(styleFile value: StyleFileValue) {
        guard let number = value.number else { return nil }
        self = Float(number)
    }

    static var styleFileExpectation: String { "a number" }
}

extension Int: StyleFileScalar {
    /// The nearest whole number: the schema holds every number as a double,
    /// and a setting this engine counts in whole units (a tile zoom, a
    /// count) takes the file's value rounded, as another engine that keeps
    /// it as a double draws it at its next whole step.
    init?(styleFile value: StyleFileValue) {
        guard let number = value.number, let whole = Int(exactly: number.rounded()) else { return nil }
        self = whole
    }

    static var styleFileExpectation: String { "a number" }
}

extension String: StyleFileScalar {
    init?(styleFile value: StyleFileValue) {
        guard let string = value.string else { return nil }
        self = string
    }

    static var styleFileExpectation: String { "a string" }
}

extension URL: StyleFileScalar {
    init?(styleFile value: StyleFileValue) {
        guard let string = value.string, let url = URL(string: string) else { return nil }
        self = url
    }

    static var styleFileExpectation: String { "a URL" }
}

private func numbers(_ value: StyleFileValue, count: Int) -> [Double]? {
    guard case .array(let items) = value, items.count == count else { return nil }
    let numbers = items.compactMap(\.number)
    return numbers.count == count ? numbers : nil
}

extension SIMD3: StyleFileScalar where Scalar == Float {
    /// A colour `[r, g, b]` or a direction `[x, y, z]`.
    init?(styleFile value: StyleFileValue) {
        guard let numbers = numbers(value, count: 3) else { return nil }
        self.init(Float(numbers[0]), Float(numbers[1]), Float(numbers[2]))
    }

    static var styleFileExpectation: String { "3 numbers" }
}

extension SIMD4: StyleFileScalar where Scalar: BinaryFloatingPoint {
    /// A colour with its opacity `[r, g, b, a]`.
    init?(styleFile value: StyleFileValue) {
        guard let numbers = numbers(value, count: 4) else { return nil }
        self.init(Scalar(numbers[0]), Scalar(numbers[1]), Scalar(numbers[2]), Scalar(numbers[3]))
    }

    static var styleFileExpectation: String { "4 numbers" }
}

extension ImmersiveMapCurve: StyleFileScalar where Value: StyleFileScalar {
    /// A curve `{ zoom: value }` of at least one stop, with its
    /// `interpolation` where it is not `smooth`, or the bare value of a
    /// colour the same at every zoom.
    init?(styleFile value: StyleFileValue) {
        guard let object = value.object else {
            guard case .array = value, let constant = Value(styleFile: value) else { return nil }
            self.init(constant)
            return
        }
        var stops: [Stop] = []
        var interpolation = Interpolation.smooth
        for (key, entry) in object {
            if key == StyleFileValue.interpolationKey {
                guard let known = entry.string.flatMap(Interpolation.init(rawValue:)) else { return nil }
                interpolation = known
                continue
            }
            guard let zoom = Double(key), let value = Value(styleFile: entry) else { return nil }
            stops.append(Stop(zoom: zoom, value: value))
        }
        guard stops.isEmpty == false else { return nil }
        self.init(stops: stops, interpolation: interpolation)
    }

    static var styleFileExpectation: String { "a curve of at least one stop" }
}

extension Dictionary: StyleFileScalar where Key: StyleFileRecordKey, Value: StyleFileRecordValue {
    /// Strings by name (`StringMap`), numbers by number (`NumberMap`).
    init?(styleFile value: StyleFileValue) {
        guard let object = value.object else { return nil }
        var out: [Key: Value] = [:]
        for (name, entry) in object {
            guard let key = Key(styleFileKey: name), let value = Value(styleFile: entry) else { return nil }
            out[key] = value
        }
        self = out
    }

    static var styleFileExpectation: String { "a map" }
}

/// A key of a map setting, as the file names it.
protocol StyleFileRecordKey: Hashable {
    init?(styleFileKey: String)
}

/// A value of a map setting.
protocol StyleFileRecordValue: StyleFileScalar {}

extension String: StyleFileRecordKey, StyleFileRecordValue {
    init?(styleFileKey: String) {
        self = styleFileKey
    }
}

extension Int: StyleFileRecordKey, StyleFileRecordValue {
    init?(styleFileKey: String) {
        guard let number = Double(styleFileKey) else { return nil }
        self.init(styleFile: .number(number))
    }
}

// MARK: - The enums of the settings

extension LabelFontWeight: StyleFileLiteral {
    static let styleFileLiterals: [String: LabelFontWeight] = ["bold": .bold, "thin": .thin]
}

extension RouteShieldAppearance.Shape: StyleFileLiteral {
    static let styleFileLiterals: [String: RouteShieldAppearance.Shape] = [
        "rectangle": .rectangle, "capsule": .capsule, "escutcheon": .escutcheon,
    ]
}

extension ImmersiveMapSettings.LabelFallbackPolicy: StyleFileLiteral {
    static let styleFileLiterals: [String: ImmersiveMapSettings.LabelFallbackPolicy] = [
        "international": .international, "localFirst": .localFirst,
    ]
}

extension ImmersiveMapSettings.TileSettings.GroundReliefEncoding: StyleFileLiteral {
    static let styleFileLiterals: [String: ImmersiveMapSettings.TileSettings.GroundReliefEncoding] = [
        "terrarium": .terrarium, "mapbox": .mapbox,
    ]
}

extension ImmersiveMapSettings.AttributionSettings.Size: StyleFileLiteral {
    static let styleFileLiterals: [String: ImmersiveMapSettings.AttributionSettings.Size] = [
        "small": .small, "regular": .regular, "large": .large,
    ]
}

extension ImmersiveMapSettings.AttributionSettings.Position: StyleFileLiteral {
    static let styleFileLiterals: [String: ImmersiveMapSettings.AttributionSettings.Position] = [
        "bottomTrailing": .bottomTrailing, "bottomLeading": .bottomLeading,
        "topTrailing": .topTrailing, "topLeading": .topLeading,
        "bottomCenter": .bottomCenter, "topCenter": .topCenter,
    ]
}

extension ImmersiveMapSettings.PinSettings.Size: StyleFileLiteral {
    static let styleFileLiterals: [String: ImmersiveMapSettings.PinSettings.Size] = [
        "64": .px64, "128": .px128, "256": .px256, "512": .px512, "1024": .px1024, "2048": .px2048,
    ]
}

extension ImmersiveMapSettings.TileGridSettings.LabelFormat: StyleFileLiteral {
    static let styleFileLiterals: [String: ImmersiveMapSettings.TileGridSettings.LabelFormat] = [
        "zxy": .zxy, "xyz": .xyz, "hidden": .hidden,
    ]
}

extension ImmersiveMapSettings.TileGridSettings.SelectionGesture: StyleFileLiteral {
    static let styleFileLiterals: [String: ImmersiveMapSettings.TileGridSettings.SelectionGesture] = [
        "tap": .tap, "doubleTap": .doubleTap, "secondaryTap": .secondaryTap,
    ]
}

extension ImmersiveMapSettings.TileGridSettings.SelectionMode: StyleFileLiteral {
    static let styleFileLiterals: [String: ImmersiveMapSettings.TileGridSettings.SelectionMode] = [
        "multiple": .multiple, "single": .single,
    ]
}
