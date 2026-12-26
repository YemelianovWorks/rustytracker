#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// What the app is made of. Everything is computed from the place on the
// surface; `seed` is where the piece lies, so that no two pieces are alike.

namespace {

float grain(float2 p) {
    float3 q = fract(float3(p.xyx) * 0.1031);
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
}

float smoothNoise(float2 p) {
    float2 cell = floor(p), part = fract(p);
    part = part * part * (3 - 2 * part);
    return mix(mix(grain(cell), grain(cell + float2(1, 0)), part.x),
               mix(grain(cell + float2(0, 1)), grain(cell + float2(1, 1)), part.x), part.y);
}

float roughNoise(float2 p) {
    return smoothNoise(p) * 0.5 + smoothNoise(p * 2.13 + 17.7) * 0.3 + smoothNoise(p * 4.41 + 51.3) * 0.2;
}

float2 turned(float2 p, float angle) {
    return float2(p.x * cos(angle) + p.y * sin(angle), p.y * cos(angle) - p.x * sin(angle));
}

/// Long thin scratches in one direction: 0, or up to 1 in a scratch.
float scratches(float2 p, float angle, float amount) {
    float2 q = turned(p, angle);
    float line = smoothNoise(float2(q.x * 0.012, q.y * 1.3));
    float broken = smoothNoise(float2(q.x * 0.03 + 40, q.y * 0.4));
    return smoothstep(1 - amount, 1 - amount * 0.35, line) * smoothstep(0.35, 0.75, broken);
}

/// How far inside a rounded rectangle, and which way its edge faces.
float3 inside(float2 position, float2 size, float radius) {
    float2 half_ = size / 2, from = position - half_;
    float2 q = abs(from) - half_ + radius;
    float distance = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
    float2 way = max(q.x, q.y) > 0 && min(q.x, q.y) > 0 ? normalize(max(q, 0.0)) : (q.x > q.y ? float2(1, 0) : float2(0, 1));
    return float3(-distance, way * sign(from));
}

/// Light from above on the edge: positive where it is lit.
float edgeLight(float3 place, float width) {
    return smoothstep(width, 0.0, place.x) * dot(place.yz, normalize(float2(-0.45, -0.9)));
}

half4 cut(float3 rgb, float3 place) {
    float alpha = smoothstep(-0.1, 0.6, place.x);
    return half4(half3(clamp(rgb, 0.0, 1.0) * alpha), alpha);
}

}

/// Brushed aluminium, plain or anodised. `raised` is 1, or -1 when set in.
[[ stitchable ]] half4 aluminium(float2 position, half4 color, float2 size, float2 seed, float3 tint, float raised, float radius) {
    float3 place = inside(position, size, radius);
    float2 p = position + seed;
    // The grain of the brush, in three widths.
    float brush = smoothNoise(float2(p.x * 0.016, p.y * 2.9)) * 0.45
                + smoothNoise(float2(p.x * 0.05 + 31, p.y * 5.7)) * 0.35
                + smoothNoise(float2(p.x * 0.006 + 7, p.y * 0.9)) * 0.2 - 0.5;
    // Bands of light, as brushed metal reflects a room.
    float across = position.x / max(size.x, 1.0) + 0.12 * position.y / max(size.y, 1.0);
    float sheen = 0.5 + 0.5 * sin(across * 5.4 + seed.y * 0.013 + 0.7) * cos(across * 2.3 + 0.4);
    float worn = roughNoise(p * 0.018) - 0.5;
    float light = 0.80 + 0.17 * sheen + brush * 0.24 + worn * 0.14 + (grain(floor(p * 3)) - 0.5) * 0.035;
    float3 rgb = tint * light;
    // Scratches go through the colour to the bare metal.
    float scratch = scratches(p, 0.35, 0.20) * 0.8 + scratches(p + 90, -0.9, 0.16) * 0.6 + scratches(p + 333, 1.35, 0.13) * 0.5;
    rgb = mix(rgb, float3(0.86, 0.87, 0.88), min(scratch, 1.0) * 0.34 * (0.35 + 0.65 * tint.g / 0.775));
    // Fingers have dulled some parts.
    rgb *= 1 - 0.05 * smoothstep(0.55, 0.8, roughNoise(p * 0.035 + 70));
    rgb += edgeLight(place, 1.6) * raised * 0.34;
    rgb *= raised > 0 ? 1.0 : 0.88 + 0.12 * smoothstep(0.0, 5.0, position.y);
    return cut(rgb, place);
}

/// Oiled walnut.
[[ stitchable ]] half4 walnut(float2 position, half4 color, float2 size, float2 seed) {
    float2 p = position + seed + 400;
    // The grain runs along the longer side.
    if (size.y > size.x) { p = p.yx; }
    float2 bent = float2(p.x * 0.0035, p.y * 0.020);
    float flow = roughNoise(bent + float2(0, roughNoise(bent * 1.7 + 11) * 0.55));
    float rings = 0.5 + 0.5 * sin((flow * 9 + p.y * 0.018) * 4.2);
    float fibre = smoothNoise(float2(p.x * 0.03, p.y * 1.7)) * 0.6 + smoothNoise(float2(p.x * 0.09, p.y * 4.1)) * 0.4;
    float3 rgb = mix(float3(0.17, 0.088, 0.046), float3(0.36, 0.205, 0.11), rings * 0.42 + fibre * 0.46);
    // Open pores: short dark strokes.
    float pore = smoothstep(0.80, 0.93, smoothNoise(float2(p.x * 0.10 + 5, p.y * 1.5)));
    rgb *= 1 - 0.5 * pore;
    rgb *= 0.86 + 0.28 * roughNoise(p * 0.012 + 3);
    rgb += scratches(p, 0.8, 0.12) * 0.07;
    return half4(half3(rgb), 1);
}

/// A matte moulded key. `lit` is how strongly a lamp shines through all of it, and
/// `behind` how much light a key that is off lets through around its legend.
[[ stitchable ]] half4 plastic(float2 position, half4 color, float2 size, float2 seed, float3 tint, float raised, float radius, float lit, float behind) {
    float3 place = inside(position, size, radius);
    float2 p = position + seed;
    // The texture of the mould, and the polish of many fingers in the middle.
    float2 middle = (position - size / 2) / max(size / 2, 1.0);
    float touched = smoothstep(1.0, 0.1, length(middle * float2(0.9, 1.0)));
    float texture = (roughNoise(p * 1.9) - 0.5) * mix(0.30, 0.20, touched) + (grain(floor(p * 3)) - 0.5) * 0.13;
    float3 rgb = tint * (1 + texture + (roughNoise(p * 0.05) - 0.5) * 0.10);
    // Hollowed a little: darker at the top, lighter below.
    rgb *= 0.86 + 0.26 * smoothstep(-1.0, 1.0, middle.y * raised);
    // Edges have worn paler.
    float rubbed = smoothstep(2.6, 0.4, place.x) * smoothstep(0.45, 0.75, roughNoise(p * 0.16));
    rgb = mix(rgb, rgb * 1.5 + 0.10, rubbed * 0.55);
    rgb += (scratches(p, 0.5, 0.12) + scratches(p + 50, -0.7, 0.10)) * 0.035;
    if (behind > 0) {
        // No two lamps are equally old.
        float lamp = behind * (0.75 + 0.5 * grain(floor(seed)));
        float2 from = (position - size / 2) / 15;
        rgb += float3(1.0, 0.56, 0.22) * lamp * (0.055 * exp(-dot(from, from)) + 0.11 * smoothstep(2.2, 0.2, place.x));
    }
    if (lit > 0) {
        // The lamp is brightest where it sits.
        float glow = exp(-1.1 * dot(middle * float2(0.75, 0.9), middle * float2(0.75, 0.9)));
        rgb = mix(rgb, tint * (0.62 + 0.75 * glow) + 0.18 * glow * glow, lit) * (1 + texture * 0.7);
    }
    rgb += edgeLight(place, 1.8) * raised * 0.20;
    rgb *= raised > 0 ? 1.0 : 0.55 + 0.45 * smoothstep(0.0, 6.0, place.x);
    return cut(rgb, place);
}

/// The screen of an oscilloscope: phosphor behind glass with a grid cut into it.
[[ stitchable ]] half4 phosphor(float2 position, half4 color, float2 size, float2 seed, float radius) {
    float3 place = inside(position, size, radius);
    float2 p = position + seed;
    float2 middle = (position - size / 2) / max(size / 2, 1.0);
    // Powder on the inside of the glass, burnt unevenly.
    float3 rgb = float3(0.014, 0.050, 0.031) * (1.35 - 0.42 * dot(middle, middle));
    rgb *= 0.86 + 0.28 * roughNoise(p * 0.022 + 8) + (grain(floor(p * 3)) - 0.5) * 0.30;
    // Squares from the middle, with five ticks to each on the axes.
    float unit = max(min(size.x, size.y) / 8, 14.0);
    float2 from = position - size / 2;
    float2 away = abs(fract(from / unit + 0.5) - 0.5) * unit;
    float line = smoothstep(0.85, 0.25, min(away.x, away.y));
    float2 tick = abs(fract(from / unit * 5 + 0.5) - 0.5) * unit / 5;
    float ticks = max(smoothstep(0.8, 0.25, tick.x) * step(abs(from.y), 3.0), smoothstep(0.8, 0.25, tick.y) * step(abs(from.x), 3.0));
    float axis = smoothstep(0.95, 0.3, min(abs(from.x), abs(from.y)));
    // Lamps at the edge light the cuts.
    float lit = 0.7 + 0.3 * abs(middle.y);
    rgb += float3(0.055, 0.125, 0.085) * lit * max(line * (0.8 + 0.4 * roughNoise(p * 0.3)), max(ticks, axis) * 1.35);
    rgb *= 0.30 + 0.70 * smoothstep(0.0, 11.0, place.x);
    return cut(rgb, place);
}

/// A dark display set into the panel.
[[ stitchable ]] half4 display(float2 position, half4 color, float2 size, float2 seed, float radius) {
    float3 place = inside(position, size, radius);
    float2 p = position + seed;
    float3 rgb = float3(0.030, 0.034, 0.036) + (roughNoise(p * 0.03) - 0.5) * 0.012;
    rgb *= 0.35 + 0.65 * smoothstep(0.0, 7.0, position.y);
    rgb += max(-edgeLight(place, 1.4), 0.0) * 0.40;
    return cut(rgb, place);
}

/// The walls of a recess and the reflection on the glass over it. `lean` says
/// from where it is seen: what is inside has moved by `depth` times as much.
[[ stitchable ]] half4 recess(float2 position, half4 color, float2 size, float2 lean, float depth, float shines) {
    float reach = min(size.x, size.y * 1.6);
    float across = position.x + position.y * 0.42 + (lean.x + lean.y * 0.42) * reach * 0.28;
    float shine = shines * (0.055 * smoothstep(reach * 0.62, reach * 0.60, across) * (1 - 0.7 * position.y / size.y)
                + 0.03 * smoothstep(reach * 0.70, reach * 0.71, across) * smoothstep(reach * 0.79, reach * 0.78, across));
    // How far each point is inside the wall that is seen.
    float2 wall = lean * depth;
    float side = wall.x > 0 ? wall.x - position.x : position.x - size.x - wall.x;
    float level = wall.y > 0 ? wall.y - position.y : position.y - size.y - wall.y;
    float inSide = abs(wall.x) > 0.01 ? smoothstep(-0.6, 0.2, side) : 0;
    float inLevel = abs(wall.y) > 0.01 ? smoothstep(-0.6, 0.2, level) : 0;
    float covered = max(inSide, inLevel);
    // Light comes from above, so the lower wall is lit and the upper one is not.
    float grey = inLevel > inSide ? (wall.y > 0 ? 0.015 : 0.20) : 0.07;
    // The wall also shades what lies next to it.
    float shade = 0.30 * max(abs(wall.x) > 0.01 ? smoothstep(-depth, 0.0, side) : 0.0, wall.y > 0.01 ? smoothstep(-depth, 0.0, level) : 0.0);
    float alpha = max(max(covered, shade), shine);
    return half4(half3(mix(shine, grey, covered)), alpha);
}

/// Glass in front of something: scratches and dust, and clear otherwise.
[[ stitchable ]] half4 glass(float2 position, half4 color, float2 size, float2 seed) {
    float2 p = position + seed;
    float scratch = scratches(p, 0.45, 0.14) * 0.09 + scratches(p + 200, -0.35, 0.12) * 0.07;
    float2 cell = floor(p / 7);
    float dust = grain(cell + 3) > 0.965 ? smoothstep(0.7, 0.2, length(fract(p / 7) * 7 - 1 - 5 * float2(grain(cell), grain(cell + 9)))) * 0.18 : 0;
    float smudge = 0.018 * smoothstep(0.58, 0.8, roughNoise(p * 0.02 + 30));
    float alpha = min(scratch + dust + smudge, 0.5);
    return half4(half3(alpha), alpha);
}

/// The wheel of a turntable: turned aluminium with a hollow for the finger and
/// a milled rim. The shine stays with the light while the wheel turns.
[[ stitchable ]] half4 cueWheel(float2 position, half4 color, float2 size, float2 seed, float angle) {
    float radius = min(size.x, size.y) / 2 - 3;
    float2 from = position - size / 2;
    float away = length(from) / radius;
    float around = atan2(from.y, from.x);
    // A shadow on the panel.
    float shadow = 0.55 * smoothstep(1.12, 0.92, length(from - float2(0, 2.5)) / radius);
    float edge = smoothstep(1.0, 1.0 - 1.4 / radius, away);
    float2 turned = float2(cos(angle), sin(angle));
    float2 own = float2(from.x * turned.x + from.y * turned.y, from.y * turned.x - from.x * turned.y);
    float3 rgb;
    if (away > 0.84) {
        float tooth = sin((around - angle) * 54);
        float light = 0.5 - 0.5 * sin(around);
        rgb = float3(0.12, 0.12, 0.125) * (0.55 + 0.9 * light) * (0.72 + 0.42 * tooth);
        rgb *= 0.6 + 0.4 * smoothstep(0.84, 0.88, away);
    } else {
        // Light runs along the grooves in two fans.
        float fan = pow(abs(cos(around + 0.9)), 5.0) + 0.55 * pow(abs(cos(around - 0.5)), 9.0);
        float groove = roughNoise(float2(away * radius * 2.6, 3.0 + seed.x)) - 0.5;
        rgb = float3(0.60, 0.605, 0.61) * (0.62 + 0.62 * fan) + groove * 0.11;
        rgb += (roughNoise(own * 0.09 + seed) - 0.5) * 0.07;
        rgb += scratches(own + seed, 0.6, 0.12) * 0.10;
        rgb *= 0.75 + 0.25 * smoothstep(0.84, 0.80, away);
        float2 hollow = (own - float2(0, -0.52 * radius)) / (0.185 * radius);
        float depth = length(hollow);
        // Lit from above, whichever way it is turned.
        float2 centre = float2(0.52 * radius * turned.y, -0.52 * radius * turned.x);
        float up = (from.y - centre.y) / (0.185 * radius);
        rgb = mix(rgb, float3(0.40, 0.405, 0.41) * (0.75 + 0.55 * up), smoothstep(1.05, 0.93, depth));
    }
    float alpha = max(edge, shadow);
    return half4(half3(clamp(rgb, 0.0, 1.0) * edge), alpha);
}
