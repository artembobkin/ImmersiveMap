// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// Builds the engine's settings from a style file's, every one of them:
/// the file is the one source of how the map is drawn, and the engine holds
/// no value of its own to fall back on, so a setting the file leaves out is
/// a problem, never a default.
///
/// The file's settings are in the engines' shared shape, which is the
/// schema's, and the settings are this engine's types, so the building is
/// written out setting by setting (`StyleFileGroup+Settings`,
/// `StyleFileGroup+Theme`): the one place the schema meets the Swift
/// settings. A setting of the schema this engine does not take is left in
/// `unread`, which `StyleFileSettingsCoverageTests` holds to the settings of
/// the features this engine has not got.
struct StyleFileSettingsBuilder {
    let schema: StyleFileSchema
    let glyphs: [ImmersiveMapTextGlyphs]
    /// The files the style file carries that its settings name, each at
    /// the file the engine keeps it in (`StyleFileAssetStore`).
    var assets: [String: URL] = [:]

    /// What a building gives: the settings, or nil with the values the
    /// engine could not take, and the settings of the file it did not read.
    struct Result {
        let settings: ImmersiveMapSettings?
        let problems: [ImmersiveMapStyleFileProblem]
        let unread: [String]
    }

    func build(_ values: [String: StyleFileValue]) -> Result {
        let building = StyleFileBuilding(schema: schema, glyphs: glyphs, assets: assets)
        let root = StyleFileGroup(building: building,
                                  message: schema.message("Settings"),
                                  values: values,
                                  path: "")
        let settings = try? root.settings()
        root.finish()
        assert(settings != nil || !building.problems.isEmpty, "A building that fails states why")
        return Result(settings: building.problems.isEmpty ? settings : nil,
                      problems: building.problems,
                      unread: building.unread.sorted())
    }
}

/// Thrown where a setting could not be built, after its problem is noted
/// (`StyleFileBuilding.problems`): it only unwinds the building.
struct StyleFileUnbuilt: Error {}

/// What one building of the settings gathers.
final class StyleFileBuilding {
    let schema: StyleFileSchema
    let glyphs: [ImmersiveMapTextGlyphs]
    let assets: [String: URL]
    var problems: [ImmersiveMapStyleFileProblem] = []
    var unread: [String] = []

    init(schema: StyleFileSchema, glyphs: [ImmersiveMapTextGlyphs], assets: [String: URL] = [:]) {
        self.schema = schema
        self.glyphs = glyphs
        self.assets = assets
    }

    func problem(_ path: String, _ message: String) {
        problems.append(ImmersiveMapStyleFileProblem(path: path, message: message))
    }
}

/// A group of the file's settings as the engine's value is built from it:
/// it hands each setting over and remembers which it read.
final class StyleFileGroup {
    let building: StyleFileBuilding
    let message: StyleFileSchema.Message
    let values: [String: StyleFileValue]
    let path: String
    private var read: Set<String> = []

    init(building: StyleFileBuilding,
         message: StyleFileSchema.Message,
         values: [String: StyleFileValue],
         path: String) {
        self.building = building
        self.message = message
        self.values = values
        self.path = path
    }

    /// Hands the settings of the group the engine did not read to
    /// `unread`: a setting of the schema this engine does not take.
    func finish() {
        for key in values.keys where !read.contains(key) {
            building.unread.append(ImmersiveMapStyleFileProblem.join(path, key))
        }
    }

    /// Notes a problem and gives the error that unwinds the building.
    func problem(_ path: String, _ message: String) -> StyleFileUnbuilt {
        building.problem(path, message)
        return StyleFileUnbuilt()
    }

    func path(of key: String) -> String {
        ImmersiveMapStyleFileProblem.join(path, key)
    }

    /// The setting's value and path, marked read. A file holds every
    /// setting, so one it leaves out is a problem.
    func take(_ key: String) throws -> (value: StyleFileValue, path: String) {
        read.insert(key)
        let here = path(of: key)
        guard let value = values[key] else {
            throw problem(here, "missing: a file holds every setting")
        }
        return (value, here)
    }

    /// Marks a setting read that this engine takes nowhere, for the reason
    /// the caller states.
    func ignore(_ key: String) {
        read.insert(key)
    }

    // MARK: - Values

    /// A setting of one value.
    func value<T: StyleFileScalar>(_ key: String) throws -> T {
        let (value, here) = try take(key)
        guard let converted = T(styleFile: value) else {
            throw problem(here, "\(T.styleFileExpectation) was expected")
        }
        return converted
    }

    /// A setting of one value that may be null.
    func nullable<T: StyleFileScalar>(_ key: String) throws -> T? {
        let (value, here) = try take(key)
        if value == .null {
            return nil
        }
        guard let converted = T(styleFile: value) else {
            throw problem(here, "\(T.styleFileExpectation) was expected")
        }
        return converted
    }

    // MARK: - Groups

    private func child(_ key: String, _ value: StyleFileValue, path here: String) throws -> StyleFileGroup {
        guard let field = message.byKey[key], field.type == "message", let object = value.object else {
            throw problem(here, "an object was expected")
        }
        return StyleFileGroup(building: building,
                              message: building.schema.message(of: field),
                              values: object,
                              path: here)
    }

    /// A group, built from its settings.
    func group<T>(_ key: String, _ body: (StyleFileGroup) throws -> T) throws -> T {
        let (value, here) = try take(key)
        let group = try child(key, value, path: here)
        defer { group.finish() }
        return try body(group)
    }

    /// A group that may be null.
    func optionalGroup<T>(_ key: String, _ body: (StyleFileGroup) throws -> T) throws -> T? {
        let (value, here) = try take(key)
        if value == .null {
            return nil
        }
        let group = try child(key, value, path: here)
        defer { group.finish() }
        return try body(group)
    }

    /// A union of the engine's `kind`: `body` is handed the file's kind
    /// and the settings of its variant.
    func union<T>(_ key: String, _ body: (_ kind: String, _ variant: StyleFileGroup) throws -> T) throws -> T {
        let (value, here) = try take(key)
        guard let field = message.byKey[key], field.type == "message",
              var object = value.object,
              let kind = object["kind"]?.string else {
            throw problem(here, "no kind is chosen")
        }
        let union = building.schema.message(of: field)
        guard let variantField = union.fields.first(where: { $0.variant == kind }) else {
            throw problem(ImmersiveMapStyleFileProblem.join(here, "kind"), "no kind \"\(kind)\"")
        }
        object["kind"] = nil
        let variant = StyleFileGroup(building: building,
                                     message: building.schema.message(of: variantField),
                                     values: object,
                                     path: here)
        defer { variant.finish() }
        return try body(kind, variant)
    }

    /// A list of groups, each built from its settings.
    func list<T>(_ key: String, _ body: (StyleFileGroup) throws -> T) throws -> [T] {
        let (value, here) = try take(key)
        guard let field = message.byKey[key], field.type == "message",
              case .array(let items)? = value.object?["items"] ?? value.arrayValue else {
            throw problem(here, "an array was expected")
        }
        let listMessage = building.schema.message(of: field)
        let itemMessage: StyleFileSchema.Message
        if listMessage.shape == .list, let items = listMessage.byKey["items"] {
            itemMessage = building.schema.message(of: items)
        } else {
            itemMessage = listMessage
        }
        return try items.enumerated().map { index, item in
            let itemPath = "\(here)[\(index)]"
            guard let object = item.object else {
                throw problem(itemPath, "an object was expected")
            }
            let group = StyleFileGroup(building: building, message: itemMessage, values: object, path: itemPath)
            defer { group.finish() }
            return try body(group)
        }
    }

    /// A pair of bounds (`ClosedRange`), a group held to a lower bound no
    /// greater than the upper.
    func closedRange<Bound: StyleFileScalar & Comparable>(_ key: String) throws -> ClosedRange<Bound> {
        let here = path(of: key)
        let (lower, upper): (Bound, Bound) = try group(key) { group in
            (try group.value("lowerBound"), try group.value("upperBound"))
        }
        guard lower <= upper else {
            throw problem(here, "the lower bound is above the upper")
        }
        return lower...upper
    }
}

private extension StyleFileValue {
    var arrayValue: StyleFileValue? {
        if case .array = self { return self }
        return nil
    }
}
