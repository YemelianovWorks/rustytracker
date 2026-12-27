#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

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
