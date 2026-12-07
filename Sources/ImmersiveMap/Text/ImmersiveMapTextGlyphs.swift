// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

/// Where the glyphs of the map's text come from, set with
/// `ImmersiveMapView.labels(glyphs:)`.
///
/// The engine has one source of its own, `system`: the system's fonts,
/// set by Core Text, which draw a name in every script the system has a
/// font for. Another source comes with the product that brings it, as an
/// extension of this type: `ImmersiveMapBakedText` adds `.baked`, the
/// glyphs of an atlas shipped with the app.
public struct ImmersiveMapTextGlyphs: Sendable, Equatable {
    /// What tells one source from another: two values of one identity
    /// are one source, and the renderers of a process that name it share
    /// its atlas.
    package let identity: String
    package let makeSource: @Sendable () -> any GlyphSource

    package init(identity: String, makeSource: @escaping @Sendable () -> any GlyphSource) {
        self.identity = identity
        self.makeSource = makeSource
    }

    /// The system's fonts: the system's own face, and for a script it has
    /// no letters for the face the system falls back to, so a name in
    /// Chinese, Arabic or Hindi is drawn as the system writes it. The
    /// glyphs are drawn as the map first shows them, and nothing of them
    /// ships with the app. The default.
    public static let system = ImmersiveMapTextGlyphs(identity: "system") {
        CoreTextGlyphSource()
    }

    public static func == (lhs: ImmersiveMapTextGlyphs, rhs: ImmersiveMapTextGlyphs) -> Bool {
        lhs.identity == rhs.identity
    }
}
