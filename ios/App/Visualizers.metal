#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Effects of old demos, moved by the music. `sound` is bass, middle and treble
// from 0 to 1. Nothing flashes: brightness follows the smoothed levels.

static float3 palette(float t) {
    // Slate, blue, pink and orange, as in the rest of the app.
    return float3(0.42, 0.36, 0.48) + float3(0.46, 0.30, 0.40) * cos(6.28318 * (t + float3(0.02, 0.22, 0.52)));
}

static float hash(float2 p) {
    return fract(sin(dot(p, float2(12.9898, 78.233))) * 43758.5453);
}

[[ stitchable ]] half4 plasma(float2 position, half4 color, float2 size, float time, float3 sound) {
    // Large pixels, as such effects had.
    float pixel = max(floor(size.x / 160.0), 2.0);
    float2 p = (floor(position / pixel) * pixel - size / 2) / min(size.x, size.y) * 2;
    float reach = 1.0 + sound.x * 0.8;
    float v = sin(p.x * 3.1 * reach + time * 0.9);
    v += sin(p.y * 2.7 - time * 0.7 + sound.y * 2);
    v += sin((p.x + p.y) * 2.3 + time * 0.5);
    float2 c = p + float2(sin(time * 0.41), cos(time * 0.33)) * 0.8;
    v += sin(length(c) * (4.5 + sound.x * 2) - time * 1.3);
    float3 rgb = palette(v * 0.22 + time * 0.03) * (0.55 + 0.45 * sound.x + 0.2 * sound.z);
    return half4(half3(rgb), 1);
}

[[ stitchable ]] half4 tunnel(float2 position, half4 color, float2 size, float time, float3 sound) {
    float2 p = (position - size / 2) / min(size.x, size.y) * 2;
    p += float2(sin(time * 0.53), cos(time * 0.37)) * 0.28;
    float radius = max(length(p), 0.02);
    float angle = atan2(p.y, p.x) / 6.28318;
    float depth = 0.55 / radius + time * 0.9;
    float2 tile = float2(angle * 12 + time * 0.25 + 0.6 * sin(depth * 0.35), depth * 2);
    float2 cell = floor(tile), inside = fract(tile);
    // Raised tiles, like the buttons of a tracker.
    float edge = smoothstep(0.0, 0.10, min(min(inside.x, inside.y), min(1 - inside.x, 1 - inside.y)));
    float around = fmod(cell.x + 1200, 12.0);
    float lit = hash(float2(around, cell.y));
    float glow = smoothstep(0.55, 1.0, lit) * (0.25 + sound.y * 1.6);
    float3 rgb = palette(cell.y * 0.045 + around * 0.02) * (0.28 + 0.55 * edge * (0.4 + sound.x) + glow);
    rgb *= smoothstep(0.0, 0.75, radius);
    return half4(half3(rgb), 1);
}

[[ stitchable ]] half4 stars(float2 position, half4 color, float2 size, float time, float3 sound) {
    float2 p = (position - size / 2) / min(size.x, size.y);
    float turn = 0.12 * sin(time * 0.17);
    p = float2(p.x * cos(turn) - p.y * sin(turn), p.x * sin(turn) + p.y * cos(turn));
    float3 rgb = float3(0.015, 0.015, 0.045) + float3(0.10, 0.05, 0.16) * sound.x * exp(-3 * length(p));
    for (int layer = 0; layer < 7; layer++) {
        float depth = fract(layer / 7.0 + time * 0.09);
        float2 grid = p * mix(16.0, 0.8, depth) + layer * 17.3;
        float2 cell = floor(grid);
        float chance = hash(cell + layer);
        if (chance < 0.72) { continue; }
        float2 place = 0.25 + 0.5 * float2(hash(cell + 3.1), hash(cell + 7.7));
        float distance = length(fract(grid) - place);
        float star = smoothstep(0.055 + 0.05 * sound.z, 0.0, distance);
        float seen = smoothstep(0.0, 0.25, depth) * smoothstep(1.0, 0.85, depth);
        rgb += star * seen * mix(float3(0.65, 0.78, 1.0), float3(1.0, 0.75, 0.5), hash(cell + 1.7)) * (0.7 + 0.8 * sound.y);
    }
    return half4(half3(rgb), 1);
}

// The surface of old diodes: matte, scuffed plastic. The noise runs over the
// whole panel and is not repeated for each diode, so no two are alike.

static float grain(float2 p) {
    float3 q = fract(float3(p.xyx) * 0.1031);
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
}

static float smoothNoise(float2 p) {
    float2 cell = floor(p), part = fract(p);
    part = part * part * (3 - 2 * part);
    return mix(mix(grain(cell), grain(cell + float2(1, 0)), part.x),
               mix(grain(cell + float2(0, 1)), grain(cell + float2(1, 1)), part.x), part.y);
}

static float roughNoise(float2 p) {
    return smoothNoise(p) * 0.5 + smoothNoise(p * 2.13 + 17.7) * 0.3 + smoothNoise(p * 4.41 + 51.3) * 0.2;
}

/// `gap` is the space around a diode, and `height` where the last row ends.
[[ stitchable ]] half4 wornDiodes(float2 position, half4 color, float2 pitch, float2 gap, float height) {
    if (position.y >= height) { return color; }
    float2 inside = fmod(position, pitch);
    float2 edge = min(inside - gap, pitch - gap - inside);
    float deep = min(edge.x, edge.y);
    if (deep < -0.5) { return color; }

    float2 p = position + 211;
    // The edges are rubbed unevenly.
    float body = smoothstep(-0.7, 1.0, deep + (roughNoise(p * 0.38) - 0.55) * 1.5);
    // Frosted by a fine grain, blotched, and cloudier in some parts of the panel.
    float fine = grain(floor(p * 3)) - 0.5;
    float blotch = roughNoise(p * 0.24) - 0.5;
    float cloud = roughNoise(p * 0.021 + 9) - 0.5;
    float strength = 1 + fine * 0.24 + blotch * 0.62 + cloud * 0.7;
    // Rubbed along two directions.
    float2 one = float2(p.x * 0.94 + p.y * 0.34, p.y * 0.94 - p.x * 0.34);
    float2 two = float2(p.x * 0.80 - p.y * 0.60, p.y * 0.80 + p.x * 0.60);
    float scuff = smoothstep(0.72, 0.95, smoothNoise(one * float2(0.07, 1.5)))
                + smoothstep(0.80, 0.97, smoothNoise(two * float2(0.10, 1.9)));
    // A few stains, only in some parts of the panel.
    float pit = smoothstep(0.86, 1.0, smoothNoise(p * 0.31 + 77)) * smoothstep(0.45, 0.7, smoothNoise(p * 0.045 + 5));

    float3 rgb = float3(color.rgb);
    float light = max(rgb.r, max(rgb.g, rgb.b));
    rgb *= clamp(strength, 0.35, 1.35) * mix(0.42, 1.0, body) * (1 - 0.38 * pit);
    // Scuffs are pale without power, and block the light with it.
    rgb = mix(rgb, mix(float3(0.17, 0.165, 0.155), rgb * 0.62 + 0.05, smoothstep(0.25, 0.7, light)), min(scuff, 1.0) * 0.6 * body);
    return half4(half3(rgb), color.a);
}
