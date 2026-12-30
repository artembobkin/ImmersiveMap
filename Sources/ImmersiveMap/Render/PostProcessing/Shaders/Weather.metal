// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

#include <metal_stdlib>
using namespace metal;

struct WeatherUniform {
    float4 downAndTilt;
    float3 east;
    float4 offsetAndNear;
    float3 inverseField;
    float2 size; // points, y down
    float pixelsPerPoint;
    float phase;
    float intensity;
    float wind;
    float visibility;
    uint snow;
    float margin;
    float loopSeconds;
};

enum WeatherKind : uint { rainSky, snowSky, drop, flake };

struct WeatherVertexOut {
    float4 position [[position]];
    float2 local;
    half opacity [[flat]];
    half focus [[flat]];
    half streak [[flat]];
    uint kind [[flat]];
};

// Positions, speeds and starting phases are stable across camera changes.
static inline float weatherRandom(uint seed) {
    uint state = seed * 747796405u + 2891336453u;
    uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return float((word >> 22u) ^ word) * (1.0f / 4294967296.0f);
}

vertex WeatherVertexOut weatherVertexShader(uint vertexID [[vertex_id]],
                                            uint instance [[instance_id]],
                                            constant WeatherUniform& u [[buffer(0)]]) {
    float2 corner = float2(vertexID & 1u, vertexID >> 1u) * 2.0f - 1.0f;
    WeatherVertexOut out = {};
    out.local = corner;
    float tilt = u.downAndTilt.w;
    bool snow = u.snow != 0;
    if (instance == 0) {
        out.position = float4(corner.x, -corner.y, 0, 1);
        out.local.y *= tilt;
        out.kind = snow ? snowSky : rainSky;
        out.opacity = half(u.intensity * u.visibility);
        return out;
    }

    uint seed = instance * 8u;
    float speed = snow ? mix(22.0f, 54.0f, weatherRandom(seed)) : mix(345.0f, 610.0f, weatherRandom(seed));
    float trips = max(1.0f, round(u.loopSeconds * speed / u.size.y));
    float travel = u.phase * trips + weatherRandom(seed + 2u);
    float trip = floor(travel);
    float age = fract(travel);
    float distance = (age - 0.5f) * u.size.y;
    uint birth = seed + 0x9e3779b9u * uint(trip >= trips ? 0.0f : trip);
    float3 start = float3(weatherRandom(birth + 1u), weatherRandom(birth + 3u), weatherRandom(birth + 6u));
    float wind = u.wind * (snow ? 0.78f : mix(0.21f, 0.32f, weatherRandom(seed + 5u)));
    float3 velocity = u.downAndTilt.xyz + wind * u.east;
    // Translate before dividing by depth so nearby particles pass faster.
    float3 displacement = velocity * distance + u.offsetAndNear.xyz;
    float angle = 0;
    if (snow) {
        angle = distance * mix(0.022f, 0.055f, weatherRandom(seed + 5u)) + float(seed % 59u);
        displacement += u.east * (sin(angle) * mix(4.0f, 12.0f, weatherRandom(seed + 7u)));
    }

    // A box around the view frustum, in homogeneous coordinates. Movement
    // along the line of sight changes depth before the perspective divide.
    // Wrap outside the image and fade through the near and far faces.
    float2 field = u.size + 2.0f * u.margin;
    float3 cell = fract(start + displacement * u.inverseField);
    float2 xy = (cell.xy - 0.5f) * field;
    float nearPlane = u.offsetAndNear.w;
    float w = mix(nearPlane, 1.0f, cell.z);
    if (any(abs(xy) > 0.5f * field * w)) {
        out.position = float4(2, 2, 0, 1);
        return out;
    }
    float2 center = xy / w;
    float fade = smoothstep(0.0f, 0.09f, min(age, 1.0f - age))
               * smoothstep(0.0f, 0.075f, min(w - nearPlane, 1.0f - w));
    // The volume of a frustum up to depth w grows as w cubed.
    float depth = 1.0f - w * w * w;
    float near = depth * depth;
    float brightness = mix(0.55f, 1.0f, weatherRandom(seed + 4u));
    float2 offset;
    if (snow) {
        // The nearest flakes are out of focus and turn in the light.
        float blur = smoothstep(0.78f, 1.0f, near);
        float radius = max(0.9f / u.pixelsPerPoint, 0.85f + near * 2.2f + blur * 2.9f);
        offset = corner * radius * float2(0.93f + 0.07f * cos(angle), 1.0f);
        out.kind = flake;
        out.focus = half(1.0f - blur);
        out.opacity = half(brightness * (0.64f + 0.36f * depth) * (0.92f + 0.08f * cos(angle * 2.0f)));
    } else {
        // Differentiate xy / w. From above, drops recede towards the
        // vanishing point. As the view tilts, streaks follow the walls.
        float2 motion = (velocity.xy - center * velocity.z) * (trips * u.size.y / (u.loopSeconds * w));
        float rate = length(motion);
        float2 along = rate > 0.001f ? motion / rate : float2(0, 1);
        float2 across = float2(along.y, -along.x);
        // Shorten exposure overhead to keep drops compact at the edges.
        float stretch = smoothstep(0.06f, 0.88f, tilt);
        float halfWidth = max(0.88f / u.pixelsPerPoint, 0.55f + 0.68f * near + 0.09f * (1.0f - stretch));
        float exposure = mix(0.0038f, 0.0115f, stretch) * mix(0.65f, 1.0f, u.intensity);
        float halfLength = min(mix(4.5f, u.margin, stretch), halfWidth + rate * exposure);
        offset = across * (corner.x * halfWidth) + along * (corner.y * halfLength);
        out.kind = drop;
        out.focus = half(depth);
        out.streak = half(smoothstep(1.0f, 2.65f, halfLength / halfWidth));
        out.opacity = half(brightness * (0.39f + 0.43f * depth));
    }
    out.opacity *= half(u.visibility * fade);
    float2 clip = (center + offset) / u.size * 2.0f;
    out.position = float4(clip.x, -clip.y, 0, 1);
    return out;
}

// Premultiplied colour. The blend uses the destination alpha as coverage
// so transparent space stays transparent, including at the globe's edge.
fragment half4 weatherFragmentShader(WeatherVertexOut in [[stage_in]]) {
    half2 p = half2(in.local);
    half3 colour;
    half alpha = in.opacity;
    if (in.kind == rainSky || in.kind == snowSky) {
        half height = 0.5h - 0.5h * p.y;
        if (in.kind == snowSky) {
            colour = mix(half3(0.20h, 0.32h, 0.48h), half3(0.56h, 0.67h, 0.81h), height);
            alpha *= 0.21h + 0.20h * height * height;
        } else {
            colour = mix(half3(0.065h, 0.13h, 0.22h), half3(0.31h, 0.42h, 0.54h), height);
            alpha *= 0.39h + 0.11h * height;
        }
    } else if (in.kind == drop) {
        half width = 1.0h - smoothstep(0.03h, 1.0h, abs(p.x));
        half trail = smoothstep(-1.0h, 0.6h, p.y) * (1.0h - smoothstep(0.65h, 1.0h, p.y));
        colour = mix(half3(0.75h, 0.85h, 0.96h), half3(0.98h, 0.99h, 1.0h), in.focus);
        half head = 1.0h - smoothstep(0.0h, 1.0h, dot(p, p));
        alpha *= mix(head, width * trail, in.streak);
    } else {
        half r2 = dot(p, p);
        half soft = saturate(1.0h - r2);
        half core = 1.0h - smoothstep(0.06h, 0.95h, r2);
        alpha *= mix(0.62h * soft * soft, core, in.focus);
        colour = half3(0.97h, 0.99h, 1.0h);
    }
    return half4(colour * alpha, alpha);
}
