// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

#include <metal_stdlib>
using namespace metal;

struct WeatherUniform {
    float2 size; // points, y down
    float pixelsPerPoint;
    float phase;
    float intensity;
    float wind;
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
    uint kind [[flat]];
};

// Each instance has its own stable depth, speed and starting phase. A new
// trip chooses a fresh horizontal position while the particle is offscreen.
static inline float weatherRandom(uint seed) {
    uint state = seed * 747796405u + 2891336453u;
    uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return float((word >> 22u) ^ word) * (1.0f / 4294967296.0f);
}

vertex WeatherVertexOut weatherVertexShader(uint vertexID [[vertex_id]],
                                            uint instance [[instance_id]],
                                            constant WeatherUniform& u [[buffer(0)]]) {
    float2 corner = float2(vertexID & 1u, vertexID >> 1u) * 2.0f - 1.0f;
    WeatherVertexOut out;
    out.local = corner;
    bool snow = u.snow != 0;
    if (instance == 0) {
        out.position = float4(corner.x, -corner.y, 0, 1);
        out.kind = snow ? snowSky : rainSky;
        out.opacity = half(u.intensity);
        out.focus = 0.0h;
        return out;
    }

    uint seed = instance * 7u;
    float depth = weatherRandom(seed);
    float near = depth * depth;
    float speed = (snow ? mix(26.0f, 106.0f, near) : mix(410.0f, 1280.0f, near))
                * mix(0.8f, 1.2f, weatherRandom(seed + 1u));
    float2 field = u.size + 2.0f * u.margin;
    float trips = max(1.0f, round(u.loopSeconds * speed / field.y));
    float travel = u.phase * trips + weatherRandom(seed + 2u);
    float trip = floor(travel);
    float y = fract(travel) * field.y;
    float x = weatherRandom(seed + 3u + 0x9e3779b9u * uint(trip >= trips ? 0.0f : trip)) * field.x;
    float brightness = mix(0.55f, 1.0f, weatherRandom(seed + 4u));
    float2 offset;
    if (snow) {
        // A slow crosswind and independent eddies. The nearest flakes are
        // out of focus and catch the light as they turn.
        float angle = y * mix(0.022f, 0.055f, weatherRandom(seed + 5u)) + float(seed % 59u);
        x += y * u.wind * 0.85f + sin(angle) * mix(4.0f, 18.0f, depth);
        float blur = smoothstep(0.78f, 1.0f, near);
        float radius = max(0.9f / u.pixelsPerPoint, 0.85f + near * 2.2f + blur * 2.9f);
        offset = corner * radius * float2(0.93f + 0.07f * cos(angle), 1.0f);
        out.kind = flake;
        out.focus = half(1.0f - blur);
        out.opacity = half(brightness * (0.64f + 0.36f * depth) * (0.92f + 0.08f * cos(angle * 2.0f)));
    } else {
        // A short exposure stretches a fast, nearby drop along its path.
        float slope = u.wind * mix(0.53f, 0.68f, weatherRandom(seed + 5u));
        x += slope * y;
        float halfWidth = max(0.85f / u.pixelsPerPoint, 0.54f + 0.66f * near);
        float along = corner.y * speed * mix(0.008f, 0.014f, u.intensity);
        offset = float2(corner.x * halfWidth + slope * along, along);
        out.kind = drop;
        out.focus = half(depth);
        out.opacity = half(brightness * (0.39f + 0.43f * depth));
    }
    float2 center = float2(fract(x / field.x) * field.x, y) - u.margin;
    float2 clip = (center + offset) / u.size * 2.0f - 1.0f;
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
        alpha *= width * trail;
    } else {
        half r2 = dot(p, p);
        half soft = saturate(1.0h - r2);
        half core = 1.0h - smoothstep(0.06h, 0.95h, r2);
        alpha *= mix(0.62h * soft * soft, core, in.focus);
        colour = half3(0.97h, 0.99h, 1.0h);
    }
    return half4(colour * alpha, alpha);
}
