// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// Lays a style file's patch over the engine's settings, the merge every
/// port does (the web engine's `mergeSettingsData`): a group merged setting
/// by setting, everything else replaced whole, and a group the settings
/// have none of (a null, another kind of a union, an item of a list) taken
/// only whole from the file.
///
/// The patch is in the engine's shape, which is the schema's, and the
/// settings are this engine's types, so the merge is written out setting by
/// setting (`StyleFileSettingsPatch+Settings`): the one place the schema
/// meets the Swift settings. A setting of the schema this engine does not
/// take is left in `unread`, which `StyleFileSettingsCoverageTests` keeps
/// empty for every setting of the schema.
struct StyleFileSettingsPatch {
    let schema: StyleFileSchema
    let glyphs: [ImmersiveMapTextGlyphs]
    /// The files the style file carries that its settings name, each at
    /// the file the engine keeps it in (`StyleFileAssetStore`).
    var assets: [String: URL] = [:]

    /// Lays the patch over the settings, and gives the values the engine
    /// could not take.
    func apply(_ patch: [String: StyleFileValue], to settings: inout ImmersiveMapSettings) -> [ImmersiveMapStyleFileProblem] {
        applyReporting(patch, to: &settings).problems
    }

    /// Lays the patch over the settings, and gives the values the engine
    /// could not take and the settings of the patch it did not read.
    func applyReporting(_ patch: [String: StyleFileValue],
                        to settings: inout ImmersiveMapSettings) -> (problems: [ImmersiveMapStyleFileProblem], unread: [String]) {
        let application = StyleFileApplication(schema: schema, glyphs: glyphs, assets: assets)
        let root = StyleFileGroup(application: application,
                                  message: schema.message("Settings"),
                                  values: patch,
                                  path: "")
        root.applySettings(to: &settings)
        root.finish()
        return (application.problems, application.unread.sorted())
    }
}

/// What one laying of a patch gathers.
final class StyleFileApplication {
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

    /// The settings a group of the schema must hold where the settings have
    /// none to merge it into: every one, a group in it whole in turn.
    func requireWhole(_ message: StyleFileSchema.Message, _ values: [String: StyleFileValue], path: String) {
        for field in message.fields {
            let here = ImmersiveMapStyleFileProblem.join(path, field.key)
            guard let value = values[field.key] else {
                problem(here, "missing: it is written whole")
                continue
            }
            if value == .null, field.nullNumber != nil {
                continue
            }
            guard field.type == "message", !field.isRepeated else { continue }
            let inner = schema.message(of: field)
            switch inner.shape {
            case .group:
                requireWhole(inner, value.object ?? [:], path: here)
            case .union:
                requireWholeVariant(inner, value.object ?? [:], path: here)
            default:
                continue
            }
        }
    }

    func requireWholeVariant(_ union: StyleFileSchema.Message, _ values: [String: StyleFileValue], path: String) {
        guard let kind = values["kind"]?.string,
              let variant = union.fields.first(where: { $0.variant == kind }) else {
            return
        }
        var rest = values
        rest["kind"] = nil
        requireWhole(schema.message(of: variant), rest, path: path)
    }
}

/// A group of the patch as it is laid over a group of the settings: it
/// hands each setting to the engine's value and remembers which it read.
final class StyleFileGroup {
    let application: StyleFileApplication
    let message: StyleFileSchema.Message
    let values: [String: StyleFileValue]
    let path: String
    private var read: Set<String> = []

    init(application: StyleFileApplication,
         message: StyleFileSchema.Message,
         values: [String: StyleFileValue],
         path: String) {
        self.application = application
        self.message = message
        self.values = values
        self.path = path
    }

    /// Hands the settings of the group the engine did not read to
    /// `unread`: a setting of the schema this engine does not take.
    func finish() {
        for key in values.keys where !read.contains(key) {
            application.unread.append(ImmersiveMapStyleFileProblem.join(path, key))
        }
    }

    func problem(_ path: String, _ message: String) {
        application.problem(path, message)
    }

    /// The setting's value and path, marked read, nil where the patch does
    /// not hold it.
    func take(_ key: String) -> (value: StyleFileValue, path: String)? {
        read.insert(key)
        return values[key].map { ($0, ImmersiveMapStyleFileProblem.join(path, key)) }
    }

    /// Marks a setting read that this engine takes nowhere, for the reason
    /// the caller states.
    func ignore(_ key: String) {
        read.insert(key)
    }

    // MARK: - Values

    /// A setting of one value.
    func set<T: StyleFileScalar>(_ key: String, _ target: inout T) {
        guard let (value, here) = take(key) else { return }
        guard let converted = T(styleFile: value) else {
            problem(here, "\(T.styleFileExpectation) was expected")
            return
        }
        target = converted
    }

    /// A setting of one value that may be null.
    func set<T: StyleFileScalar>(_ key: String, _ target: inout T?) {
        guard let (value, here) = take(key) else { return }
        if value == .null {
            target = nil
            return
        }
        guard let converted = T(styleFile: value) else {
            problem(here, "\(T.styleFileExpectation) was expected")
            return
        }
        target = converted
    }

    // MARK: - Groups

    private func child(_ key: String, _ value: StyleFileValue, path here: String) -> StyleFileGroup? {
        guard let field = message.byKey[key], field.type == "message", let object = value.object else {
            problem(here, "an object was expected")
            return nil
        }
        return StyleFileGroup(application: application,
                              message: application.schema.message(of: field),
                              values: object,
                              path: here)
    }

    /// A group merged setting by setting into the settings' own.
    func group<T>(_ key: String, _ target: inout T, _ body: (StyleFileGroup, inout T) -> Void) {
        guard let (value, here) = take(key), let group = child(key, value, path: here) else { return }
        body(group, &target)
        group.finish()
    }

    /// A group that may be null: merged into the settings' own where they
    /// have one, taken whole from the file into `whole` where they do not.
    func optionalGroup<T>(_ key: String,
                          _ target: inout T?,
                          whole: @autoclosure () -> T,
                          _ body: (StyleFileGroup, inout T) -> Void) {
        guard let (value, here) = take(key) else { return }
        if value == .null {
            target = nil
            return
        }
        guard let group = child(key, value, path: here) else { return }
        var merged: T
        if let target {
            merged = target
        } else {
            application.requireWhole(group.message, group.values, path: here)
            merged = whole()
        }
        body(group, &merged)
        group.finish()
        target = merged
    }

    /// A union of the engine's `kind`: the file's variant merged into the
    /// settings' where they are of the same kind, taken whole where not.
    /// `body` is handed the file's kind, the variant's settings, and
    /// whether the settings were of that kind.
    func union<T>(_ key: String,
                  _ target: inout T,
                  kind currentKind: String,
                  _ body: (_ kind: String, _ variant: StyleFileGroup, _ sameKind: Bool, inout T) -> Void) {
        guard let (value, here) = take(key) else { return }
        guard let field = message.byKey[key], field.type == "message",
              var object = value.object,
              let kind = object["kind"]?.string else {
            problem(here, "no kind is chosen")
            return
        }
        let union = application.schema.message(of: field)
        guard let variantField = union.fields.first(where: { $0.variant == kind }) else {
            problem(ImmersiveMapStyleFileProblem.join(here, "kind"), "no kind \"\(kind)\"")
            return
        }
        object["kind"] = nil
        let variant = StyleFileGroup(application: application,
                                     message: application.schema.message(of: variantField),
                                     values: object,
                                     path: here)
        let sameKind = kind == currentKind
        if !sameKind {
            application.requireWhole(variant.message, object, path: here)
        }
        body(kind, variant, sameKind, &target)
        variant.finish()
    }

    /// A list of groups, replaced whole: each item written whole, laid over
    /// `whole`.
    func list<T>(_ key: String,
                 _ target: inout [T],
                 whole: () -> T,
                 _ body: (StyleFileGroup, inout T) -> Void) {
        guard let (value, here) = take(key) else { return }
        guard let field = message.byKey[key], field.type == "message", let list = value.object?["items"] ?? value.arrayValue else {
            problem(here, "an array was expected")
            return
        }
        let listMessage = application.schema.message(of: field)
        let itemMessage: StyleFileSchema.Message
        if listMessage.shape == .list, let items = listMessage.byKey["items"] {
            itemMessage = application.schema.message(of: items)
        } else {
            itemMessage = listMessage
        }
        guard case .array(let items) = list else {
            problem(here, "an array was expected")
            return
        }
        var out: [T] = []
        for (index, item) in items.enumerated() {
            let itemPath = "\(here)[\(index)]"
            guard let object = item.object else {
                problem(itemPath, "an object was expected")
                continue
            }
            application.requireWhole(itemMessage, object, path: itemPath)
            let group = StyleFileGroup(application: application, message: itemMessage, values: object, path: itemPath)
            var element = whole()
            body(group, &element)
            group.finish()
            out.append(element)
        }
        target = out
    }

    /// A pair of bounds (`ClosedRange`, `ZoomRange`), merged as a group and
    /// held to a lower bound no greater than the upper.
    func closedRange<Bound: StyleFileScalar & Comparable>(_ key: String,
                                                         _ target: inout ClosedRange<Bound>) {
        guard values[key] != nil else {
            read.insert(key)
            return
        }
        var bounds = Bounds(lower: target.lowerBound, upper: target.upperBound)
        let here = ImmersiveMapStyleFileProblem.join(path, key)
        group(key, &bounds) { group, bounds in
            group.set("lowerBound", &bounds.lower)
            group.set("upperBound", &bounds.upper)
        }
        guard bounds.lower <= bounds.upper else {
            problem(here, "the lower bound is above the upper")
            return
        }
        target = bounds.lower...bounds.upper
    }

    private struct Bounds<Bound> {
        var lower: Bound
        var upper: Bound
    }
}

private extension StyleFileValue {
    var arrayValue: StyleFileValue? {
        if case .array = self { return self }
        return nil
    }
}
