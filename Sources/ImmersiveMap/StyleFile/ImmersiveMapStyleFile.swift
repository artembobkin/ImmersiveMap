// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// An .imstyle file: the map's settings in one file, the same file for
/// every ImmersiveMap engine. It is made in the studio
/// (immersivemap.dev/studio/) and read here whole:
///
/// ```swift
/// let style = try ImmersiveMapStyleFile(contentsOf: url)
/// ImmersiveMapView()
///     .styleFile(style)
/// ```
///
/// The file holds the settings that differ from the defaults, so a setting
/// it does not hold keeps the value it has where the file is laid: the
/// default, or what the modifiers before `.styleFile(_:)` set. A modifier
/// after it changes the file's value in turn.
///
/// The file's layout is protobuf by the schema of ImmersiveMapCore
/// (`crates/map-style-file`), which every engine reads a file by, so a file
/// means the same map to each. A setting this engine does not have is left
/// out. Reading checks every value against its range, so a file that holds
/// one out of it is refused whole, with every problem by its path.
///
/// Changing the file on an open map applies it as any change of settings:
/// a file that changes only colours draws from the tiles already prepared.
public struct ImmersiveMapStyleFile: Equatable, Sendable {
    /// The engine that wrote the file (`"0.5.0"`), for the record: it does
    /// not change how the file is read.
    public let engineVersion: String

    /// The settings that differ from the defaults, in the engine's shape.
    let patch: [String: StyleFileValue]
    /// The glyph sources the app hands the file, by the literal the file
    /// names them by (`"baked"`).
    let glyphs: [ImmersiveMapTextGlyphs]
    /// The files the file carries that its settings name (the overview's
    /// archive), each at the file the engine keeps it in.
    let assets: [String: URL]

    /// Reads a style file from its bytes. A file that carries data its
    /// settings name (an overview archive of its own) has that data
    /// written to the app's caches, where the map reads it from.
    ///
    /// - Parameters:
    ///   - data: The file: the four bytes `IMST`, then the settings.
    ///   - glyphs: The glyph sources of the app's own the file may name,
    ///     beyond the system's fonts, which every map has. A file that asks
    ///     for the baked glyphs (`labels.glyphs = baked`) is read only with
    ///     `.baked` here, since they live in the `ImmersiveMapBakedText`
    ///     product an app links when it wants them.
    /// - Throws: `ImmersiveMapStyleFileError` for bytes that are not a style
    ///   file, one of a later layout, a value out of its range, or a value
    ///   this engine cannot take (a pin's path that does not parse, a glyph
    ///   source the app did not hand over), each problem with its path.
    public init(data: Data, glyphs: [ImmersiveMapTextGlyphs] = []) throws {
        let schema: StyleFileSchema
        do {
            schema = try StyleFileSchema.shared()
        } catch {
            throw ImmersiveMapStyleFileError(reason: .schemaUnavailable(String(describing: error)))
        }
        let contents = try StyleFileDecoder(schema: schema).decode([UInt8](data))
        engineVersion = contents.engineVersion
        patch = contents.patch
        self.glyphs = glyphs
        do {
            assets = try contents.assets.mapValues { try StyleFileAssetStore.store($0.data) }
        } catch {
            throw ImmersiveMapStyleFileError(reason: .assetNotStored(String(describing: error)))
        }
        // Laid once over the defaults, so that every value the engine
        // cannot take is found here, and laying the file over any settings
        // later cannot fail.
        var settings = ImmersiveMapSettings.default
        let problems = StyleFileSettingsPatch(schema: schema, glyphs: glyphs, assets: assets).apply(patch, to: &settings)
        guard problems.isEmpty else {
            throw ImmersiveMapStyleFileError(reason: .invalidValues, problems: problems)
        }
    }

    /// The map of a night, the look the engine ships: the dark map (the
    /// land a deep blue-grey, the water a navy, the labels a light grey)
    /// under a navy sky, the globe kept in the day's colours under its own
    /// sun. It is a style file like any other, the same one in every
    /// engine (ImmersiveMapCore's `presets/night.imstyle`), and it changes
    /// colours alone, so it applies to an open map from the tiles already
    /// prepared:
    ///
    ///     ImmersiveMapView()
    ///         .styleFile(.night)
    ///
    /// The day is the settings without it. For a night of your own, change
    /// the settings after it, or make the file in the studio.
    public static let night: ImmersiveMapStyleFile = {
        // Without the engine's bundle there is no map either, and the map
        // view says so in its place (`RendererUnavailableView`).
        guard let url = try? ImmersiveMapResourceBundle.bundle().url(forResource: "night", withExtension: "imstyle"),
              let file = try? ImmersiveMapStyleFile(contentsOf: url) else {
            return ImmersiveMapStyleFile(engineVersion: "", patch: [:], glyphs: [])
        }
        return file
    }()

    private init(engineVersion: String, patch: [String: StyleFileValue], glyphs: [ImmersiveMapTextGlyphs]) {
        self.engineVersion = engineVersion
        self.patch = patch
        self.glyphs = glyphs
        self.assets = [:]
    }

    /// Reads a style file from a file on disk.
    ///
    /// - Parameters:
    ///   - url: A file URL of the .imstyle file.
    ///   - glyphs: See `init(data:glyphs:)`.
    public init(contentsOf url: URL, glyphs: [ImmersiveMapTextGlyphs] = []) throws {
        try self.init(data: Data(contentsOf: url), glyphs: glyphs)
    }

    /// The settings with the file's laid over them.
    func applied(to settings: ImmersiveMapSettings) -> ImmersiveMapSettings {
        guard let schema = try? StyleFileSchema.shared() else {
            return settings
        }
        var applied = settings
        let problems = StyleFileSettingsPatch(schema: schema, glyphs: glyphs, assets: assets).apply(patch, to: &applied)
        assert(problems.isEmpty, "A style file read whole takes on any settings: \(problems)")
        return applied
    }
}

/// Why a style file could not be read.
public struct ImmersiveMapStyleFileError: Error, Equatable, Sendable, CustomStringConvertible {
    public enum Reason: Equatable, Sendable {
        /// The bytes do not start with `IMST`: not a style file.
        case notAStyleFile
        /// The protobuf after the magic does not decode.
        case damaged(String)
        /// A layout this engine does not know: a later one, or none.
        case unsupportedFormatVersion(UInt32)
        /// It decodes, but holds values out of their range, or values this
        /// engine cannot take (`problems`).
        case invalidValues
        /// The engine's copy of the schema is not in its resources.
        case schemaUnavailable(String)
        /// A file the style file carries could not be written to the
        /// app's caches, where the map reads it from.
        case assetNotStored(String)
    }

    public let reason: Reason
    /// The values the file may not hold, by path, for `invalidValues`.
    public let problems: [ImmersiveMapStyleFileProblem]

    init(reason: Reason, problems: [ImmersiveMapStyleFileProblem] = []) {
        self.reason = reason
        self.problems = problems
    }

    public var description: String {
        switch reason {
        case .notAStyleFile:
            return "not an .imstyle file: it does not start with IMST"
        case .damaged(let why):
            return "the .imstyle file is damaged: \(why)"
        case .unsupportedFormatVersion(let version):
            return "the .imstyle file is of format \(version), this engine reads \(StyleFileDecoder.formatVersion)"
        case .invalidValues:
            return (["the .imstyle file holds values this engine cannot take:"] + problems.map { "  \($0)" })
                .joined(separator: "\n")
        case .schemaUnavailable(let why):
            return "the engine's .imstyle schema could not be read: \(why)"
        case .assetNotStored(let why):
            return "a file the .imstyle file carries could not be written to the caches: \(why)"
        }
    }
}

extension StyleFileDecoder {
    /// The layout this engine reads, `StyleFile.format_version`.
    static var formatVersion: UInt32 {
        (try? StyleFileSchema.shared().formatVersion) ?? 1
    }
}

public extension ImmersiveMapSettings {
    /// The default settings with a style file's laid over them.
    init(styleFile: ImmersiveMapStyleFile) {
        self = styleFile.applied(to: .default)
    }

    /// These settings with a style file's laid over them: a setting the
    /// file holds takes the file's value, the rest keep theirs.
    func styleFile(_ styleFile: ImmersiveMapStyleFile) -> ImmersiveMapSettings {
        styleFile.applied(to: self)
    }
}
