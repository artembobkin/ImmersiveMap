// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

//
//  TilePalette.h
//  ImmersiveMap
//
//  The colours of the tiles: a tile's style table names a colour of the
//  frame's palette (Style.paletteIndex), and the palette holds the colour
//  every tile draws it in this frame, resolved on the CPU for the surface
//  and the camera zoom (TilePaletteRenderSubsystem). Every tile pipeline
//  reads it at the same buffer index of the vertex and the fragment stage.
//

#include <metal_stdlib>
using namespace metal;

#ifndef TILE_PALETTE
#define TILE_PALETTE

/// Mirror of the Swift `TilePolygonStyle`: the colour's place in the
/// frame's palette and the flags the tile's passes were chosen by.
struct Style {
    uint paletteIndex;
    uint flags;
};

/// Mirror of the Swift `TilePaletteColor`: one colour of the frame's
/// palette, final for the frame (the globe's look handed over, the veil
/// applied).
struct TilePaletteColor {
    float4 color;
};

/// The buffer index of the frame's palette, in the vertex and the fragment
/// stage alike. Mirrored by `TilePaletteFrame.bufferIndex`.
#define kTilePaletteBufferIndex 20

/// The colour a style draws in this frame.
static inline half4 tileStyleColor(constant Style* styles,
                                   constant TilePaletteColor* palette,
                                   uint styleIndex) {
    return half4(palette[styles[styleIndex].paletteIndex].color);
}

#endif
