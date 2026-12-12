// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// The schema says how soon a changed setting shows on an open map
/// (`StyleFileSchema.Apply`), and the engine keeps the promise: every
/// setting of the day's file is changed alone, and the plan the
/// engine makes for the change is never costlier than the schema's class.
/// A setting made slower here fails this, and so does one the schema
/// promises too much of.
final class StyleFileApplyClassTests: XCTestCase {
    func testNoSettingAppliesLaterThanTheSchemaSays() throws {
        let schema = try StyleFileSchema.shared()
        let day = try StyleFileTests.day()
        let builder = StyleFileSettingsBuilder(schema: schema, glyphs: [], assets: [:])
        var late: [String] = []
        var measured = 0

        func visit(_ path: [String], _ value: StyleFileValue) {
            if case .object(let group) = value {
                for (key, child) in group {
                    visit(path + [key], child)
                }
                return
            }
            // The first other value the engine takes for the setting.
            for candidate in Self.otherValues(of: value) {
                var values = day
                StyleFileTests.set(path.joined(separator: "."), candidate, in: &values)
                guard let settings = builder.build(values).settings, settings != .day else { continue }
                let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: .day, to: settings)
                let cost = Self.cost(of: plan)
                let promised = schema.applyClass(of: path)
                measured += 1
                if cost > promised {
                    late.append("\(path.joined(separator: ".")): \(cost.rawValue), the schema says \(promised.rawValue)")
                }
                break
            }
        }
        visit([], .object(day))

        XCTAssertEqual(late.sorted(), [])
        XCTAssertGreaterThan(measured, 400, "The walk reaches the settings")
    }

    func testAClassHoldsForEverythingUnderItsField() throws {
        let schema = try StyleFileSchema.shared()
        XCTAssertEqual(schema.applyClass(of: ["camera", "maximumPitch"]), .frame)
        XCTAssertEqual(schema.applyClass(of: ["mapStyle", "theme", "roadMetrics", "symbolWidthPoints", "motorway"]), .tiles)
        XCTAssertEqual(schema.applyClass(of: ["mapStyle", "theme", "layers", "water"]), .frame)
        XCTAssertEqual(schema.applyClass(of: ["mapStyle", "theme", "layers", "biomes", "maximumTileZoom"]), .tiles)
        XCTAssertEqual(schema.applyClass(of: ["mapStyle", "theme", "labels", "city", "fillColor"]), .frame)
        XCTAssertEqual(schema.applyClass(of: ["tiles", "groundFlattening", "gridByTileZoom", "12"]), .renderer)
        XCTAssertEqual(schema.applyClass(of: ["postProcessing", "multisampleCount"]), .renderer)
    }

    private static func cost(of plan: ImmersiveMapSettingsApplicationPlan) -> StyleFileSchema.Apply {
        if plan.requiresRendererRecreation {
            return .renderer
        }
        let preparesTiles = plan.actions.contains(.rebuildPreparedData) || plan.actions.contains(.invalidateCaches)
        return preparesTiles ? .tiles : .frame
    }

    private static func otherValues(of value: StyleFileValue) -> [StyleFileValue] {
        switch value {
        case .bool(let flag):
            return [.bool(flag == false)]
        case .number(let number):
            return [.number(number + 1), .number(number - 1), .number(number * 0.5), .number(number + 0.01), .number(number * 2)]
        case .string(let string):
            return [.string(string + "x")]
        case .array(let items):
            guard case .number(let first)? = items.first else { return [] }
            var other = items
            other[0] = .number(first > 0.5 ? first - 0.25 : first + 0.25)
            return [.array(other)]
        default:
            return []
        }
    }
}
