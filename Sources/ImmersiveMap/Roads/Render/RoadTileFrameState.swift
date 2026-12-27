// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

/// What the road tiles tell the rest of the frame.
struct RoadTileFrameState: FrameState {
    /// The road tiles the frame draws as meshes, each in its copy of the
    /// world: the map's own flat roads are left out inside their squares
    /// (`RoadTileHiding`). A tile that is not drawn (not loaded yet,
    /// missing, unreadable, or the roads turned off) is not here, and the
    /// flat roads draw there.
    var drawnTiles: [VisibleTile] = []
}
