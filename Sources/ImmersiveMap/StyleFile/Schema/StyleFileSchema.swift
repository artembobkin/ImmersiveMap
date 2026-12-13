// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// The .imstyle schema as a table: every message and enum of the package
/// `immersive_map.style.v1` by its short name, as ImmersiveMapCore's
/// `crates/map-style-file` writes it (`schema_json`). The schema is the one
/// description of the file every port reads it by, so the table is a copy
/// of the core's, written by `Tools/StyleFile/import_style_file_schema.sh`,
/// and never edited here: a setting is added to the core's `settings.proto`.
struct StyleFileSchema: Sendable {
    /// What a value of the schema is to the engine, by the message it is,
    /// as the core's `Shape`.
    enum Shape: Sendable {
        /// `[r, g, b]`, `[x, y, z]`, `[first, second]`: the fields in order.
        case tuple
        /// `{ zoom: value }` with its `interpolation` where it is not
        /// `smooth`: the stops of `ZoomCurve`, `RgbCurve` and `RgbaCurve`. A
        /// colour the same at every zoom is the bare colour.
        case curve
        /// `{ number: value }`: `NumberMap`'s entries.
        case numberRecord
        /// `{ name: value }`: `StringMap`.
        case stringRecord
        /// An array: the `items` of `StringList` and of every `…List`.
        case list
        /// `{ kind, … }`: a union.
        case union
        /// An object of the fields.
        case group
    }

    /// How soon a changed setting shows on an open map, the standard's
    /// promise to an editor (the core's `Apply`): an engine may apply a
    /// setting sooner, never later. In the order of the cost.
    enum Apply: String, Decodable, Sendable, Comparable {
        /// Read by the frame: the next frame draws by it.
        case frame
        /// Baked into the prepared tiles: the tiles on screen stay and are
        /// prepared again behind them.
        case tiles
        /// What the renderer is built of: the renderer is made anew.
        case renderer

        private var cost: Int {
            switch self {
            case .frame: return 0
            case .tiles: return 1
            case .renderer: return 2
            }
        }

        static func < (lhs: Apply, rhs: Apply) -> Bool { lhs.cost < rhs.cost }
    }

    /// The class of the setting at a path of engine names from the
    /// settings' root (`["labels", "language", "code"]`): that of the
    /// nearest field on the way that states one, `frame` under none. The
    /// path may run past the schema's fields, into a curve's stops.
    func applyClass(of path: [String]) -> Apply {
        var result = Apply.frame
        var current: Message? = message("Settings")
        for key in path {
            guard let field = current?.byKey[key] else { break }
            result = field.apply ?? result
            current = field.type == "message" ? field.ref.flatMap { messages[$0] } : nil
        }
        return result
    }

    struct Field: Decodable, Sendable {
        let number: Int
        let name: String
        /// The engine's name of the setting.
        let key: String
        /// `double`, `bool`, `string`, `uint32`, `bytes`, `enum`, `message`
        /// or `map` (a map of strings).
        let type: String
        let ref: String?
        let repeated: Bool?
        /// The bounds of a number, or of a curve's values, nil for open.
        let range: [Double?]?
        /// The number of a nullable setting's null.
        let nullNumber: Int?
        /// The engine's `kind` of a union's variant.
        let variant: String?
        /// How soon a change of the setting shows on an open map, where the
        /// field states it (`StyleFileSchema.applyClass(of:)`).
        let apply: Apply?
        /// Whether the string names a file carried in the style file.
        let asset: Bool?

        var isRepeated: Bool { repeated ?? false }
        var minimum: Double? { range.flatMap { $0.first ?? nil } }
        var maximum: Double? { range.flatMap { $0.count > 1 ? $0[1] : nil } }
    }

    struct Message: Sendable {
        let name: String
        let shape: Shape
        /// The fields in the order of their numbers.
        let fields: [Field]
        /// The fields by number, a nullable setting under both its numbers.
        let byNumber: [Int: Field]
        let byKey: [String: Field]
    }

    struct Enumeration: Sendable {
        let numeric: Bool
        /// The engine's literal of each value by its number.
        let literals: [Int: String]
    }

    let formatVersion: UInt32
    let messages: [String: Message]
    let enums: [String: Enumeration]

    func message(_ name: String) -> Message {
        guard let message = messages[name] else {
            preconditionFailure("The .imstyle schema has no message \(name)")
        }
        return message
    }

    /// The message a field of a message type names.
    func message(of field: Field) -> Message {
        guard let ref = field.ref else {
            preconditionFailure("The .imstyle schema's field \(field.name) names no type")
        }
        return message(ref)
    }
}

// MARK: - The table

extension StyleFileSchema {
    /// The engine's copy of the table, read once from its resources.
    static func shared() throws -> StyleFileSchema {
        try loaded.get()
    }

    private static let loaded: Result<StyleFileSchema, Error> = Result {
        let bundle = try ImmersiveMapResourceBundle.bundle()
        guard let url = bundle.url(forResource: "style_file_schema", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile,
                             userInfo: [NSLocalizedDescriptionKey: "The engine's bundle holds no style_file_schema.json"])
        }
        return try StyleFileSchema(json: Data(contentsOf: url))
    }

    init(json: Data) throws {
        let table = try JSONDecoder().decode(Table.self, from: json)
        formatVersion = table.formatVersion
        var messages: [String: Message] = [:]
        for (name, message) in table.messages {
            let fields = message.fields.sorted { $0.number < $1.number }
            var byNumber: [Int: Field] = [:]
            for field in fields {
                byNumber[field.number] = field
                if let nullNumber = field.nullNumber {
                    byNumber[nullNumber] = field
                }
            }
            messages[name] = Message(name: name,
                                     shape: Self.shape(of: name, message: message, fields: fields),
                                     fields: fields,
                                     byNumber: byNumber,
                                     byKey: Dictionary(fields.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first }))
        }
        self.messages = messages
        enums = table.enums.mapValues { table in
            Enumeration(numeric: table.numeric,
                        literals: Dictionary(table.values.compactMap { value in value.literal.map { (value.number, $0) } },
                                             uniquingKeysWith: { first, _ in first }))
        }
    }

    private static func shape(of name: String, message: Table.Message, fields: [Field]) -> Shape {
        switch name {
        case "Rgb", "Rgba", "Vector3", "Pair":
            return .tuple
        case "ZoomCurve", "RgbCurve", "RgbaCurve":
            return .curve
        case "NumberMap":
            return .numberRecord
        case "StringMap":
            return .stringRecord
        default:
            if message.union ?? false {
                return .union
            }
            if name.hasSuffix("List"), fields.contains(where: { $0.key == "items" && $0.isRepeated }) {
                return .list
            }
            return .group
        }
    }

    /// The table as the core writes it.
    private struct Table: Decodable {
        struct Message: Decodable {
            let union: Bool?
            let fields: [Field]
        }

        struct EnumValue: Decodable {
            let number: Int
            let literal: String?

            init(from decoder: Decoder) throws {
                var pair = try decoder.unkeyedContainer()
                number = try pair.decode(Int.self)
                literal = try pair.decodeIfPresent(String.self)
            }
        }

        struct Enumeration: Decodable {
            let numeric: Bool
            let values: [EnumValue]
        }

        let formatVersion: UInt32
        let messages: [String: Message]
        let enums: [String: Enumeration]
    }
}
