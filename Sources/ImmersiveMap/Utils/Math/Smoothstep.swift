// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

/// A share of the way, 0...1, eased to start and arrive at rest: the Hermite
/// step of the shaders, on the CPU, which every fade and ramp of the map
/// runs by. A share outside the range is held at its ends.
func smoothstep<Share: BinaryFloatingPoint>(_ share: Share) -> Share {
    let t = min(max(share, 0), 1)
    return t * t * (3 - 2 * t)
}

/// How far `x` is from `edge0` to `edge1`, eased: 0 at `edge0` and before
/// it, 1 at `edge1` and past it.
func smoothstep<Share: BinaryFloatingPoint>(edge0: Share, edge1: Share, x: Share) -> Share {
    smoothstep((x - edge0) / (edge1 - edge0))
}
