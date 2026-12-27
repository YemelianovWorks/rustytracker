#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Notes as glass tubes. The glass has the colour of the instrument and is as wide
// as the note is loud, and the light in it fades with the sound. The filament
// stands where the pitch is, and vibrato, arpeggios and slides bend it.

namespace {

float speck(float2 p) {
    float3 q = fract(float3(p.xyx) * 0.1031);
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
}

float cloud(float2 p) {
    float2 cell = floor(p), part = fract(p);
    part = part * part * (3 - 2 * part);
    return mix(mix(speck(cell), speck(cell + float2(1, 0)), part.x),
               mix(speck(cell + float2(0, 1)), speck(cell + float2(1, 1)), part.x), part.y);
}

/// The same colours as `Theme.sample`, but deeper.
float3 glassTint(float instrument) {
    float hue = fract(0.58 + instrument * 0.382);
    float3 pure = clamp(abs(fract(hue + float3(0, 2.0 / 3, 1.0 / 3)) * 6 - 3) - 1, 0.0, 1.0);
    return mix(float3(1), pure, 0.72);
}

enum { starts = 1, wavers = 2, steps = 4, repeats = 8, isCut = 16, isReleased = 32, surrounds = 64 };

struct Heard {
    float instrument, start, end, pitch, pitchEnd, delay, depth;
    int flags;
    bool isSilent() const { return instrument == 0; }
    bool begins() const { return flags & starts; }
};

struct Notes {
    device const uchar *bytes;
    int rows, channels;

    Heard at(int row, int channel) const {
        if (row < 0 || row >= rows || channel < 0 || channel >= channels) { return Heard { 0, 0, 0, 0, 0, 0, 0, 0 }; }
        device const uchar *b = bytes + (row * channels + channel) * 8;
        return Heard { float(b[0]), sqrt(b[1] / 255.0), sqrt(b[2] / 255.0), float(b[3]), float(b[4]), (b[6] >> 4) / 16.0, (b[6] & 15) / 15.0, int(b[5]) };
    }
};

}

/// `ranges` has the lowest and the highest pitch of every channel. `now` is the row
/// that plays, below 0 if none does; above it the tubes cool down. `fine` is 0 where rows are only a few
/// pixels high.
[[ stitchable ]] half4 noteTubes(float2 position, half4 color, float2 size, float rowHeight, float rows, float channels, float now, float fine,
                                 device const uchar *bytes, int byteCount, device const float *ranges, int rangeCount) {
    float line = (position.y - size.y / 2) / rowHeight + rows / 2;
    float laneWidth = size.x / channels;
    int row = int(floor(line)), channel = clamp(int(position.x / laneWidth), 0, int(channels) - 1);
    if (row < 0 || row >= int(rows) || byteCount < int(rows * channels) * 8) { return half4(0); }
    Notes notes { bytes, int(rows), int(channels) };
    Heard note = notes.at(row, channel), next = notes.at(row + 1, channel), last = notes.at(row - 1, channel);
    float down = line - row;
    float x = position.x - (channel + 0.5) * laneWidth;
    float most = min(laneWidth / 2 - max(laneWidth * 0.07, 0.4), rowHeight * mix(9.0, 1.05, fine));

    // Warmth of what has just been played, and light on what is to come.
    float away = line - now - 0.5;
    float heat = away < -0.5 ? 0.30 + 0.45 * exp((away + 0.5) * 0.55) : 0.72 - 0.30 * smoothstep(0.0, rows * 0.5, away);
    if (now < 0) { heat = 0.75; }
    bool isNow = row == int(now);
    if (isNow) { heat = 1.25; }

    if (note.isSilent() || (note.begins() && down < note.delay)) { return half4(0); }
    // A note that goes on does so from where the row before left it.
    if (!note.begins() && !last.isSilent()) { note.start = last.end; }
    float level = mix(note.start, note.end, note.begins() ? saturate((down - note.delay) / max(1 - note.delay, 0.01)) : down);
    if (level <= 0.02 && note.end <= 0.02) { return half4(0); }

    float3 tint = glassTint(note.instrument);
    // Narrow ones would be lost in a ribbon.
    float width = most * mix(0.55 + 0.45 * level, 0.26 + 0.74 * level, fine);
    // Round ends, where the tube is closed.
    float round = min(width, rowHeight * 0.42);
    float fromTop = note.begins() || last.isSilent() ? (down - note.delay) * rowHeight - 0.5 : 1e3;
    float toEnd = next.isSilent() || next.begins() ? (1 + (next.begins() ? next.delay : 0) - down) * rowHeight - 1.0 : 1e3;
    if (next.isSilent() && note.end <= 0.02) { toEnd = min(toEnd, (1 - down) * rowHeight); }
    float closing = min(fromTop, toEnd);
    if (closing < 0) { return half4(0); }
    if (closing < round) { width -= round - sqrt(max(round * round - (round - closing) * (round - closing), 0.0)); }
    // An offset starts inside the sample: a corner is ground off.
    if (note.flags & isCut && note.begins()) { width = min(width, x < 0 ? 1e3 : fromTop * 1.6 + width * 0.05 + (fromTop > rowHeight * 0.55 ? 1e3 : 0)); }

    float inside = width - abs(x);
    float cover = smoothstep(-0.35, 0.45, inside);
    float across = clamp(x / max(width, 0.5), -1.0, 1.0);
    float thick = sqrt(max(1 - across * across, 0.0));

    // The light in the gas: strongest where the note starts, then as loud as the sound.
    float glow = heat * mix(0.55 + 0.75 * level, 0.16 + 0.84 * level, fine);
    if (note.flags & isReleased) { glow *= 0.6; }
    if (note.begins()) { glow *= 1 + 0.55 * exp(-(down - note.delay) * 3.2); }
    if (cover <= 0) {
        // Light spreads into the dark around the glass.
        float3 around = tint * tint * glow * 0.42 * exp(inside * mix(0.9, 0.34, fine));
        return half4(half3(around), max(around.r, max(around.g, around.b)));
    }
    float grit = 1 + fine * ((cloud(position * 1.7) - 0.5) * 0.16 + (speck(floor(position * 3)) - 0.5) * 0.10);
    float3 light = tint * tint * glow * (0.30 + 0.62 * thick) * grit;
    // Thick at the sides, where glass gathers its colour.
    light += tint * smoothstep(0.62, 0.98, abs(across)) * 0.34 * (0.35 + glow) * (x < 0 ? 1.15 : 0.8);
    // Ribbed glass tells instruments with close colours apart.
    if (int(note.instrument) / 8 % 2 == 1 && fine > 0) { light *= 0.74 + 0.40 * smoothstep(-0.6, 0.6, sin((position.y + x * 0.35) * 1.45)); }

    // The filament.
    float low = ranges[channel * 2], high = ranges[channel * 2 + 1];
    float reach = max(width - 2.4, 0.0);
    float bend = smoothstep(0.0, 1.0, down);
    float pitch = mix(note.pitch, note.pitchEnd, bend);
    float target = (high > low ? (pitch - low) / (high - low) * 2 - 1 : 0.0) * 0.86;
    float slope = (note.pitchEnd - note.pitch) / max(high - low, 1.0) * 2 * reach / rowHeight;
    if (note.flags & wavers) {
        float turn = position.y / max(rowHeight, 5.0) * 9.4;
        float swing = (0.16 + 0.34 * note.depth);
        target = target * (1 - swing) + sin(turn) * swing;
        slope += cos(turn) * swing * reach * 9.4 / max(rowHeight, 5.0);
    }
    bool isBroken = false;
    if (note.flags & steps) {
        float part = fract(down * 1.5 + row % 2 * 0.5) * 3;
        target = target * 0.5 + (floor(part) - 1) * 0.42;
        isBroken = fract(part) > 0.80;
    }
    if (note.flags & repeats) { isBroken = fract(down * 4) > 0.55; }
    float off = abs(x - target * reach);
    if (note.flags & surrounds) { off = min(off, abs(x + target * reach)); }
    off /= sqrt(1 + slope * slope);
    float thin = fine > 0 ? 0.75 : max(laneWidth * 0.07, 0.35);
    float wire = isBroken ? 0.0 : smoothstep(thin + 0.55, thin - 0.25, off);
    float halo = isBroken ? 0.25 : 1.0;
    float power = heat * (0.25 + 0.75 * level) * (note.flags & isReleased ? 0.35 : 1.0);
    // The name of the note stands in front of it there.
    if (fine > 0 && note.begins()) { power *= mix(0.35, 1.0, smoothstep(0.6, 1.0, down)); }
    light += (mix(tint, float3(1.0, 0.93, 0.80), 0.72) * wire * 1.15 + tint * halo * (0.55 * exp(-off * 0.55) + 0.25 * exp(-off * off * 0.5))) * power;

    // A soft window in the glass, left of the middle.
    float shine = exp(-pow((across + 0.52) * 5.2, 2.0)) * smoothstep(0.0, 4.0, closing);
    light += float3(0.95, 0.97, 1.0) * shine * (0.10 + 0.10 * heat) * fine * (0.7 + 0.6 * cloud(float2(position.x * 0.2, position.y * 0.09)));
    if (isNow) { light += tint * 0.10; }
    // The bright rim of the closed end.
    if (closing < 1.6 && fromTop < 1e3 && fine > 0) { light += tint * 0.30 * smoothstep(1.6, 0.2, closing) * (0.4 + heat); }

    light = light / (1 + 0.28 * max(light.r, max(light.g, light.b)));
    float alpha = cover * clamp(0.62 + 0.3 * glow, 0.0, 1.0);
    return half4(half3(min(light * cover, 1.0) * 1.0), max(alpha, cover * min(max(light.r, max(light.g, light.b)), 1.0f)));
}

/// The same notes on a vacuum fluorescent display. More segments light up the louder
/// a note is, and a white one stands where its pitch is. Every segment has aged
/// differently, and the grid and the glowing wires are in front of them.
[[ stitchable ]] half4 noteSegments(float2 position, half4 color, float2 size, float rowHeight, float rows, float channels, float now, float fine,
                                    device const uchar *bytes, int byteCount, device const float *ranges, int rangeCount) {
    float line = (position.y - size.y / 2) / rowHeight + rows / 2;
    float laneWidth = size.x / channels;
    int row = int(floor(line)), channel = clamp(int(position.x / laneWidth), 0, int(channels) - 1);
    if (row < 0 || row >= int(rows) || byteCount < int(rows * channels) * 8) { return half4(0); }
    Notes notes { bytes, int(rows), int(channels) };
    Heard note = notes.at(row, channel), last = notes.at(row - 1, channel);

    // Segments in a row, and across the lane.
    float lines = fine > 0 ? 4 : 1, bars = fine > 0 ? 11 : laneWidth < 7 ? 1 : 3;
    // Wide lanes do not stretch them.
    float2 pitch = float2(fine > 0 ? min(laneWidth * 0.88 / bars, rowHeight * 0.30) : laneWidth * 0.82 / bars, rowHeight / lines);
    int step = min(int((line - row) * lines), int(lines) - 1);
    float down = (step + 0.5) / lines;
    float x = (position.x - (channel + 0.5) * laneWidth) / pitch.x + bars / 2;
    int bar = int(floor(x));
    if (bar < 0 || bar >= int(bars)) { return half4(0); }
    float2 gap = min(float2(0.55, 0.7), pitch * 0.16);
    float2 out = abs(float2(fract(x) - 0.5, fract((line - row) * lines) - 0.5) * pitch) - pitch / 2 + gap;
    float distance = length(max(out, 0.0)) + min(max(out.x, out.y), 0.0);
    float segment = smoothstep(0.35, -0.25, distance);
    float halo = exp(-max(distance, 0.0) * 0.9) * (1 - segment);

    // What is off can still be made out.
    float3 light = float3(0.026, 0.036, 0.034) * segment * fine;
    bool isOn = !note.isSilent() && !(note.begins() && down < note.delay);
    if (!note.begins() && !last.isSilent()) { note.start = last.end; }
    float level = mix(note.start, note.end, down);
    if (isOn && level > 0.02) {
        float away = line - now - 0.5;
        float heat = now < 0 ? 1.0 : row == int(now) ? 1.7 : away < -0.5 ? 0.42 + 0.50 * exp((away + 0.5) * 0.55) : 0.95 - 0.35 * smoothstep(0.0, rows * 0.5, away);
        float age = 0.84 + 0.32 * speck(float2(bar + channel * 31, row * 4 + step));
        float power = 1.25 * heat * age * (0.55 + 0.45 * level) * (note.flags & isReleased ? 0.6 : 1.0);
        float3 phosphor = mix(glassTint(note.instrument), float3(0.30, 1.0, 0.82), 0.12);

        float middle = (bars - 1) / 2, reach = abs(bar - middle);
        bool isLit = reach <= max(floor(level * (bars + 1) / 2 - 0.01), 0.0);
        // A note starts with a notch, and a shorter one if it starts inside its sample.
        if (fine > 0 && note.begins() && down - note.delay < 1 / lines) { isLit = isLit && reach <= (note.flags & isCut ? 1 : 3); }
        if (note.flags & repeats && step % 2 == 1) { isLit = false; }
        // The name of the note stands in front of its first row.
        float behind = fine > 0 && note.begins() ? 0.45 : 1.0;
        if (isLit) { light += phosphor * (0.35 + 0.65 * phosphor) * power * behind * (segment * 0.9 + halo * 0.35); }

        if (fine > 0) {
            float low = ranges[channel * 2], high = ranges[channel * 2 + 1];
            float place = high > low ? (mix(note.pitch, note.pitchEnd, down) - low) / (high - low) * 2 - 1 : 0;
            place = place * 0.85 * middle;
            if (note.flags & wavers) { place += sin((row * lines + step) * 1.57) * (1 + 1.5 * note.depth); }
            if (note.flags & steps) { place += (step % 3 - 1) * 2; }
            bool isMark = bar == int(clamp(round(place + middle), 0.0, bars - 1));
            bool isOpposite = note.flags & surrounds && bar == int(clamp(round(middle - place), 0.0, bars - 1));
            if (isMark || isOpposite) { light += mix(phosphor, float3(0.92, 1.0, 0.95), 0.7) * power * behind * (segment * 1.1 + halo * 0.5); }
        }
    }
    if (fine > 0) {
        float2 p = position * 0.9;
        float grid = smoothstep(0.42, 0.5, abs(fract(p.x + p.y) - 0.5)) + smoothstep(0.42, 0.5, abs(fract(p.x - p.y) - 0.5));
        light *= 1 - 0.13 * grid;
        light += float3(0.13, 0.04, 0.01) * exp(-pow(fmod(position.y, 61.0) - 30, 2.0) * 6);
    }
    light /= 1 + 0.28 * max(light.r, max(light.g, light.b));
    return half4(half3(light), min(max(light.r, max(light.g, light.b)) * 1.3, 1.0));
}

/// The whole song as the disc of a musical box: a ring for each channel, once
/// around from start to end, with light falling through the slots. `turn` is how much of it has
/// been played, which is at the top under the comb. `song` has the angle across and the rings down.
[[ stitchable ]] half4 songDisc(float2 position, half4 color, float2 size, float2 middle, float radius, float turn, float rings,
                                texture2d<half> song) {
    constexpr sampler along(filter::linear, address::repeat);
    float2 from = position - middle;
    float away = length(from) / radius;
    float3 rgb = float3(0.026, 0.024, 0.022) * (1 + 0.5 * (cloud(position * 0.03) - 0.5));
    // Light under the disc shows at its edge.
    rgb += float3(0.30, 0.16, 0.06) * exp(-max(away - 1, 0.0) * 16) * 0.5;
    float angle = atan2(from.x, -from.y) / (2 * M_PI_F);
    float place = fract(angle + turn);
    float edge = 1.2 / radius;
    if (away < 1 + edge) {
        // The metal turns, the light on it stays.
        float spun = place * 2 * M_PI_F;
        float brush = cloud(float2(away * radius * 1.9, spun * 3.0)) * 0.5 + cloud(float2(away * radius * 0.7 + 40, spun * 1.2)) * 0.5 - 0.5;
        float sheen = pow(abs(cos((angle - 0.09) * 2 * M_PI_F)), 5.0) * 0.55 + pow(abs(cos((angle + 0.17) * 2 * M_PI_F)), 18.0) * 0.35;
        float3 metal = float3(0.30, 0.275, 0.235) * (0.42 + sheen * 0.95 + brush * 0.26);
        float mark = cloud(float2(cos(spun), sin(spun)) * away * radius * 0.05 + 60);
        metal *= 0.88 + 0.24 * mark;

        const float inner = 0.30, outer = 0.955;
        float across = (away - inner) / (outer - inner) * rings;
        float comb = exp(-pow(angle * 2 * M_PI_F * away * radius / 5.0, 2.0)) * (abs(angle) < 0.25 ? 1 : 0);
        if (across > 0 && across < rings) {
            // The first channel is on the outside, where there is most room.
            float ring = rings - 1 - floor(across), part = fract(across);
            float2 where = float2(place, (ring + 0.5) / rings);
            // Near the middle a pixel covers several notes, which would sparkle as they pass.
            float covered = 0.5 / (2 * M_PI_F * away * radius);
            float3 light = 0;
            for (int i = 0; i < 4; i++) { light += float3(song.sample(along, where + float2((i - 1.5) / 4 * covered, 0)).rgb) / 4; }
            float level = max(light.r, max(light.g, light.b));
            float thick = radius * (outer - inner) / rings;
            float slot = smoothstep(0.42, 0.42 - min(1.1 / thick, 0.3), abs(part - 0.5) / (0.55 + 0.45 * sqrt(level)));
            float open = slot * smoothstep(0.02, 0.10, level);
            float played = place < turn ? 1.0 : 0.62;
            float hot = 1 + 2.2 * comb;
            float3 through = light * (0.55 + 0.75 * smoothstep(0.5, 0.0, abs(part - 0.5))) * played * hot;
            // The lower edge of a slot catches the light.
            float lip = slot * (1 - smoothstep(0.42, 0.30, abs(part - 0.5))) * 0.18;
            metal = mix(metal, through + float3(0.012), open) + light * lip * open;
            // Light creeps over the metal beside the slots.
            float3 near = light;
            metal += near * (1 - open) * 0.10 * hot;
            metal *= 1 - 0.10 * smoothstep(0.06, 0.0, min(part, 1 - part)) * step(4.0, thick);
        } else if (away <= inner) {
            // The plate that holds it, with three screws.
            float plate = smoothstep(inner - 0.015, inner - 0.015 - edge, away);
            float3 brass = float3(0.62, 0.47, 0.22) * (0.42 + sheen * 0.8 + brush * 0.30);
            metal = mix(metal * 0.55, brass, plate);
            for (int i = 0; i < 3; i++) {
                float at = (float(i) / 3 - turn) * 2 * M_PI_F;
                float2 q = from / radius - float2(sin(at), -cos(at)) * 0.20;
                float hole = length(q);
                float head = smoothstep(0.030, 0.030 - edge, hole);
                float groove = head * smoothstep(0.005, 0.005 - edge * 0.7, abs(q.x * cos(at * 2.3 + i) + q.y * sin(at * 2.3 + i)));
                metal = mix(metal, float3(0.42, 0.40, 0.37) * (0.7 + q.y * -14), head);
                metal = mix(metal, float3(0.03), groove);
                metal *= 1 - 0.5 * smoothstep(0.038, 0.030, hole) * (1 - head);
            }
            float axle = smoothstep(0.055, 0.055 - edge, away);
            metal = mix(metal, float3(0.55, 0.54, 0.52) * (0.55 + from.y / radius * -9), axle);
            metal *= 1 - 0.6 * smoothstep(0.070, 0.055, away) * (1 - axle);
        }
        metal += float3(1.0, 0.86, 0.6) * smoothstep(3.0 / radius, 0.0, abs(away - 1 + 2.0 / radius)) * 0.16 * (0.4 + sheen);
        rgb = mix(rgb, metal, smoothstep(1 + edge, 1.0, away));
        // The comb: a thin steel edge from the rim inwards, and the shadow it casts.
        if (from.y < 0 && away > inner * 0.94) {
            float shadow = smoothstep(7.0, 0.0, abs(from.x - 4)) * 0.35;
            rgb *= 1 - shadow;
            float steel = smoothstep(1.25, 0.6, abs(from.x));
            rgb = mix(rgb, float3(0.80, 0.80, 0.78) * (0.75 + 0.25 * cloud(float2(3, position.y * 0.4))), steel * 0.72);
        }
    }
    rgb += (speck(floor(position * 3)) - 0.5) * 0.014;
    return half4(half3(clamp(rgb, 0.0, 1.0)), 1);
}
