---
paths:
  - "Sources/ImmersiveMap/UI/**"
  - "Sources/ImmersiveMap/Configuration/**"
  - "Sources/ImmersiveMap/Style/**"
  - "Sources/ImmersiveMap/Schema/**"
---

# Public API and style

The code shows how the pieces are wired. These are the decisions behind it, which the code cannot show.

- Rendering parameters live on the style, never in the engine. The engine reads the feature facts from the schema and the drawing parameters from the style and decides nothing of its own: a road's width, level, class priority, every decoration's dimensions, a colour, a cap, a join. A new drawing knob is a field on the style (`Style/`), not a constant in a shader, a parser or a resolver. How a layer appears or disappears with the zoom is one of those fields: an `ImmersiveMapZoomFade` on the fill or the line pass, evaluated against the camera zoom, never a band built into the engine.
- The schema and the style are two halves and stay separate. The schema (`Schema/`) says what a feature is and answers with facts. The style (`Style/`) says only how it draws, reading the facts from its context. Schema-specific logic never reaches `Render`, `Tile` or `Labels`, which consume only normalized data.
- There is no tile-provider abstraction, on purpose. The tile source is one of two values, tiles by address (a URL template, as the engine's style files name the hosted one) or a PMTiles archive (`ImmersiveMapTileSource`), plus request headers, and everything about interpreting the bytes belongs to the map style. Do not introduce a provider protocol.
- A style's configuration fingerprint is part of the disk-cache identity. A change to what a style's configuration means must change the fingerprint, or a warm cache keeps serving tiles baked under the old configuration.
- Every colour a tile draws lives in the style's palette (`ImmersiveMapPalette`), never in a feature's style: the fills, the lines, the buildings, the labels' letters and halos, the POIs' plates and the route signs. A `FeatureStyle`, a `LabelTextStyle` and a `RouteShieldAppearance` name a colour (`ImmersiveMapColorID`) and compute none, and a key names one colour, since the tiles keep the first style of a key. A colour is a curve of the camera zoom (`ImmersiveMapPaletteColor`, `ImmersiveMapRGBACurve`) and follows nothing of the surface: whether a globe or a plane shows at a zoom is the style author's to think of. The frame resolves it on the CPU (`TilePaletteRenderSubsystem`): the tiles read it from a buffer, the labels from `TilePaletteFrame.colors`. So a recolour draws from the prepared tiles already made: only what the passes are chosen by (a colour opaque at every zoom or not, how many colours there are) is part of the cache identity (`ImmersiveMapPalette.layoutFingerprint`). What else of the style a frame draws by (the base colours, the hillshade, the terrain's occlusion, the trees' colours, the labels' opacity) is read from the settings' style every frame too (`MapStyleFrameLook`), never kept by the renderer, so a style that differs in these alone applies to an open map.
