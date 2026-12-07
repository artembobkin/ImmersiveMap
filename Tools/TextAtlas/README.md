# Text Atlas Tooling

The text atlases are baked in ImmersiveMapCore, in
`crates/map-assets/labels/bake/`, the one bake every port of the engine reads.
The README beside it (`crates/map-assets/labels/README.md`) is the reference
for the fonts, the tools and their versions, the charset and the licences.
Nothing is baked in this repository.

The atlases are not the map's default text. The engine sets its text with the
system's fonts, drawn on demand in every script the system has a font for, and
ships no atlas of its own. The baked atlases, Latin and Cyrillic letters only,
are the glyphs of a product of their own, `ImmersiveMapBakedText`, which an app
links and asks for with `.labels(glyphs: .baked)`.

This package ships a copy of the result in
`Sources/ImmersiveMapBakedText/Resources`, since SwiftPM takes a package's
resources from the package alone:

- `atlas.json` and `atlas.bgra`, the bold atlas (Noto Sans Bold)
- `atlas_thin.json` and `atlas_thin.bgra`, the thin atlas (Noto Sans Regular)

The JSON files are the core's, byte for byte. A `.bgra` file is the pixels of
the core's `atlas.webp` or `atlas_thin.webp` as they go to the GPU: BGRA8,
straight alpha, the top row first, `width * height * 4` bytes with no header
(the JSON carries the dimensions).

## Taking a new bake

A new atlas starts in the core. Once it is committed there, bring it here from
a checkout of the core:

```sh
Tools/TextAtlas/import_text_atlases.sh /path/to/ImmersiveMapCore
```

The script decodes each WebP losslessly with `dwebp` (`brew install webp`),
swaps the red and blue channels with `python3`, and writes the four files.

Then update `TextAtlasRawResourceTests` with the digests from the core's
README: the SHA-256 of each JSON file and of each image's decoded RGBA pixels.
The test fails while the copy here and the core's files differ, so the files
and the test's values change in one commit.

A pair is always taken together. A JSON from one bake with the pixels of
another makes the shader sample glyphs where they are not.
