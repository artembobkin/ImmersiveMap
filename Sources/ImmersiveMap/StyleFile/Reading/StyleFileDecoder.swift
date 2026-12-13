// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

/// Reads the bytes of a style file into its settings by the schema's table
/// and checks that every setting is there and every value in its range: the
/// reading every port does, the core's `read` and the web engine's
/// `decodeStyleFile`, so a file means the same settings to each.
struct StyleFileDecoder {
    /// The four bytes a style file starts with.
    static let magic: [UInt8] = Array("IMST".utf8)

    struct Contents: Equatable, Sendable {
        /// The engine that wrote the file (`"0.5.0"`), for the record.
        let engineVersion: String
        /// Every setting of the map, in the engines' shared shape.
        let settings: [String: StyleFileValue]
        /// The files the file carries, by the name the settings know each by.
        let assets: [String: Asset]
    }

    /// A file carried in a style file.
    struct Asset: Equatable, Sendable {
        /// Its media type (`"application/vnd.pmtiles"`).
        let mediaType: String
        let data: [UInt8]
    }

    let schema: StyleFileSchema

    func decode(_ bytes: [UInt8]) throws -> Contents {
        guard bytes.count >= Self.magic.count, Array(bytes.prefix(Self.magic.count)) == Self.magic else {
            throw ImmersiveMapStyleFileError(reason: .notAStyleFile)
        }
        let file = schema.message("StyleFile")
        var problems: [ImmersiveMapStyleFileProblem] = []
        let engineVersion: String
        let settings: [String: StyleFileValue]
        var assets: [String: Asset] = [:]
        do {
            let raw = try readRaw(file, bytes[Self.magic.count...])
            let field = { (key: String) in file.byKey[key]! }
            let formatVersion = raw.last(field("formatVersion").number)?.varint ?? 0
            guard formatVersion == UInt64(schema.formatVersion) else {
                throw ImmersiveMapStyleFileError(reason: .unsupportedFormatVersion(UInt32(clamping: formatVersion)))
            }
            engineVersion = raw.last(field("engineVersion").number)?.string ?? ""
            if case .bytes(let bytes)? = raw.last(field("settings").number) {
                settings = try readMessage(schema.message("Settings"), bytes, path: "", problems: &problems).object ?? [:]
            } else {
                settings = [:]
            }
            let assetMessage = schema.message("Asset")
            for (index, value) in raw.all(field("assets").number).enumerated() {
                guard case .bytes(let bytes) = value else { continue }
                let asset = try readRaw(assetMessage, bytes)
                let name = asset.last(assetMessage.byKey["name"]!.number)?.string ?? ""
                var data: [UInt8] = []
                if case .bytes(let slice)? = asset.last(assetMessage.byKey["data"]!.number) {
                    data = Array(slice)
                }
                if name.isEmpty {
                    problems.append(ImmersiveMapStyleFileProblem(path: "assets[\(index)]", message: "an asset needs a name"))
                } else if assets[name] != nil {
                    problems.append(ImmersiveMapStyleFileProblem(path: "assets[\(index)]", message: "a second asset named \"\(name)\""))
                } else {
                    assets[name] = Asset(mediaType: asset.last(assetMessage.byKey["mediaType"]!.number)?.string ?? "",
                                         data: data)
                }
            }
        } catch let error as ImmersiveMapStyleFileError {
            throw error
        } catch let error as StyleFileWireReader.Damaged {
            throw ImmersiveMapStyleFileError(reason: .damaged(error.reason))
        } catch {
            throw ImmersiveMapStyleFileError(reason: .damaged(String(describing: error)))
        }
        checkMessage(schema.message("Settings"), .object(settings), path: "", valuesRange: nil, problems: &problems)
        // A look and the data it draws are one file: what the settings
        // name is carried, and what they do not name is not kept.
        let named = namedAssets(schema.message("Settings"), .object(settings), path: "")
        for (path, name) in named where assets[name] == nil {
            problems.append(ImmersiveMapStyleFileProblem(path: path, message: "the file carries no asset named \"\(name)\""))
        }
        assets = assets.filter { name, _ in named.contains { $0.name == name } }
        guard problems.isEmpty else {
            throw ImmersiveMapStyleFileError(reason: .invalidValues, problems: problems)
        }
        return Contents(engineVersion: engineVersion, settings: settings, assets: assets)
    }

    /// The assets the settings name (the strings the schema marks
    /// `asset`), each with the path of its setting.
    private func namedAssets(_ message: StyleFileSchema.Message,
                             _ value: StyleFileValue,
                             path: String) -> [(path: String, name: String)] {
        switch message.shape {
        case .group:
            guard let object = value.object else { return [] }
            return message.fields.flatMap { field -> [(path: String, name: String)] in
                guard let inner = object[field.key] else { return [] }
                let here = ImmersiveMapStyleFileProblem.join(path, field.key)
                if field.asset == true, let name = inner.string {
                    return [(here, name)]
                }
                return field.type == "message" ? namedAssets(schema.message(of: field), inner, path: here) : []
            }
        case .union:
            guard let object = value.object,
                  let variant = message.fields.first(where: { $0.variant == object["kind"]?.string }) else { return [] }
            return namedAssets(schema.message(of: variant), value, path: path)
        case .list:
            guard case .array(let items) = value, let field = message.byKey["items"], field.type == "message" else { return [] }
            return items.enumerated().flatMap { index, item in
                namedAssets(schema.message(of: field), item, path: "\(path)[\(index)]")
            }
        case .tuple, .curve, .numberRecord, .stringRecord:
            return []
        }
    }

    // MARK: - Reading

    private enum RawValue {
        /// A nullable setting's null, kept under the value's number so the
        /// one read last wins, as of any oneof.
        case null
        case double(Double)
        case varint(UInt64)
        case string(String)
        case bytes(ArraySlice<UInt8>)

        var varint: UInt64? {
            if case .varint(let value) = self { return value }
            return nil
        }

        var string: String? {
            if case .string(let value) = self { return value }
            return nil
        }

        var double: Double? {
            if case .double(let value) = self { return value }
            return nil
        }
    }

    private struct Raw {
        var values: [Int: [RawValue]] = [:]

        func last(_ number: Int) -> RawValue? {
            values[number]?.last
        }

        func all(_ number: Int) -> [RawValue] {
            values[number] ?? []
        }

        func has(_ number: Int) -> Bool {
            values[number] != nil
        }
    }

    /// The fields of a message's bytes by number, each as the schema reads
    /// it, a repeated field's in order.
    private func readRaw(_ message: StyleFileSchema.Message, _ bytes: ArraySlice<UInt8>) throws -> Raw {
        var reader = StyleFileWireReader(bytes)
        var raw = Raw()
        while !reader.isAtEnd {
            let (number, wireType) = try reader.tag()
            guard let field = message.byNumber[number] else {
                try reader.skip(wireType)
                continue
            }
            if number == field.nullNumber {
                guard wireType == StyleFileWireReader.WireType.varint.rawValue else {
                    throw StyleFileWireReader.Damaged(reason: "\(message.name).\(field.name): not a null")
                }
                _ = try reader.varint()
                raw.values[field.number, default: []].append(.null)
                continue
            }
            switch field.type {
            case "double":
                if wireType == StyleFileWireReader.WireType.lengthDelimited.rawValue {
                    var packed = StyleFileWireReader(try reader.delimited())
                    while !packed.isAtEnd {
                        raw.values[number, default: []].append(.double(try packed.double()))
                    }
                } else if wireType == StyleFileWireReader.WireType.fixed64.rawValue {
                    raw.values[number, default: []].append(.double(try reader.double()))
                } else {
                    throw StyleFileWireReader.Damaged(reason: "\(message.name).\(field.name): not a double")
                }
            case "bool", "enum", "uint32":
                guard wireType == StyleFileWireReader.WireType.varint.rawValue else {
                    throw StyleFileWireReader.Damaged(reason: "\(message.name).\(field.name): not a varint")
                }
                raw.values[number, default: []].append(.varint(try reader.varint()))
            case "string":
                guard wireType == StyleFileWireReader.WireType.lengthDelimited.rawValue else {
                    throw StyleFileWireReader.Damaged(reason: "\(message.name).\(field.name): not a string")
                }
                raw.values[number, default: []].append(.string(try reader.string()))
            default:
                guard wireType == StyleFileWireReader.WireType.lengthDelimited.rawValue else {
                    throw StyleFileWireReader.Damaged(reason: "\(message.name).\(field.name): not a message")
                }
                raw.values[number, default: []].append(.bytes(try reader.delimited()))
            }
        }
        return raw
    }

    private func readScalar(_ field: StyleFileSchema.Field,
                            _ value: RawValue,
                            path: String,
                            problems: inout [ImmersiveMapStyleFileProblem]) throws -> StyleFileValue? {
        switch (field.type, value) {
        case ("double", .double(let number)):
            return .number(number)
        case ("bool", .varint(let number)):
            return .bool(number != 0)
        case ("uint32", .varint(let number)):
            return .number(Double(number))
        case ("string", .string(let string)):
            return .string(string)
        case ("enum", .varint(let number)):
            let enumeration = schema.enums[field.ref ?? ""]
            guard let literal = enumeration?.literals[Int(truncatingIfNeeded: number)] else {
                problems.append(ImmersiveMapStyleFileProblem(path: path, message: "\(number) is not one of \(field.ref ?? "the enum")'s values"))
                return nil
            }
            if enumeration?.numeric == true, let numeric = Double(literal) {
                return .number(numeric)
            }
            return .string(literal)
        case ("message", .bytes(let bytes)):
            return try readMessage(schema.message(of: field), bytes, path: path, problems: &problems)
        case ("map", .bytes(let bytes)):
            return .object(try readStringMap([bytes]).mapValues { .string($0) })
        default:
            return nil
        }
    }

    private func readStringMap(_ entries: [ArraySlice<UInt8>]) throws -> [String: String] {
        var out: [String: String] = [:]
        for bytes in entries {
            var reader = StyleFileWireReader(bytes)
            var key = ""
            var value = ""
            while !reader.isAtEnd {
                let (number, wireType) = try reader.tag()
                if number == 1, wireType == StyleFileWireReader.WireType.lengthDelimited.rawValue {
                    key = try reader.string()
                } else if number == 2, wireType == StyleFileWireReader.WireType.lengthDelimited.rawValue {
                    value = try reader.string()
                } else {
                    try reader.skip(wireType)
                }
            }
            out[key] = value
        }
        return out
    }

    private func readMessage(_ message: StyleFileSchema.Message,
                             _ bytes: ArraySlice<UInt8>,
                             path: String,
                             problems: inout [ImmersiveMapStyleFileProblem]) throws -> StyleFileValue {
        let raw = try readRaw(message, bytes)
        switch message.shape {
        case .tuple:
            return .array(message.fields.map { .number(raw.last($0.number)?.double ?? 0) })
        case .curve:
            return try readCurve(message, raw, path: path, problems: &problems)
        case .numberRecord:
            let records = message.fields[0]
            let entry = schema.message(of: records)
            let keyField = entry.fields[0]
            let valueField = entry.fields[1]
            var out: [String: StyleFileValue] = [:]
            for item in raw.all(records.number) {
                guard case .bytes(let itemBytes) = item else { continue }
                let stop = try readRaw(entry, itemBytes)
                let key = stop.last(keyField.number)?.double ?? 0
                let value = stop.last(valueField.number)?.double ?? 0
                let name = StyleFileValue.numberKey(key)
                if out[name] != nil {
                    problems.append(ImmersiveMapStyleFileProblem(path: "\(path)[\(name)]",
                                                                 message: "a second entry of this number"))
                }
                out[name] = .number(value)
            }
            return .object(out)
        case .stringRecord:
            let entries = raw.all(message.fields[0].number).compactMap { value -> ArraySlice<UInt8>? in
                if case .bytes(let bytes) = value { return bytes }
                return nil
            }
            return .object(try readStringMap(entries).mapValues { .string($0) })
        case .list:
            let items = message.byKey["items"]!
            var out: [StyleFileValue] = []
            for (index, value) in raw.all(items.number).enumerated() {
                if let item = try readScalar(items, value, path: "\(path)[\(index)]", problems: &problems) {
                    out.append(item)
                }
            }
            return .array(out)
        case .union:
            // The variant the bytes name last, as for any oneof.
            var chosen: (field: StyleFileSchema.Field, bytes: ArraySlice<UInt8>)?
            var reader = StyleFileWireReader(bytes)
            while !reader.isAtEnd {
                let (number, wireType) = try reader.tag()
                if let field = message.byNumber[number], wireType == StyleFileWireReader.WireType.lengthDelimited.rawValue {
                    chosen = (field, try reader.delimited())
                } else {
                    try reader.skip(wireType)
                }
            }
            guard let chosen else { return .object([:]) }
            var variant = try readMessage(schema.message(of: chosen.field), chosen.bytes, path: path, problems: &problems).object ?? [:]
            variant["kind"] = .string(chosen.field.variant ?? chosen.field.key)
            return .object(variant)
        case .group:
            var out: [String: StyleFileValue] = [:]
            for field in message.fields where raw.has(field.number) {
                let here = ImmersiveMapStyleFileProblem.join(path, field.key)
                if field.nullNumber != nil {
                    guard let value = raw.last(field.number) else { continue }
                    if case .null = value {
                        out[field.key] = .null
                    } else if let read = try readScalar(field, value, path: here, problems: &problems) {
                        out[field.key] = read
                    }
                    continue
                }
                if field.isRepeated {
                    var items: [StyleFileValue] = []
                    for (index, value) in raw.all(field.number).enumerated() {
                        if let item = try readScalar(field, value, path: "\(here)[\(index)]", problems: &problems) {
                            items.append(item)
                        }
                    }
                    out[field.key] = .array(items)
                } else if field.type == "map" {
                    let entries = raw.all(field.number).compactMap { value -> ArraySlice<UInt8>? in
                        if case .bytes(let bytes) = value { return bytes }
                        return nil
                    }
                    out[field.key] = .object(try readStringMap(entries).mapValues { .string($0) })
                } else if let value = raw.last(field.number),
                          let read = try readScalar(field, value, path: here, problems: &problems) {
                    out[field.key] = read
                }
            }
            return .object(out)
        }
    }

    /// A curve in the engines' shape: its stops by zoom and its
    /// interpolation where it is not `smooth`, a colour the same at every
    /// zoom as the bare colour.
    private func readCurve(_ message: StyleFileSchema.Message,
                           _ raw: Raw,
                           path: String,
                           problems: inout [ImmersiveMapStyleFileProblem]) throws -> StyleFileValue {
        let stopsField = message.byKey["stops"]!
        let interpolationField = message.byKey[StyleFileValue.interpolationKey]!
        let entry = schema.message(of: stopsField)
        let zoomField = entry.byKey["zoom"]!
        let valueField = entry.byKey["value"]!
        var out: [String: StyleFileValue] = [:]
        for item in raw.all(stopsField.number) {
            guard case .bytes(let itemBytes) = item else { continue }
            let stop = try readRaw(entry, itemBytes)
            let name = StyleFileValue.numberKey(stop.last(zoomField.number)?.double ?? 0)
            let here = "\(path)[zoom \(name)]"
            if out[name] != nil {
                problems.append(ImmersiveMapStyleFileProblem(path: here, message: "a second stop at this zoom"))
            }
            let absent: RawValue = valueField.type == "message" ? .bytes([]) : .double(0)
            out[name] = try readScalar(valueField, stop.last(valueField.number) ?? absent, path: here, problems: &problems)
        }
        let interpolation = try readScalar(interpolationField,
                                           raw.last(interpolationField.number) ?? .varint(0),
                                           path: ImmersiveMapStyleFileProblem.join(path, interpolationField.key),
                                           problems: &problems)
        if let interpolation, interpolation != .string(StyleFileValue.smoothInterpolation) {
            out[interpolationField.key] = interpolation
        } else if valueField.type == "message", out.count == 1, let constant = out["0"] {
            return constant
        }
        return .object(out)
    }

    // MARK: - Checking

    private func checkNumber(_ value: StyleFileValue?,
                             minimum: Double?,
                             maximum: Double?,
                             path: String,
                             problems: inout [ImmersiveMapStyleFileProblem]) {
        guard let number = value?.number else {
            problems.append(ImmersiveMapStyleFileProblem(path: path, message: "a number was expected"))
            return
        }
        guard number.isFinite else {
            problems.append(ImmersiveMapStyleFileProblem(path: path, message: "\(number) is not a finite number"))
            return
        }
        let text = StyleFileValue.numberKey(number)
        if let minimum, number < minimum {
            let message = maximum.map { "\(text) is out of its range \(StyleFileValue.numberKey(minimum))…\(StyleFileValue.numberKey($0))" }
                ?? "\(text) is out of its range: at least \(StyleFileValue.numberKey(minimum))"
            problems.append(ImmersiveMapStyleFileProblem(path: path, message: message))
        } else if let maximum, number > maximum {
            let message = minimum.map { "\(text) is out of its range \(StyleFileValue.numberKey($0))…\(StyleFileValue.numberKey(maximum))" }
                ?? "\(text) is out of its range: at most \(StyleFileValue.numberKey(maximum))"
            problems.append(ImmersiveMapStyleFileProblem(path: path, message: message))
        }
    }

    private func checkMessage(_ message: StyleFileSchema.Message,
                              _ value: StyleFileValue,
                              path: String,
                              valuesRange: StyleFileSchema.Field?,
                              problems: inout [ImmersiveMapStyleFileProblem]) {
        switch message.shape {
        case .tuple:
            guard case .array(let numbers) = value, numbers.count == message.fields.count else {
                problems.append(ImmersiveMapStyleFileProblem(path: path, message: "\(message.fields.count) numbers were expected"))
                return
            }
            for (field, number) in zip(message.fields, numbers) {
                checkNumber(number, minimum: field.minimum, maximum: field.maximum,
                            path: "\(path).\(field.name)", problems: &problems)
            }
        case .curve:
            checkCurve(message, value, path: path, valuesRange: valuesRange, problems: &problems)
        case .numberRecord:
            guard let object = value.object else {
                problems.append(ImmersiveMapStyleFileProblem(path: path, message: "an object was expected"))
                return
            }
            let keyField = schema.message(of: message.fields[0]).fields[0]
            let entries = object.compactMap { key, value in Double(key).map { ($0, value) } }.sorted { $0.0 < $1.0 }
            for (key, entry) in entries {
                let name = StyleFileValue.numberKey(key)
                let here = "\(path)[\(name)]"
                checkNumber(.number(key), minimum: keyField.minimum, maximum: keyField.maximum, path: here, problems: &problems)
                checkNumber(entry, minimum: valuesRange?.minimum, maximum: valuesRange?.maximum, path: here, problems: &problems)
            }
        case .stringRecord:
            guard let object = value.object, object.values.allSatisfy({ $0.string != nil }) else {
                problems.append(ImmersiveMapStyleFileProblem(path: path, message: "strings by name were expected"))
                return
            }
        case .list:
            let items = message.byKey["items"]!
            guard case .array(let array) = value else {
                problems.append(ImmersiveMapStyleFileProblem(path: path, message: "an array was expected"))
                return
            }
            for (index, item) in array.enumerated() {
                checkValue(items, item, path: "\(path)[\(index)]", problems: &problems)
            }
        case .union:
            guard var object = value.object, let kind = object["kind"]?.string else {
                problems.append(ImmersiveMapStyleFileProblem(path: path, message: "no kind is chosen"))
                return
            }
            guard let variant = message.fields.first(where: { $0.variant == kind }) else {
                problems.append(ImmersiveMapStyleFileProblem(path: ImmersiveMapStyleFileProblem.join(path, "kind"),
                                                             message: "no kind \"\(kind)\""))
                return
            }
            object["kind"] = nil
            checkMessage(schema.message(of: variant), .object(object), path: path, valuesRange: nil, problems: &problems)
        case .group:
            guard let object = value.object else {
                problems.append(ImmersiveMapStyleFileProblem(path: path, message: "an object was expected"))
                return
            }
            for field in message.fields {
                let here = ImmersiveMapStyleFileProblem.join(path, field.key)
                guard let entry = object[field.key] else {
                    problems.append(ImmersiveMapStyleFileProblem(path: here, message: "missing: a file holds every setting"))
                    continue
                }
                if entry == .null, field.nullNumber != nil { continue }
                checkValue(field, entry, path: here, problems: &problems)
            }
        }
    }

    private func checkCurve(_ message: StyleFileSchema.Message,
                            _ value: StyleFileValue,
                            path: String,
                            valuesRange: StyleFileSchema.Field?,
                            problems: inout [ImmersiveMapStyleFileProblem]) {
        let entry = schema.message(of: message.byKey["stops"]!)
        let zoomField = entry.byKey["zoom"]!
        let valueField = entry.byKey["value"]!
        let isColor = valueField.type == "message"
        if isColor, case .array = value {
            checkMessage(schema.message(of: valueField), value, path: path, valuesRange: nil, problems: &problems)
            return
        }
        guard let object = value.object else {
            problems.append(ImmersiveMapStyleFileProblem(path: path, message: "an object was expected"))
            return
        }
        let stops = object.compactMap { key, value in Double(key).map { ($0, value) } }.sorted { $0.0 < $1.0 }
        if stops.isEmpty {
            problems.append(ImmersiveMapStyleFileProblem(path: path, message: "a curve needs at least one stop"))
        }
        for (zoom, stop) in stops {
            let here = "\(path)[zoom \(StyleFileValue.numberKey(zoom))]"
            checkNumber(.number(zoom), minimum: zoomField.minimum, maximum: zoomField.maximum, path: here, problems: &problems)
            if isColor {
                checkMessage(schema.message(of: valueField), stop, path: here, valuesRange: nil, problems: &problems)
            } else {
                checkNumber(stop, minimum: valuesRange?.minimum, maximum: valuesRange?.maximum, path: here, problems: &problems)
            }
        }
        if isColor, object[StyleFileValue.interpolationKey] == .string(StyleFileValue.geometricInterpolation) {
            problems.append(ImmersiveMapStyleFileProblem(path: ImmersiveMapStyleFileProblem.join(path, StyleFileValue.interpolationKey),
                                                         message: "a colour does not run geometrically"))
        }
    }

    private func checkValue(_ field: StyleFileSchema.Field,
                            _ value: StyleFileValue,
                            path: String,
                            problems: inout [ImmersiveMapStyleFileProblem]) {
        switch field.type {
        case "double":
            checkNumber(value, minimum: field.minimum, maximum: field.maximum, path: path, problems: &problems)
        case "message":
            checkMessage(schema.message(of: field), value, path: path, valuesRange: field, problems: &problems)
        default:
            return
        }
    }
}
