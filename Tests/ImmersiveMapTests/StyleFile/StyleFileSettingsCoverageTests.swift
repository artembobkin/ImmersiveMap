// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// Every setting of the .imstyle schema lands in a setting of this engine:
/// a patch that holds each of them, every variant of each union in turn,
/// is laid over the defaults with nothing left unread and nothing refused.
/// A setting added to the core's schema fails here until the engine takes
/// it (`StyleFileSettingsPatch+Settings`), so the one file means one map in
/// every engine.
final class StyleFileSettingsCoverageTests: XCTestCase {
    func testEverySettingOfTheSchemaIsTakenByTheEngine() throws {
        let schema = try StyleFileSchema.shared()
        let settings = schema.message("Settings")
        let unionWidth = schema.messages.values.filter { $0.shape == .union }.map(\.fields.count).max() ?? 1
        var unread: Set<String> = []
        for variant in 0..<unionWidth {
            let generator = FullPatch(schema: schema, variant: variant)
            guard case .object(let patch) = generator.value(of: settings) else {
                return XCTFail("The settings are a group")
            }
            var applied = ImmersiveMapSettings.default
            // The one asset the generated values name is carried.
            let carried = ["text": URL(fileURLWithPath: "/overview.pmtiles")]
            let report = StyleFileSettingsPatch(schema: schema, glyphs: [], assets: carried).applyReporting(patch, to: &applied)
            XCTAssertEqual(report.problems, [], "variant \(variant)")
            unread.formUnion(report.unread)
        }
        XCTAssertEqual(unread.sorted(), [], "Settings of the schema this engine does not take")
    }

    /// A patch that holds every setting of a message with a value it may
    /// hold, the `variant`-th kind of each union (the last where it has
    /// fewer).
    private struct FullPatch {
        let schema: StyleFileSchema
        let variant: Int

        func value(of message: StyleFileSchema.Message) -> StyleFileValue {
            switch message.shape {
            case .tuple:
                return .array(message.fields.map { number(for: $0) })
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
                // A curve's values keep to the field's range.
                if inner.name == "ZoomCurve" {
                    return .object(["10": number(for: field)])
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
