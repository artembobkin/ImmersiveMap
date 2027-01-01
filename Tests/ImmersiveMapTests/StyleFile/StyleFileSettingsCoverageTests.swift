// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import ImmersiveMapBakedText
import XCTest

/// Every setting of the schema has a place in this engine's settings: a
/// file that holds each of them, every variant of each union in turn, is
/// built into settings with nothing left unread and nothing refused. A
/// setting added to the core's schema fails here until the engine reads it
/// (`StyleFileGroup+Settings`, `StyleFileGroup+Theme`), so the one file
/// means one map in every engine. The settings of a feature this engine has
/// not got are named in `untaken`.
final class StyleFileSettingsCoverageTests: XCTestCase {
    /// The ground shade is the schema's and not this engine's: a file states
    /// it and the engine leaves it unread.
    private static let untaken = ["Close", "Contact", "ReachMeters", "Strength", "Wide"].map { "scene.shadows.groundShade\($0)" }

    func testEverySettingOfTheSchemaIsReadByTheEngine() throws {
        let schema = try StyleFileSchema.shared()
        let settings = schema.message("Settings")
        let unionWidth = schema.messages.values.filter { $0.shape == .union }.map(\.fields.count).max() ?? 1
        var unread: Set<String> = []
        for variant in 0..<unionWidth {
            let generator = WholeFile(schema: schema, variant: variant)
            guard case .object(let values) = generator.value(of: settings) else {
                return XCTFail("The settings are a group")
            }
            // The one asset the generated values name is carried, and the
            // glyphs they may name are in hand.
            let carried = ["text": URL(fileURLWithPath: "/overview.pmtiles")]
            let built = StyleFileSettingsBuilder(schema: schema, glyphs: [.baked], assets: carried).build(values)
            XCTAssertEqual(built.problems, [], "variant \(variant)")
            XCTAssertNotNil(built.settings, "variant \(variant)")
            unread.formUnion(built.unread)
        }
        XCTAssertEqual(unread.sorted(), Self.untaken, "Settings of the schema this engine does not read")
    }

    /// A file's settings: every setting of a message with a value it may
    /// hold, the `variant`-th kind of each union (the last where it has
    /// fewer).
    private struct WholeFile {
        let schema: StyleFileSchema
        let variant: Int

        func value(of message: StyleFileSchema.Message) -> StyleFileValue {
            switch message.shape {
            case .tuple:
                return .array(message.fields.map { number(for: $0) })
            case .curve:
                // A colour's: a number's takes its field's range below.
                let stop = schema.message(of: message.byKey["stops"]!)
                return .object(["10": value(of: stop.byKey["value"]!), "interpolation": .string("step")])
            case .numberRecord:
                return .object(["10": .number(1)])
            case .stringRecord:
                return .object(["X-Test": .string("1")])
            case .list:
                let items = message.byKey["items"]!
                return .array([value(of: items)])
            case .union:
                let field = message.fields[min(variant, message.fields.count - 1)]
                var object = value(of: schema.message(of: field)).object ?? [:]
                object["kind"] = .string(field.variant ?? field.key)
                return .object(object)
            case .group:
                var object: [String: StyleFileValue] = [:]
                for field in message.fields {
                    object[field.key] = value(of: field)
                }
                return .object(object)
            }
        }

        func value(of field: StyleFileSchema.Field) -> StyleFileValue {
            switch field.type {
            case "double", "uint32":
                return number(for: field)
            case "bool":
                return .bool(true)
            case "string":
                return .string(string(for: field.key))
            case "enum":
                let enumeration = schema.enums[field.ref ?? ""]!
                let literal = enumeration.literals.sorted { $0.key < $1.key }.first!.value
                return enumeration.numeric ? .number(Double(literal)!) : .string(literal)
            case "map":
                return .object(["X-Test": .string("1")])
            default:
                let inner = schema.message(of: field)
                // A number's curve keeps its values to the field's range.
                if inner.name == "ZoomCurve" {
                    return .object(["10": number(for: field), "12": number(for: field), "interpolation": .string("linear")])
                }
                // A list of strings is named by its field (a pin's paths).
                if inner.shape == .list, inner.byKey["items"]?.type == "string" {
                    return .array([.string(string(for: field.key))])
                }
                return value(of: inner)
            }
        }

        /// One, held to the field's range.
        func number(for field: StyleFileSchema.Field) -> StyleFileValue {
            var value = 1.0
            if let minimum = field.minimum { value = max(value, minimum) }
            if let maximum = field.maximum { value = min(value, maximum) }
            return .number(value)
        }

        func string(for key: String) -> String {
            switch key {
            case "paths":
                return "M0 0H1V1H0Z"
            case "maskURL":
                return "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
            case let key where key == "url" || key.hasSuffix("URL") || key.hasSuffix("URLTemplate"):
                return "https://example.com/tiles"
            case "code":
                return "de"
            default:
                return "text"
            }
        }
    }
}
