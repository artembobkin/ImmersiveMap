// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

#include <metal_stdlib>
#include "../../../Globe/Shaders/GlobeLight.h"
using namespace metal;

struct CloudVertexOut {
    float4 position [[position]];
    float3 ray;
};

struct CloudFragmentUniform {
    float4 eyeAndVisibility;
    GlobeLight light;
    float4 rotationAndCoverage;
};

// Unproject the fullscreen triangle once and interpolate its directions.
vertex CloudVertexOut cloudVertexShader(uint vertexID [[vertex_id]],
                                        constant float4x4& rays [[buffer(0)]]) {
    constexpr float2 corners[] = { float2(-1, -1), float2(3, -1), float2(-1, 3) };
    float2 clip = corners[vertexID];
    return { float4(clip, 0, 1), (rays * float4(clip, 1, 1)).xyz };
}

fragment half4 cloudFragmentShader(CloudVertexOut in [[stage_in]],
                                    texturecube<half> mask [[texture(0)]],
                                    constant CloudFragmentUniform& u [[buffer(0)]]) {
    float3 ray = normalize(in.ray);
    float3 eye = u.eyeAndVisibility.xyz;
    float along = -dot(eye, ray);
    float3 closest = eye + ray * along;
    float ground = 1.0f - dot(closest, closest);
    if (along <= 0 || ground <= 0) return half4(0);

    // Sample the cloud shell and its faint shadow at different heights.
    constexpr float height = 0.004f;
    float3 surface = closest - ray * sqrt(ground);
    float3 top = (closest - ray * sqrt(ground + height * (2.0f + height))) / (1.0f + height);
    float3 sun = mix(float3(-0.25f * top.z, 0.8f, 0.25f * top.x),
                     u.light.lightAndStrength.xyz, u.light.lightAndStrength.w);
    float3 shadowPoint = surface + sun * (height / max(0.45f, dot(surface, sun)));

    // Drift east around the polar axis. The cube faces longitude zero at
    // -Z, while the globe's earth-fixed coordinates use +Z.
    float2 cs = u.rotationAndCoverage.xy;
    float2x2 rotation = float2x2(cs.x, -cs.y, -cs.y, -cs.x);
    float3 direction = top;
    direction.xz = rotation * direction.xz;
    shadowPoint.xz = rotation * shadowPoint.xz;

    // Soften fine streaks slightly and cast a more diffuse shadow.
    constexpr sampler s(filter::linear, mip_filter::linear);
    float amount = float(mask.sample(s, direction, bias(0.42f)).r);
    float shadow = float(mask.sample(s, shadowPoint, bias(1.5f)).r);
    float coverage = u.rotationAndCoverage.z;
    float low = 0.22f * (1.0f - coverage) * (1.0f - coverage);
    float high = mix(1.0f, 0.78f, coverage);
    float density = smoothstep(low, high, amount);
    float visibility = u.eyeAndVisibility.w * smoothstep(0.0f, 0.14f, ground)
                     * smoothstep(0.015f, 0.23f, length(top.xz));
    float strength = visibility * coverage * (1.26f - 0.5f * coverage);
    half3 color = globeLitColor(half3(0.98h, 0.995h, 1.0h), top, u.light);
    half3 shadowColor = globeLitColor(half3(0.20h, 0.36h, 0.55h), top, u.light);
    half alpha = half(strength * density);
    half shade = half(strength * smoothstep(low, high, shadow) * 0.14f) * (1.0h - alpha);
    return half4(color * alpha + shadowColor * shade, alpha + shade);
}
