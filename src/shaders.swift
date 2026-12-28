// The GPU half of the forest: every per-pixel loop of the old CPU renderer,
// ported line for line (main.swift keeps the scene: path, land, what grows
// where, and each tree's shape). `SEED` is prepended at runtime, so the hash
// below gives the same numbers as the Swift `hash`.
let shaderPrelude = #"""
#include <metal_stdlib>
using namespace metal;

// The Swift hash, bit for bit, in 32-bit math.
float H(int a, int b, int c) {
    uint h = uint(a) * 0x8da6b343u + uint(b) * 0xd8163841u + uint(c) * 0xcb1ab31fu + uint(SEED ^ (SEED >> 32));
    h ^= h >> 16; h *= 0x7feb352du; h ^= h >> 15; h *= 0x846ca68bu; h ^= h >> 16;
    return float(h >> 8) * (1.0f / 16777216.0f);
}
float noise(float x, float y, int k) {
    float fx = floor(x), fy = floor(y); int xi = int(fx), yi = int(fy);
    float u = x - fx, v = y - fy, su = u * u * (3 - 2 * u), sv = v * v * (3 - 2 * v);
    float a = H(xi, yi, k), b = H(xi + 1, yi, k), c = H(xi, yi + 1, k), d = H(xi + 1, yi + 1, k);
    return a + (b - a) * su + (c - a) * sv + (a - b - c + d) * su * sv;
}
float sm(float e0, float e1, float x) { float t = clamp((x - e0) / (e1 - e0), 0.0f, 1.0f); return t * t * (3 - 2 * t); }
"""#

let shaderSource = shaderPrelude + #"""

struct U {
    float2 cam, fwd, rgt;
    float f, cx, yh, eyeAlt;
    float haze, t, yaw, dapple;
    float4 skyTop, skyLow, fogc, light;
    int w, h, stars, nBumps;
    float sCam, sOff; int nPts, woodblock;
    float4 terms[3];
    float4 weather; // cloud cover, rain, snow, temperature C
    float4 stream; // centre and unit vector along the ice
    float4 banks;  // ice level, half-width, bend direction, visibility
    float4 deck;   // half-length, half-width, signed rise, BridgeStyle
    float edgeFade, lamplight, flow, baking;
};
struct Bump { float2 c; float height, radius, sharp, p0, p1, p2; };
struct T { float su, sb, sc, z, fz, alpha, height, crown, base, trunk, tint; int id; float decoration; int species, p0, p1; };
struct P { float4 p; float2 q; int thing, type; };

constant float3 fir = float3(30, 66, 44), needle = float3(34, 62, 40), redBark = float3(108, 56, 40), bark = float3(78, 56, 42);
constant float3 dryGrass = float3(150, 140, 92), stone = float3(118, 116, 112), farWoods = float3(40, 64, 50);
constant float3 snow = float3(232, 236, 244), trodden = float3(196, 192, 190), soil = float3(120, 98, 76);
constant float3 birchBark = float3(226, 222, 210), twig = float3(96, 72, 64);
constant float3 bulbs[5] = { float3(255, 74, 62), float3(255, 188, 55), float3(76, 230, 157), float3(89, 158, 255), float3(255, 224, 164) };
constant float3 paper[16] = { float3(244, 235, 216), float3(210, 215, 205), float3(158, 181, 185), float3(85, 132, 160), float3(29, 69, 111),
    float3(22, 35, 62), float3(27, 61, 45), float3(57, 105, 70), float3(150, 140, 92), float3(196, 158, 80),
    float3(86, 60, 46), float3(112, 70, 54), float3(118, 116, 110), float3(204, 72, 50), float3(26, 26, 32), float3(30, 32, 50) };
constant float3 lumW = float3(0.3, 0.59, 0.11);
constant ushort ink = 15;

int fl(float x) { return int(floor(x)); }

// (height, woods), as Land.sample.
float2 land(float2 p, constant U& u, constant Bump* B) {
    float e = 7 * noise(p.x / 90, p.y / 90, 20) + 2 * noise(p.x / 23, p.y / 23, 21);
    for (int i = 0; i < u.nBumps; i++) {
        Bump b = B[i];
        float d2 = distance_squared(p, b.c);
        if (d2 >= b.radius * b.radius) continue;
        float q = sqrt(d2) / b.radius;
        e += b.sharp == 0 ? b.height * (1 - q) * (1 - q) * (1 + 2 * q)
            : b.height * pow(1 - q, b.sharp) * (0.8f + 0.4f * noise(p.x / 70, p.y / 70, 24));
    }
    return float2(e, sm(165, 110, e) * sm(0.3, 0.6, noise(p.x / 140, p.y / 140, 22)));
}
float fogAt(float z, constant U& u) { return 1 - (1 - u.haze * (1 - exp(-z / 30))) * exp(-z / 5000); }

// MARK: Things, as screen-space boxes drawn far to near

struct VOut { float4 pos [[position]]; uint prim [[flat]]; };
struct FOut { float4 c [[color(0)]]; float near [[color(1)]]; };

int2 rowsOf(T t, float m0, float m1, constant U& u) {
    return int2(int(max(0.0f, floor(t.sb - m1 * t.sc))), int(min(float(u.h - 1), ceil(t.sb - m0 * t.sc))));
}
int2 colsAt(float su, float a, float b, float sc, constant U& u) { // screen columns covering metres a...b across
    return int2(int(max(0.0f, floor(su + a * sc))), int(min(float(u.w - 1), ceil(su + b * sc))));
}

int4 box(P p, T t, constant U& u) {
    int2 r, c;
    if (p.type == 21) {
        r = rowsOf(t, -0.52f * p.p.y, 1.9f * p.p.y, u);
        float2 reach = p.p.x + (p.q + 0.48f) * p.p.y;
        c = colsAt(t.su, -reach.x, reach.y, t.sc, u);
        return int4(c.x, r.x, c.y, r.y);
    }
    if (p.type == 18) return int4(p.p); // clear one tile before reuse
    if (p.type == 17) {
        float extent = p.p.w / p.p.z;
        r = rowsOf(t, p.q.y, p.q.y + extent, u);
        c = colsAt(t.su, p.q.x, u.edgeFade > 0 ? -p.q.x : p.q.x + extent, t.sc, u);
        return int4(c.x, r.x, c.y, r.y);
    }
    if (((p.type >> 24) & 3) == 3) {
        // Project the actual shadow ellipse, especially the wide, shallow
        // contact shadows. A square can cover most of the screen up close.
        float2 span = sqrt(p.p.zz * p.p.zz * p.q * p.q + p.p.ww * p.p.ww * p.q.yx * p.q.yx);
        r = rowsOf(t, p.p.y - span.y, p.p.y + span.y, u);
        c = colsAt(t.su, p.p.x - span.x, p.p.x + span.x, t.sc, u);
        return int4(c.x, r.x, c.y, r.y);
    }
    if (p.type == 16 || p.type == 19 || p.type == 20 || ((p.type >> 24) & 3) == 2) {
        float radius = p.type == 16 ? max(p.p.z, 0.8f / t.sc) * 3.8f : max(p.p.z, p.p.w);
        r = rowsOf(t, p.p.y - radius, p.p.y + radius, u);
        c = colsAt(t.su, p.p.x - radius, p.p.x + radius, t.sc, u);
        return int4(c.x, r.x, c.y, r.y);
    }
    switch (p.type) {
    case 1: case 3: r = rowsOf(t, t.base - (t.height - t.base) * 0.09f, t.height, u); c = colsAt(t.su, -t.crown * 1.2, t.crown * 1.2, t.sc, u); break; // tiers
    case 2: { float hw = 0.1 + t.height * 0.012; r = rowsOf(t, 0, t.base + 0.4, u); c = colsAt(t.su, -hw, hw, t.sc, u); break; }
    case 4: r = rowsOf(t, 0, t.base + (t.height - t.base) * 0.7, u); c = colsAt(t.su, -t.trunk * 1.75, t.trunk * 1.75, t.sc, u); break;
    case 5: r = rowsOf(t, 0, t.height, u); c = colsAt(t.su, -t.crown * 1.5, t.crown * 1.5, t.sc, u); break;
    case 6: r = rowsOf(t, -t.height * 0.22, t.height * 1.18, u); c = colsAt(t.su, -t.crown * 1.3, t.crown * 1.3, t.sc, u); break;
    case 13: case 14: case 15: r = rowsOf(t, 0, t.height * 1.1, u); c = colsAt(t.su, -t.crown * 1.25, t.crown * 1.25, t.sc, u); break;
    case 7: r = rowsOf(t, p.p.y - p.p.w * 0.7, p.p.y + p.p.w * 1.35, u); c = colsAt(t.su, p.p.x - p.p.z * 1.2, p.p.x + p.p.z * 1.2, t.sc, u); break;
    default: { float rmax = max(max(p.q.x, p.q.y), 0.5f / t.sc);
        r = rowsOf(t, min(p.p.y, p.p.w) - rmax, max(p.p.y, p.p.w) + rmax, u);
        c = colsAt(t.su, min(p.p.x, p.p.z) - rmax, max(p.p.x, p.p.z) + rmax, t.sc, u); }
    }
    return int4(c.x, r.x, c.y, r.y);
}

vertex VOut thingV(uint vid [[vertex_id]], uint iid [[instance_id]], constant P* prims [[buffer(0)]],
                   constant T* things [[buffer(1)]], constant U& u [[buffer(2)]]) {
    P p = prims[iid];
    int4 b = box(p, things[p.thing], u);
    float x = (vid & 1) ? b.z + 1 : b.x, y = (vid & 2) ? b.w + 1 : b.y;
    if (p.type == 1) { // a fir narrows to its tip: hug the cone, a pixel and a half to spare
        T t = things[p.thing];
        float fr = clamp(((t.sb - y) / t.sc - t.base) / (t.height - t.base), 0.0f, 1.0f);
        x = t.su + ((vid & 1) ? 1 : -1) * (t.crown * 1.2 * (1 - fr) * t.sc + 1.5);
    }
    if (b.x > b.z || b.y > b.w) { x = -10; y = -10; }
    VOut o; o.pos = float4(x / u.w * 2 - 1, 1 - y / u.h * 2, 0, 1); o.prim = iid;
    return o;
}

FOut put(float3 col, bool glow, T t, constant U& u) {
    // Bake local pigment only. Lighting and fog follow the moving camera.
    float3 lit = glow ? col : col * u.light.rgb;
    float k = glow ? t.fz * 0.5f : t.fz;
    if (u.edgeFade > 0 && u.baking == 0) {
        float3 bounce = float3(0.60f, 0.76f, 1.0f);
        if (!glow) {
            float luma = dot(col, lumW);
            lit = col * mix(u.light.rgb, bounce, u.stars ? 0.085f : 0.38f * sm(189, 42, luma));
            if (!u.stars) lit += float3(0, 3, 7) * sm(130, 25, luma);
        }
        k = glow ? t.fz * 0.2f : t.fz * (0.53f + 0.52f * sm(7, 56, t.z));
    }
    FOut o; o.c = float4((lit + (u.fogc.rgb - lit) * k) * t.alpha, t.alpha); o.near = t.z;
    return o;
}

// Ink belongs to each object's own coordinates, not to the screen. Each
// material gets its own family of strokes; no image-wide outline filter is
// applied to these objects in the final line pass.
float inkLine(float phase, float width) {
    float distanceFromStroke = abs(fract(phase) - 0.5f);
    float aa = max(0.004f, fwidth(phase) * 0.38f);
    return 1.0f - smoothstep(width, width + aa, distanceFromStroke);
}

FOut materialPaint(float3 color, bool glow, T t, constant U& u, float2 local, P p) {
    FOut output = put(color, glow, t, u);
    if (u.woodblock != 2 && u.woodblock != 3) return output;
    if (u.edgeFade > 0 && u.woodblock == 3 && p.type != 7 && p.type != 12) return output;

    float idOffset = float(uint(t.id) % 977u) * 0.071f;
    float3 page = u.stars ? float3(15, 16, 19) : float3(235, 231, 220);
    float3 inkColor = u.stars ? float3(169, 171, 166) : float3(25, 26, 25);
    float brightness = dot(color, lumW);
    bool snowCap = !glow && brightness > 170.0f && (p.type == 1 || p.type == 3 || p.type == 6 || p.type == 7 || p.type == 8 || p.type == 12);
    if (snowCap && u.woodblock == 3) {
        float winter = 1.0f - smoothstep(-2.0f, 7.0f, u.weather.w);
        float3 bareMaterial = (p.type == 1 || p.type == 3 || p.type == 7) ? fir : (p.type == 6 ? stone : bark);
        output = put(mix(bareMaterial, color, winter), glow, t, u);
    }
    float2 pt = local;
    float mark = 0.0f, base = 0.0f;
    float scaleFade = smoothstep(1.0f, 3.5f, t.sc); // subpixel marks fade, not flicker

    if (glow) {
        base = u.stars ? 0.75f : 0.40f;
    } else if (snowCap) {
        // Snow has isolated, nearly horizontal graphite touches.
        float phase = pt.y * 8.0f + 0.35f * noise(pt.x * 1.8f + idOffset, pt.y * 1.5f, 80);
        float broken = smoothstep(0.60f, 0.76f, noise(pt.x * 3.0f + idOffset, pt.y * 2.0f, 81));
        mark = inkLine(phase, 0.035f) * broken * 0.22f * scaleFade;
        base = 0.015f;
    } else if (p.type == 1 || p.type == 3 || p.type == 7) {
        // Needles are short downward strokes in clustered fans, following
        // each tree's local axes rather than an image-wide crosshatch.
        float side = pt.x < 0 ? -1.0f : 1.0f;
        float2 cell = pt * (p.type == 7 ? 6.0f : 4.5f);
        int gx = int(floor(cell.x)), gy = int(floor(cell.y));
        float2 within = fract(cell) - 0.5f;
        float variation = H(t.id, gx, gy + 820);
        float slant = side * (0.28f + 0.34f * H(t.id, gx, gy + 821));
        float lineDistance = abs(within.y + slant * within.x - (variation - 0.5f) * 0.35f);
        float aa = max(0.02f, fwidth(lineDistance) * 0.55f);
        float needle = (1.0f - smoothstep(0.035f, 0.035f + aa, lineDistance))
                     * (1.0f - smoothstep(0.27f, 0.44f, abs(within.x)));
        mark = needle * (variation > 0.15f ? 0.62f : 0.0f) * scaleFade;
        base = 0.16f + 0.20f * noise(pt.x * 0.65f + idOffset, pt.y * 0.8f, 84);
    } else if (p.type == 13) {
        float grain = inkLine(pt.y * 10.0f + noise(pt.x * 2.0f + idOffset, pt.y * 2.0f, 85), 0.06f);
        mark = grain * 0.45f * scaleFade; base = 0.20f;
    } else if (p.type == 14 || p.type == 15) {
        base = 0.25f;
    } else if (p.type == 2 || p.type == 4 || (p.type >= 8 && p.type <= 12)) {
        // Bark lines run along each trunk or branch. Branch coordinates are
        // projected onto the actual segment so the grain follows its angle.
        float along = pt.y, across = pt.x;
        if (p.type >= 8) {
            float2 a = p.p.xy, ab = p.p.zw - a;
            float len = max(length(ab), 0.0001f);
            float2 dir = ab / len, rel = pt - a;
            along = dot(rel, dir);
            across = dot(rel, float2(-dir.y, dir.x));
        }
        if (p.type == 9) {
            // Birch gets short horizontal lenticel dashes on pale bark.
            float phase = along * 3.1f + idOffset * 0.15f;
            float dash = inkLine(phase, 0.075f);
            float keep = H(t.id, int(floor(phase)), int(floor(across * 5.0f)) + 890);
            mark = dash * (keep > 0.42f ? 0.70f : 0.0f) * scaleFade;
            base = 0.04f;
        } else {
            float warp = 0.70f * noise(along * 0.35f + idOffset, across * 1.5f, 85);
            float grain = inkLine(across * 7.0f + warp + idOffset, 0.055f);
            float breaks = smoothstep(0.30f, 0.55f, noise(along * 1.3f + idOffset, across * 3.0f, 86));
            mark = grain * breaks * 0.60f * scaleFade;
            base = 0.16f;
        }
    } else if (p.type == 6) {
        // Stone: fewer, oblique strata instead of bark or needle marks.
        float phase = pt.y * 5.0f + pt.x * 1.8f + idOffset;
        float breaks = smoothstep(0.28f, 0.55f, noise(pt.x * 2.2f + idOffset, pt.y * 2.0f, 87));
        mark = inkLine(phase, 0.06f) * breaks * 0.50f * scaleFade;
        base = 0.09f + 0.08f * noise(pt.x + idOffset, pt.y, 88);
    } else {
        // Grass is rendered as the individual blades from its geometry.
        base = 0.50f;
    }
    if (u.woodblock == 3) {
        // Keep the lit material colour and shade it with the object's own ink.
        // Light sources keep their original colour and brightness.
        if (!glow) output.c.rgb *= 1.0f - mark * (u.edgeFade > 0 ? 0.25f : (u.stars ? 0.45f : 0.72f));
        return output;
    }
    float amount = clamp(base + mark, 0.0f, 0.92f);
    float3 drawn = mix(page, inkColor, amount);
    drawn = mix(drawn, page, t.fz * 0.65f);
    output.c = float4(drawn * t.alpha, t.alpha);
    return output;
}

// Grow an evergreen crown as overlapping, irregular boughs. Coordinates and
// variation are local to this tree, so they stay attached while we move.
// Each band has rounded, drooping lobes rather than a flat lower edge.
float2 evergreenBoughs(float dx, float hm, T t, bool giant) {
    float length = max(0.1f, t.height - t.base);
    float n = float((giant ? 9 : 8) + int(uint(t.id) % 4u));
    float layerPosition = (hm - t.base) / length * n;
    int nearest = int(floor(layerPosition));
    float best = -1.0f, topness = 0.0f;
    for (int j = -1; j <= 1; ++j) {
        int band = nearest + j;
        if (band < 0 || band >= int(n)) continue;
        float rand = H(t.id, band, 600);
        float center = (float(band) + 0.55f + (rand - 0.5f) * 0.4f) / n;
        float radius = t.crown * pow(max(0.0f, 1.0f - center), giant ? 0.8f : 1.0f)
                     * (0.85f + 0.23f * H(t.id, band, 601));
        float x = dx / max(radius, 0.01f), ax = abs(x);
        if (ax >= 1.08f) continue;
        float height = length / n * (1.10f + 0.24f * H(t.id, band, 602));
        float droop = (giant ? 0.30f : 0.18f) * ax * ax;
        float y = (hm - (t.base + center * length)) / height + droop;
        // Broader inward clusters and several smaller hanging tips per bough.
        float roundness = sqrt(max(0.0f, 1.0f - min(1.0f, ax * ax)));
        float lobes = 0.5f + 0.5f * cos(x * (giant ? 12.0f : 10.0f) + rand * 6.28f);
        float top = 0.28f + 0.23f * roundness;
        float bottom = -0.16f - 0.24f * roundness - 0.16f * lobes * (0.35f + 0.65f * ax);
        if (y < bottom || y > top) continue;
        float volume = clamp((y - bottom) / max(0.01f, top - bottom), 0.0f, 1.0f);
        float quality = 1.0f - abs(volume - 0.48f) + rand * 0.04f;
        if (quality > best) { best = quality; topness = volume; }
    }
    return float2(best, topness);
}

// Furrows in the lower trunk flow into the buttresses. Keep the grain in
// metres, fading it out on thin twigs and trees too far away to resolve it.
float3 trunkColour(float x, float r, float h, int id) {
    float3 col = bark * (.85f - .35f * x);
    float amount = sm(.054f, .17f, r);
    if (amount <= 0) return col;
    float side = asin(clamp(x, -1.0f, 1.0f)) * r + float(id % 79);
    float furrow = noise(side * 9, h * 1.2f, 557);
    float fibre = noise(side * 49 + .79f * furrow, h * 3.6f, 558);
    float flecks = noise(side * 106, h * 14, 559);
    float grooves = sm(.32f, .08f, .56f * furrow + .44f * fibre);
    float3 colour = col * (.58f + .40f * furrow + .37f * fibre + .17f * flecks - .24f * grooves);
    return mix(col, colour, amount);
}

float3 redwoodColour(float x, float r, float h, int id) {
    float angle = asin(clamp(x,-1.0f,1.0f));
    float sx = angle*r + float(id%97);
    float folds = noise(sx*3.0f,h*.68f,228);
    float bend = sx + 0.076f*(folds-.5f) + 0.022f*noise(sx*11,h*1.86f,229);
    float root = noise(bend*6.0f,h*.42f,230);
    float flakes = noise(bend*21,h*1.61f,231);
    float fibre = noise(bend*68,h*4.54f,232);
    float rim = noise(bend*129,h*13,233);
    float3 barkHue = mix(float3(44,28,29),float3(146,83,51),saturate(root*.64f+flakes*.66f-0.115f));
    float split = sm(.24f,.065f, flakes*.58f + root*.42f);
    float lobe = saturate(0.22f + .62f*sqrt(1-x*x) - .39f*x);
    float glint = sm(.57f,.91f,fibre+.24f*(flakes-.50f))*lobe;
    float3 col = barkHue*(.43f+.62f*lobe) * (0.57f+.58f*fibre+.21f*rim) * (1-0.69f*split);
    col += float3(37,27,16)*glint + float3(5,10,18)*(1-lobe);
    col *= 0.67f + .33f*sm(0,1.85f,h);
    return col;
}

float3 birchColour(float across, float r, float h, int id) {
    float cx = asin(across) * r + float(id%37);
    float cy = h + .024f*noise(cx*7,h*7,401)+.011f*noise(cx*38,h*21,402);
    float slit = noise(cx*6.4f,cy*33.0f,403);
    float scab = noise(cx*6.0f,cy*10.4f,404);
    float speck = noise(cx*28.0f,cy*65.0f,405);
    float seam = sm(.65f,.85f,0.52f*slit+.40f*scab+.16f*speck);
    float knots = sm(.61f,.8f,scab)*sm(.50f,.66f,slit);
    float lit = saturate(.36f + .53f*sqrt(1.0f-across*across) - .33f*across);
    float3 white = mix(float3(84,95,108),float3(238,229,212),lit);
    float pores = noise(cx*19,cy*125,406);
    float3 colour = mix(white*(0.92f+0.1f*slit+0.06f*pores), float3(39,30,26),saturate(seam+knots));
    colour *= .59f+.41f*sm(0,1.25f,h+.25f*speck);
    return colour;
}

#define put(col, glow, thing, uniforms) materialPaint(col, glow, thing, uniforms, float2(dx, hm), p)
FOut paintThing(VOut in, constant P* prims, constant T* things, constant U& u) {
    P p = prims[in.prim];
    T t = things[p.thing];
    int x = int(in.pos.x);
    float dx = (in.pos.x - t.su) / t.sc, hm = (t.sb - in.pos.y) / t.sc; // metres across and up from the thing's foot
    int id = t.id;
    if (p.type == 16) {
        // SIZZLE dims the whole bulb, then briefly lifts just its glow.
        float radius = max(p.p.z, 0.8f / t.sc);
        float d = length(float2(dx, hm) - p.p.xy) / radius;
        if (d > 3.8f) discard_fragment();
        float core = 1.0f - smoothstep(0.36f, 0.83f, d);
        float3 col = mix(bulbs[int(p.q.x)], float3(255, 250, 215), 0.94f * (1.0f - smoothstep(0.05f, 0.59f, d)));
        col *= 0.97f + 0.04f * sin(u.t * 0.85f + p.p.w);
        FOut o = put(col, true, t, u);
        float halo = (u.stars ? 0.58f : 0.43f) + max(0.0f,p.q.y);
        o.c *= u.lamplight * t.decoration * (1.0f+min(0.0f,p.q.y)) * mix(halo * exp(-0.25f * d * d), 1.0f, core);
        return o;
    }

    if (p.type == 22) {
        float2 axis = p.p.zw - p.p.xy;
        float len = max(length(axis),0.0001f), r = p.q.x;
        float2 dir = axis/len;
        float2 pos = float2(dx,hm)-p.p.xy;
        float along = dot(pos,dir);
        float across = dot(pos,float2(-dir.y,dir.x));
        float v = saturate(along/len);
        float2 offset = pos - axis*v;
        float d = length(offset) / r;
        if (d > 1.0f) discard_fragment();
        int bits = int(-p.q.y);
        float lum = float(bits&255)/255.0f, pack = float((bits>>8)&255)/255.0f;
        float variation = float((bits>>16)&255);
        float side = across > 0 ? 1.0f : -1.0f;
        float q = along / r - abs(across / r) * (0.40f + 0.40f*v);
        float size = r*t.sc;
        float fine = sm(1.5f,6.0f,size);
        float spray = noise(q*3.8f + variation, 3*side, 117);
        float ph = q*(7.3f+3.8f*fract(variation*.611f)) + 0.95f*spray + 0.19f*side + 0.18f*variation + 0.60f*noise(dx*30,hm*31,127);
        float tuft = noise(q*14.6f, across*6.9f+variation,135);
        float pin = fine * (1 - sm(0.06f,0.43f,abs(fract(ph+0.39f*tuft)-0.5f)));
        float texture = noise(dx*33+variation,hm*27,118);
        float padding = 0.79f + fine * (0.44f*(spray-0.5f) + 0.31f*(pin-0.52f) + 0.15f*(texture-0.5f));
        float taper = max(0.12f, 1.0f - 0.94f*pow(v,1.84f));
        float radius = taper * padding + (.075f*(tuft-.5f)+.051f*(texture-.5f))*fine;
        float breeze = noise(dx*5.2f+variation,hm*4.3f,119);
        // Snow sits in soft clusters across the upper side of each spray.
        float high = offset.y / r + 0.39f*(breeze-0.5f);
        float row = noise(dx*8.1f,hm*6.5f+variation,124);
        float lump = (0.62f + 0.32f*row + 0.23f*breeze + 0.12f*texture) * sqrt(max(0.0f,1.0f-v*v));
        float edge = (0.91f - pack*1.2f + 0.39f*v) * taper + 0.20f*(texture-0.45f);
        float powder = sm(0.33f,0.61f,pack) * sm(edge-0.13f,edge+0.08f,high+0.6f*(row-0.5f)) * sm(-0.82f,-0.14f,along/r);
        radius = mix(radius,lump,powder);
        float cov = saturate(0.5f + (radius-d) * size) * saturate(size*2.0f);
        if (cov < 0.012f) discard_fragment();
        float tone = lum*0.75f + high*0.19f + v*0.25f + (breeze-0.51f)*0.35f + fine*(texture-0.50f)*0.30f + (pin-0.25f)*0.22f;
        float3 leaves = mix(float3(8,25,28),float3(52,96,73),saturate(tone));
        leaves += float3(59,55,35)*sm(0.78f,1.25f,tone);
        leaves *= 0.76f + 0.24f * sm(0.1f,0.9f,v);
        float lit = saturate(0.18f + lum*0.61f + 0.58f*high + 0.12f*row + 0.10f*(texture-0.45f) - 0.31f*v);
        float3 white = mix(float3(87,117,152),float3(252,252,254),sm(0.03f,0.95f,lit));
        white *= .96f + 0.084f*tuft;
        leaves *= .9f+0.22f*tuft;
        white *= 0.75f + 0.25f*sm(edge-0.02f,edge+0.22f,high);
        FOut o = put(mix(leaves,white,powder),false,t,u);
        o.c *= cov;
        return o;
    }
    if (p.type == 21) {
        // Bend the trunk's bark coordinates out over a fluted root collar.
        // Width, grain and the snow line all follow the same spreading lobes.
        float size = p.p.y, y = hm / size, h = max(0.0f, hm);
        bool giant = t.trunk > 0;
        float radius = p.p.x + p.p.w * h, lateral = dx - h * p.p.z;
        if (giant) {
            radius = t.trunk * (1 - .50f * h / t.height) * (1 + .7f * exp(-h / 1.2f));
            lateral += radius * (.053f * (noise(h*.34f, float(id%149), 227)-.5f)
                               + .03f * (noise(h*3, dx, 226)-.5f));
        }
        float reach = lateral < 0 ? p.q.x : p.q.y;
        float phase = float(id % 151);
        float spread = pow(saturate((1.75f-y)/1.93f), 4.1f);
        float width = radius + size * spread * reach;
        float v = lateral / width;
        if (abs(v) > 1.2f) discard_fragment();
        float flute = noise(v * 3.8f + phase, y * .51f, 549);
        float ridge = noise(v * 7.1f + phase, y * .73f, 551);
        float fold = .72f * flute + .28f * ridge;
        width += size * spread * .56f * (fold - .5f);
        float x = lateral / width;
        float aa = max(.008f, .8f / (t.sc * size));
        // Round off the lateral toes as the snow rises over them.
        float toe = sm(.73f, 1.02f, abs(x)) * sm(.48f, -.08f, y);
        float mask = sm(1.0f + aa, 1.0f - aa, abs(x));
        if (mask <= 0) discard_fragment();

        float across = clamp(x, -1.0f, 1.0f);
        float track = across * radius;
        float grain = noise(track * 43 + phase, h * 5, 553);
        float drift = noise(dx * 5 + phase, y * .7f, 554);
        float rim = noise(dx * 26 + phase, y * 3.1f, 555);
        float seam = -.15f + .08f * x*x + .18f * (drift-.5f) + .042f * (rim-.5f) - .28f * (fold-.5f) + .065f * toe;
        float rise = y - seam;
        mask *= sm(-.02f-aa, .042f+aa, rise);
        if (mask <= 0) discard_fragment();

        float3 wood;
        if (giant) wood = redwoodColour(across, radius, h, id);
        else if (t.species == 3) wood = birchColour(across, radius, h, id);
        else wood = trunkColour(across, radius, h, id);
        float flare = sm(1.72f, -.14f, y);
        wood *= 1.0f + flare * (.89f * (fold-.5f) + .25f * (grain-.5f) - .18f);
        wood *= .50f + .50f * sm(.0f, .29f, rise);
        // Drifts gather in the grooves. The last few centimetres disappear
        // under broken snow, leaving the raised grain visible between them.
        float cap = .025f + .17f * sm(.60f, .17f, fold) + .04f * (rim-.5f) + .10f * toe;
        float3 powder = mix(float3(120,145,177), snow, .30f + .44f * drift + .18f * grain);
        float3 col = mix(wood, powder, sm(cap+.05f, cap-.035f, rise));
        FOut o = put(col, false, t, u);
        o.c *= mask * sm(1.86f, .46f, y) * t.decoration;
        return o;
    }
    if (p.type == 20) { // soft expanding breath and wood smoke
        float2 q = (float2(dx, hm) - p.p.xy) / p.p.zw;
        float d = dot(q, q);
        if (d >= 1) discard_fragment();
        float grey = u.stars ? 136 : 170;
        float3 vapour = mix(float3(242, 248, 255), float3(grey, grey + 4, grey + 9), p.q.y);
        FOut o = put(vapour, true, t, u);
        o.c *= p.q.x * (1 - d) * (1 - d) * t.decoration;
        return o;
    }
    // Christmas.swift packs the stroke or oval tag above the 24-bit colour.
    if (p.type == 19) {
        float d = length((float2(dx, hm) - p.p.xy) / p.p.zw);
        if (d >= 1) discard_fragment();
        float power = p.q.x * (0.92f + 0.08f * sin(u.t * 6.7f + t.tint * 6.28f));
        FOut light = put(float3(255, 137, 48), true, t, u);
        light.c *= power * (1 - smoothstep(0.0f, 1.0f, d)) * t.decoration;
        return light;
    }
    int shape = (p.type >> 24) & 3;
    if (shape != 0) {
        float2 delta = float2(dx, hm) - p.p.xy;
        float radius, dist;
        if (shape >= 2) {
            float2 local = float2(dot(delta, p.q), dot(delta, float2(-p.q.y, p.q.x))) / p.p.zw;
            radius = min(p.p.z, p.p.w);
            dist = length(local) * radius;
        } else {
            float2 ab = p.p.zw - p.p.xy;
            float v = saturate(dot(delta, ab) / max(1e-9f, dot(ab, ab)));
            radius = mix(p.q.x, p.q.y, v);
            dist = length(delta - v * ab);
        }
        if (shape == 3) {
            float density = 1.0f - smoothstep(0.0f, 1.0f, dist / radius);
            if (density <= 0) discard_fragment();
            FOut o = put(float3(53, 58, 74), false, t, u);
            o.c *= density * 0.42f * t.decoration;
            return o;
        }

        // No strokes or fur fibres can reach outside this fringe.
        if (dist > radius + .5f / t.sc + (t.p1 == 1 ? .032f : 0.0f)) discard_fragment();
        float3 col = float3((p.type >> 16) & 255, (p.type >> 8) & 255, p.type & 255);
        float2 v = delta;
        if (shape == 1) {
            float2 span = p.p.zw - p.p.xy;
            v -= span*saturate(dot(v,span)/max(1.e-10f,dot(span,span)));
        }
        float2 n2 = v / max(length(v), .0001f) * saturate(dist / max(radius,.0001f));
        float nz = sqrt(max(0.0f,1.0f-dot(n2,n2)));
        float lit = saturate(dot(float3(n2,nz),float3(-.44f,.67f,.59f)));
        float amount = sm(.014f,.055f,radius);
        float ht = saturate(hm/max(.65f, t.height));
        if (t.p1 == 1 && (p.type & 0x08000000) == 0) {
            float density = 1.0f / clamp(t.height,.33f,1.6f);
            float2 st = float2(dx-0.86f*p.p.x,hm-0.86f*p.p.y)*density;
            float pixels = t.sc / density;
            float fineHair = sm(54.0f,196.0f,pixels);
            // Fibres follow the slope of each patch and break up the silhouette.
            float bend = noise(st.x*6.2f,st.y*8.6f,id%113);
            float w = st.x - st.y*(.18f+.32f*bend) + .025f*bend;
            float under = noise(w*18,st.y*11,520);
            float locks = noise(w*75 +0.94f*under,st.y*23,521);
            float strand = noise(w*217+2.4f*under,st.y*59,522);
            float clump = 0.42f*under+.30f*locks+.28f*mix(.5f,strand,fineHair);
            float coat = sm(.016f,.062f,radius*density);
            float fringe = (.017f*(locks-.5f) + .013f*(strand-.5f)*fineHair + .019f*(under-.5f))/density;
            dist += coat*fringe*(0.85f+0.15f*fineHair);
            float rim = sm(.20f,.97f,n2.y-.22f*n2.x) * sm(.27f,.88f,ht);
            float3 warm = mix(float3(.71f,.75f,.79f),float3(1.23f,1.16f,1.10f),saturate(.18f+.49f*ht+.32f*lit));
            float3 shade = col * warm * (0.82f+0.12f*nz+0.12f*lit);
            shade *= 1.0f+(.49f+.21f*fineHair)*(clump-.5f) + 0.12f*(bend-.5f);
            shade += float3(53,45,32)*(rim*.45f+sm(.63f,.85f,clump)*.29f);
            shade *= 0.87f+.13f*sm(.12f,.72f,ht);
            col=mix(col,shade,coat);
            col += float3(12,10,8)*sm(.78f,1.0f,lit)*sm(.10f,.01f,radius);
        } else if (t.p1 == 2) {
            float stripes = noise(dx*64+hm*.65f, hm*6.5f+dx*5,533);
            float grain = noise(dx*117+stripes,hm*37,534);
            col *= (.66f+.40f*lit+.16f*nz)*(.64f+.53f*stripes+.19f*grain);
        } else {
            col *= mix(1.0f, .64f+.35f*lit+.21f*nz, amount+.20f*(1-amount));
            if (col.r > 75 && col.r > col.b*1.3f) {
                col += float3(18,14,10)*sm(.82f,.98f,lit);
            }
        }
        float opacity = saturate(0.5f + t.sc * (radius - dist)) * min(1.0f, 2 * radius * t.sc);
        if (opacity <= 0) discard_fragment();
        // Reflected light from the garlands keeps faces legible at night.
        bool ember = (p.type & 0x04000000) != 0;
        if (u.stars && !ember) col *= float3(2.1f, 1.75f, 1.43f);
        FOut o = put(col, ember, t, u);
        o.c *= opacity * t.decoration;
        return o;
    }
    switch (p.type) {
    case 1: { // fir: irregular overlapping boughs, built up from soft clusters
        float2 branch = evergreenBoughs(dx, hm, t, false);
        if (branch.x < 0.0f) break;
        float grain = H(id, fl(dx * 4), fl(hm * 4) + 1000);
        if (grain < 0.025f) break;
        if (branch.y > 0.76f && noise(dx * 2.5f + float(id % 37), hm * 2.5f, 9) > 0.54f)
            return put(snow * (0.88f + 0.12f * grain), false, t, u);
        float light = 0.53f + 0.31f * branch.y - 0.10f * dx / max(t.crown, 0.01f) + 0.15f * t.tint;
        return put(fir * (light + 0.16f * (grain - 0.5f)), false, t, u);
    }
    case 2: return put(bark * (1 - 0.4 * dx / (0.1 + t.height * 0.012)), false, t, u); // a fir's short trunk
    case 3: { // redwood: narrower, longer, drooping layered boughs
        float2 branch = evergreenBoughs(dx, hm, t, true);
        if (branch.x < 0.0f) break;
        float grain = H(id, fl(dx * 3), fl(hm * 3) + 1000);
        if (grain < 0.025f) break;
        if (branch.y > 0.82f && noise(dx * 2.0f + float(id % 37), hm * 2.0f, 9) > 0.62f)
            return put(snow * (0.85f + 0.12f * grain), false, t, u);
        float light = 0.54f + 0.27f * branch.y - 0.08f * dx / max(t.crown, 0.01f) + 0.15f * t.tint;
        return put(needle * (light + 0.16f * (grain - 0.5f)), false, t, u);
    }

    case 4: {
        if (u.edgeFade == 0) {
            float h = max(0.0f, hm);
            float r = max(0.5f / t.sc, t.trunk * (1 - 0.5 * h / t.height) * (1 + 0.7 * exp(-h / 1.2)));
            float lx = dx / r;
            if (abs(lx) > 1) break;
            float around = asin(lx);
            float3 col = redBark * (1 - 0.45 * lx) * (0.7 + 0.5 * noise(around * 4 + float(id % 71), h * 0.15, 10));
            col *= 0.9 + 0.2 * H(id, fl(around * 12), fl(h * 3));
            return put(col, false, t, u);
        }
        float h = max(0.0f,hm);
        float r = max(0.5f/t.sc,t.trunk*(1-0.50f*h/t.height)*(1+0.7f*exp(-h/1.2f)));
        float turn = noise(h*.34f, float(id%149),227)-0.5f;
        float x = dx/r + turn*.053f + .03f*(noise(h*3,dx,226)-0.5f);
        if(abs(x)>1.0f) break;
        return put(redwoodColour(x, r, h, id), false, t, u);
    }

    case 5: {
        if (u.edgeFade == 0) {
            float lean = 0.5, bw = 0.035, h = max(0.0f, hm), spread = 1 + lean * h / t.height;
            float x0 = dx / spread;
            if (abs(x0) >= t.crown) break;
            int k = fl(x0 / bw);
            float q = x0 / t.crown, bh = t.height * (0.4 + 0.6 * H(id, k, 20)) * (1 - 0.6 * q * q);
            if (h >= bh) break;
            if (bw * t.sc >= 1.5) { float v = x0 / bw - floor(x0 / bw); if (abs(v - 0.5) * 2 > 1.15 - h / bh) break; }
            return put(dryGrass * (0.6 + 0.5 * h / bh) * (0.85 + 0.3 * H(id, k, 21)), false, t, u);
        }
        float x = dx/t.crown, y = hm/t.height;
        float coverage = 0, tone = 0;
        for(int b=0;b<23;b++) {
            float start = (H(id,b,616) - .5f)*1.1f;
            float slant = H(id,b,617)*1.66f-.83f;
            float rise = (.35f+.63f*H(id,b,618))*(1-.41f*abs(slant));
            float depth = H(id,b,619);
            float v = (y-.1f*depth)/rise;
            if(v<0 || v>1) continue;
            float center = start+slant*v*(.31f+.85f*v) + 0.18f*v;
            float width = (0.038f+0.02f*depth)*(1.0f-v*v);
            float a = saturate(0.48f+(width-abs(x-center))*t.sc*t.crown)*sm(0.0f,.19f,v);
            if(a>coverage) {coverage=a; tone=.19f + .60f*v+.28f*depth;}
        }
        if (coverage<.01f) break;
        FOut o = put(mix(float3(47,40,31),float3(211,173,94),tone),false,t,u);
        o.c *= coverage;
        return o;
    }

    case 6: {
        if (u.edgeFade == 0) {
            float ex = dx / t.crown, ey = hm / t.height;
            float lean = (t.tint - 0.5f) * 0.62f;
            float x = ex + lean * ey;
            float y = ey - 0.14f + lean * ex * 0.52f;
            float lump = noise(x * 2.5f + float(id % 53), y * 2.5f, 12);
            float outline = x * x + y * y * (0.98f + 0.5f * t.tint);
            if (outline > 0.72f + 0.47f * lump) break;
            float base = -0.116f + 0.18f * ex * ex + 0.23f * lean * ex + (noise(ex * 3.7f, float(id % 109), 109) - 0.5f) * 0.15f;
            if (ey < base) break;
            float3 col = stone * (0.55f + 0.47f * ey - 0.25f * ex + 0.24f * (lump - 0.5f));
            col *= 0.85 + 0.3 * H(id, fl(dx * 10), fl(hm * 10) + 3000);
            if (u.weather.w > 5.0f && ey > 0.35f && noise(dx * 3.0f + float(id % 43), hm * 4.0f, 106) > 0.65f) col = mix(col, float3(69, 95, 56), 0.65f);
            if (y + 0.25 * noise(dx * 3 + float(id % 41), hm * 3, 13) > 0.61) col = snow * (0.85 + 0.15 * ey);
            float drift = max(0.0f, (lump - 0.54f) * 0.42f + ex * lean * 0.34f);
            col *= 0.72f + 0.28f * sm(0, 0.18f, ey - base);
            if (u.weather.w < 1 && ey - base < drift) col = snow * (0.76f + 0.18f * lump);
            return put(col, false, t, u);
        }
        float ex = dx / t.crown, ey = hm / t.height;
        float pivot = float(id%197);
        float u0 = ex+0.37f*(t.tint-0.53f)*ey, v = ey-0.075f + 0.38f*(t.tint-0.55f)*ex;
        float2 st = float2(u0+pivot,v);
        float mass = noise(st.x*2.7f,st.y*2.25f,341);
        float fault = noise(st.x*6.8f,st.y*6.0f,342);
        float crumb = noise(st.x*18.0f,st.y*23.0f,343);
        float grains = noise(dx*72+pivot,hm*90,344);
        float micro = noise(dx*122,hm*142,345);
        float warp = (mass-0.5f)*0.42f + (fault-0.5f)*.125f + (crumb-0.5f)*.053f;
        float metric = pow(abs(u0),2.34f) + pow(abs(v*1.15f),2.95f);
        float brow = 0.62f - 0.20f*u0*u0 + 0.21f*(noise(6*st.x,0,364)-0.5f) + 0.052f*(crumb-.5f);
        float top = sm(brow-0.03f,brow+0.02f,v);
        float form = 0.89f + warp*(1.0f-0.48f*top) + .03f*(grains-.5f) - metric;
        float base = -.073f + .17f*ex*ex + .16f*(t.tint-0.5f)*ex + 0.083f*(fault-.5f) + .043f*(crumb-.5f);
        float bottom = ey-base;
        if (form < 0 || bottom < 0) break;
        float dh = sqrt(max(0.0f,form));
        float plate = 0.48f*mass + 0.32f*fault+0.16f*crumb+0.04f*grains;
        float dark = sm(.17f,.05f,abs(sin(6.8f*plate + 1.2f*v + pivot)));
        float3 n = normalize(float3(1.3f*u0, 1.7f*v, dh+0.14f)
                        +float3(0.69f*(fault-.5f)+0.32f*(crumb-.5f), .43f*(mass-.5f)+.35f*(grains-.5f),0));
        float lit = saturate(dot(n,normalize(float3(-.65f,.82f,.33f))));
        float mixStone = saturate(.49f+0.93f*(mass-.5f)+0.6f*(fault-.45f));
        float3 face = mix(float3(35,46,59),float3(118,108,101),mixStone);
        face *= (0.48f + 0.93f*lit + 0.21f*dh) * (.76f+.22f*crumb+.22f*grains+.15f*micro-0.25f*dark);
        face += float3(17,20,21)*sm(0.51f,0.67f,plate)*lit;
        float snowLine = max(saturate(0.5f + (v-brow)*24),0.25f*sm(.69f,.93f,n.y+0.18f*(fault-.5f)) * sm(.19f,.45f,ey));
        float wrap = 0.085f + 0.21f*(mass-.5f) + 0.06f*(crumb-.5f) + 0.11f*ex*ex;
        float3 cap = mix(float3(121,151,185),float3(248,250,254),saturate(0.25f+0.55f*lit+0.50f*(v-brow)+0.15f*mass));
        cap *= .98f + .037f*grains;
        face *= (.69f+.31f*sm(0,.106f,brow-v))*(.38f+.62f*sm(0,.24f,bottom));
        float3 col = mix(face,cap,snowLine);
        float3 toe = mix(float3(145,167,184),float3(222,231,241),sm(0.02f,0.92f,lit+0.13f*grains));
        col = mix(col,toe,sm(wrap+0.03f,wrap-.02f,bottom)*sm(0.0f,.09f,wrap));
        FOut o=put(col,false,t,u);
        o.c*=sm(0,.045f,bottom) * sm(0,.023f,form);
        return o;
    }
    case 7: { // a pad of pine needles: a ragged ellipse, snow on top
        int k = as_type<int>(p.q.x); // the pad's id, as raw bits: too big for a float
        float dy = hm - p.p.y, ey = dy > 0 ? dy / (p.p.w * 1.35) : -dy / (p.p.w * 0.7);
        float px = dx - p.p.x, ex = px / p.p.z;
        if (ex * ex + ey * ey > 1.12 || ex * ex + ey * ey > 0.82 + 0.3 * noise(px * 3 + float(k % 97), dy * 3, 14)) break;
        if (dy > 0 && ey + 0.3 * noise(px * 2.5 + float(k % 89), dy * 2.5, 15) > 0.62) return put(snow * (0.9 + 0.1 * ey), false, t, u);
        float under = dy > 0 ? 1.0 : 0.65;
        return put(fir * ((0.55 + 0.35 * (1 - ex * ex)) * under - 0.15 * ex + 0.15 * t.tint), false, t, u);
    }
    case 13: { // a fallen log, with a broken irregular silhouette
        float ex = dx / t.crown, ey = hm / t.height;
        float endRound = smoothstep(0.75f, 1.0f, abs(ex));
        float top = 0.72f - 0.26f * endRound + 0.10f * noise(dx * 7.0f + id, 0, 101);
        float floorY = 0.055f + 0.14f * endRound + 0.19f * noise(ex * 3.1f, float(id % 127), 110);
        if (abs(ex) > 1.0f || ey < floorY || ey > top) break;
        float barkScale = noise(dx*8.0f+float(id%149),hm*66.0f,568);
        float3 col = u.edgeFade == 0 ? bark * (0.8f + 0.3f * ey) : bark * (.43f + .56f * ey + .6f*barkScale +.15f*noise(dx*24,hm*99,573));
        if (u.weather.w < 1) {
            if (ey > top - 0.23f * noise(ex * 3, float(id % 71), 111)) col = snow * 0.95f;
        } else if (ey > 0.47f && noise(dx * 3.0f + id, ey * 8.0f, 102) > 0.46f) col = float3(75, 99, 58);
        return put(col, false, t, u);
    }
    case 14: { // mushroom: pale stem and a warm cap
        float ex = abs(dx) / t.crown, ey = hm / t.height;
        if (t.species > 0) {
            float x = dx / t.crown - (t.tint - 0.5f) * ey * 0.32f;
            float a = abs(x);
            bool gold = t.species == 3;
            float wave = 0.052f * sin(10 * x + float(id % 11));
            float lip = gold ? 0.59f + 0.19f * a + wave : 0.52f + 0.06f * (1 - x * x);
            float stem = t.species == 2 ? 0.30f + 0.11f * sin(ey * 6) : 0.15f + 0.14f * exp(-ey * 9);
            if (gold) stem += 0.57f * ey * ey;
            if (ey < lip && a < stem)
                return put((gold ? float3(241, 157, 43) : float3(246, 228, 187)) * (0.97f - 0.24f * x / stem - 0.17f * ey), false, t, u);
            if (t.species == 1 && abs(ey - 0.402f + 0.14f * a) < 0.043f && a < 0.38f) return put(float3(252, 234, 191), false, t, u);
            float cap = (ey - lip) / (gold ? 0.19f : 0.45f);
            if (a >= 1 || cap < -0.09f || (!gold && x*x + cap*cap > 1) || cap > 1) break;
            float3 pigment = gold ? float3(255, 177, 39) : t.species == 2 ? float3(144, 69, 32) : float3(225, 39, 24);
            if (cap < 0.045f) pigment = gold ? float3(222, 118, 18) : float3(252, 211, 156);
            if (t.species == 1 && cap > 0.09f) {
                // Cream flecks in staggered rows which follow the cap.
                float2 cell = float2(x * 2.7f + float(id % 17), cap * 2.75f + 0.47f * x * x);
                cell.x += 0.5f * floor(cell.y);
                int2 k = int2(floor(cell));
                float2 spot = fract(cell) - 0.34f - 0.32f * float2(H(k.x,k.y,536), H(k.x,k.y,537));
                if (length(spot) < 0.16f + 0.16f * H(k.x,k.y,538)) pigment = float3(255, 244, 214);
            }
            if (u.edgeFade == 0) return put(pigment * (0.84f + 0.21f * cap - 0.15f * x), false, t, u);
            float bend = sqrt(saturate(1.0f-x*x-cap*cap));
            pigment *= (.48f + .36f*cap - .26f*x + .42f*bend);
            pigment += float3(39,31,20)*sm(.70f,.96f,cap*.65f-x*.59f+bend*.46f);
            return put(pigment * (.90f+.16f*noise(dx*100,hm*100,590)),false,t,u);
        }
        if (ey < 0.58f && ex < 0.20f) return put(float3(204, 193, 165), false, t, u);
        float cap = (ey - 0.58f) / 0.42f;
        if (cap >= 0 && cap <= 1 && ex * ex + cap * cap < 1.0f) return put(float3(156, 72, 48) * (0.8f + 0.2f * cap), false, t, u);
        break;
    }
    case 15: { // spreading fern fronds
        float ex = dx / t.crown, ey = hm / t.height;
        if (ey < 0 || ey > 1 || abs(ex) > 1.0f - 0.72f * ey) break;
        float stem = abs(ex) - (1.0f - ey) * 0.65f;
        float leaf = abs(fract((ey + abs(ex) * 0.40f) * 8.0f) - 0.5f);
        if (abs(stem) > 0.23f && abs(ex) > 0.06f && leaf > 0.19f) break;
        return put(float3(54, 100, 55) * (0.8f + 0.3f * ey), false, t, u);
    }
    default: { // a capsule of wood (or leaf): 8 bark, 9 birch, 12 twig
        int kind = p.type - 8;
        if (p.p.y == 0 && hm < 0) break; // bury the rounded bottom of the first trunk segment
        float2 pt = float2(dx, hm), a = p.p.xy, ab = p.p.zw - a;
        float len2 = max(1e-9f, dot(ab, ab)), flat = abs(ab.x) / sqrt(len2);
        float v = clamp(dot(pt - a, ab) / len2, 0.0f, 1.0f);
        float2 off = pt - (a + ab * v);
        float real = p.q.x + (p.q.y - p.q.x) * v, r = max(real, 0.5f / t.sc);
        if (length(off) >= r) break;
        float shade = 0.85 - 0.35 * off.x / r;
        if ((kind < 2 || kind == 4) && flat > 0.6 && real * t.sc > 0.6 && off.y > r * 0.2) return put(snow * 0.92, false, t, u); // snow along the top
        switch (kind) {
        case 1: {
            if (u.edgeFade == 0) return put(H(id, fl(pt.y * 4), fl(off.x / r * 1.5 + 2)) > 0.8 ? float3(44, 40, 38) : birchBark * shade, false, t, u);
            float across = clamp(off.x / r,-1.0f,1.0f);
            return put(birchColour(across, r, pt.y, id), false, t, u);
        }
        case 4: return put(twig * shade, false, t, u);
        default:
            if (u.edgeFade > 0 && kind == 0 && t.trunk == 0 && r * t.sc > 3)
                return put(trunkColour(off.x / r, r, pt.y, id), false, t, u);
            return put(bark * shade, false, t, u);
        }
    }
    }
    discard_fragment();
    return FOut();
}

#undef put

fragment float4 bakeF(VOut in [[stage_in]], constant P* prims [[buffer(0)]],
                      constant T* things [[buffer(1)]], constant U& u [[buffer(2)]]) {
    P p = prims[in.prim];
    if (p.type == 18) return float4(0);
    T t = things[p.thing];
    float2 local = in.pos.xy - float2(t.p0, t.p1);
    if (any(local < 1) || any(local >= t.decoration - 1)) discard_fragment();
    float4 color = paintThing(in, prims, things, u).c;
    return float4(color.rgb / 255.0f, color.a);
}

fragment FOut thingF(VOut in [[stage_in]], constant P* prims [[buffer(0)]], constant T* things [[buffer(1)]],
                     constant U& u [[buffer(2)]]) {
    return paintThing(in, prims, things, u);
}

fragment FOut spriteF(VOut in [[stage_in]], constant P* prims [[buffer(0)]], constant T* things [[buffer(1)]],
                      constant U& u [[buffer(2)]], texture2d<float> atlas [[texture(0)]]) {
    P p = prims[in.prim];
    T t = things[p.thing];
    float2 local = float2(in.pos.x - t.su, t.sb - in.pos.y) / t.sc;
    float2 uv = (local - p.q) * p.p.z;
    uv.y = p.p.w - uv.y;
    float2 extent = float2(u.edgeFade > 0 ? -2 * p.q.x * p.p.z : p.p.w, p.p.w);
    if (any(uv < 0.5f) || any(uv > extent - 0.5f)) discard_fragment();
    constexpr sampler linear(coord::pixel, filter::linear, address::clamp_to_edge);
    float4 texel = atlas.sample(linear, p.p.xy + uv);
    if (texel.a < 0.002f) discard_fragment();
    if (u.edgeFade > 0) {
        // The atlas is premultiplied. Apply winter sky bounce and fog
        // without unpremultiplying each filtered sample.
        float3 base = texel.rgb * 255.0f;
        float luma = dot(base, lumW) / texel.a;
        float3 ambient = mix(u.light.rgb, float3(.60f,.76f,1), u.stars ? .085f : .38f * sm(189,42,luma));
        float3 lit = base * ambient;
        if (!u.stars) lit += float3(0,3,7) * (texel.a * sm(130,25,luma));
        float haze = t.fz * (.53f + .52f * sm(7,56,t.z));
        FOut pixel;
        pixel.c = float4(mix(lit, texel.a * u.fogc.rgb, haze), texel.a) * t.alpha;
        pixel.near = t.z;
        return pixel;
    }
    float3 lit = texel.rgb * 255.0f * u.light.rgb;
    FOut o;
    o.c = float4(mix(lit, texel.a * u.fogc.rgb, t.fz), texel.a) * t.alpha;
    o.near = t.z;
    return o;
}

// MARK: The path, as quads far to near: which stretch of path (s, from the walker) covers a pixel

struct PathOut { float4 pos [[position]]; float s [[flat]]; };
vertex PathOut pathV(uint vid [[vertex_id]], constant float4* v [[buffer(0)]], constant U& u [[buffer(2)]]) {
    PathOut o; o.pos = float4(v[vid].x / u.w * 2 - 1, 1 - v[vid].y / u.h * 2, 0, 1); o.s = v[vid].z;
    return o;
}
fragment float pathF(PathOut in [[stage_in]]) { return in.s; }

// MARK: The ground, column by column, marched out from the feet to 3.5 km

float2 bridgeSpace(float2 p, constant U& u) {
    float2 d = p - u.stream.xy, r = u.stream.zw;
    return float2(dot(d, r), dot(d, float2(-r.y, r.x)));
}
float bankDistance(float2 q, constant U& u) {
    float dy = q.y - u.banks.z * (0.11f * q.x + 0.46f * sin(0.57f * q.x));
    float shelf = u.flow != 0 ? (u.banks.y - 1.75f) * sm(1.8f, 4.85f, abs(q.x)) : 0;
    return max(-dy, dy + shelf) - u.banks.y;
}
// Same levels and easings as WinterCrossing.height, including the curved deck.
float winterGround(float2 q, float natural, constant U& u) {
    if (abs(q.x) > 44 || abs(q.y) > 44) return natural;
    if (abs(q.x) <= u.deck.y && abs(q.y) <= u.deck.x) {
        float t = q.y / u.deck.x;
        return mix(natural, u.banks.x + 0.45f + u.deck.z * (1 - t * t), u.banks.w);
    }
    float edge = bankDistance(q, u);
    float bank = u.banks.x + 0.45f * sm(-0.04f, 0.8f, edge);
    if (u.flow != 0) {
        float r = length(q);
        if (r >= 44) return natural;
        if (r <= 17) return mix(natural, bank, u.banks.w);
        float a = r - 17, b = 44 - r, gain = 41.0f / 21.0f;
        float ramp = a < 6 ? gain * a * a / 12 :
                     b < 6 ? r - (gain - 1) * b * b / 12 : gain * (a - 3);
        return mix(natural, bank, u.banks.w * (1 - ramp / r));
    }
    return mix(natural, bank, u.banks.w * sm(22, 13, abs(q.x)) * sm(22, 4, edge));
}

kernel void ground(device float* depth [[buffer(0)]], device float* skyline [[buffer(1)]], constant U& u [[buffer(2)]], constant Bump* B [[buffer(3)]],
                   uint x [[thread_position_in_grid]]) {
    if (int(x) >= u.w) return;
    int w = u.w;
    float2 dir = u.fwd + u.rgt * ((float(x) + 0.5 - u.cx) / u.f);
    float z = 1, zPrev = 1, yPrev = INFINITY;
    int top = u.h;
    float horizon = float(u.h);
    while (z < 3500 && top > 0) {
        float2 p = u.cam + dir * z;
        float2 g = land(p, u, B);
        if (u.edgeFade > 0 && z > 110) {
            float fold = noise(p.x*.013f,p.y*.012f,162);
            float rough = noise(p.x*.048f,p.y*.038f,163);
            float spur = noise(p.x*.127f,p.y*.116f,164);
            float crag = 0.27f*(fold-.50f)+.118f*(rough-.5f)+.036f*(spur-.5f);
            g.x += min(360.0f,g.x)*sm(110.0f,260.0f,z)*crag;
        }
        float stepSize = max(0.04f, z * 0.028f);
        if (u.banks.w > 0 && z < 124) {
            float2 q = bridgeSpace(p, u);
            g.x = winterGround(q, g.x, u);
            if (abs(q.x) < 9 && abs(q.y) < u.deck.x + 0.7f && z < 23) stepSize = min(stepSize, 0.094f);
        }
        float y = u.yh - u.f * (g.x + 14 * g.y * sm(90, 170, z) - u.eyeAlt) / z;
        horizon = min(horizon,y);
        int r0 = max(0, int(ceil(min(y, float(u.h)) - 0.5)));
        if (r0 < top) { // each step that rises above what's drawn so far claims the rows in between
            for (int r = r0; r < top; r++) {
                float k = isfinite(yPrev) && yPrev > y ? clamp((yPrev - r - 0.5f) / (yPrev - y), 0.0f, 1.0f) : 1.0f;
                depth[r * w + x] = zPrev + (z - zPrev) * k;
            }
            top = r0;
        }
        yPrev = y; zPrev = z;
        z += stepSize;
    }
    // Preserve the fractional skyline for the stroke pass. The ordinary
    // forest can reuse this scratch buffer once the ground pass completes.
    skyline[x] = horizon;
    for (int r = 0; r < top; r++) depth[r * w + x] = INFINITY;
}

// MARK: Sky and ground behind the things

// Keep every streak and board in world space. Narrow marks fade with
// distance so the grain and skate tracks stay quiet under a moving camera.
float3 crossingColour(float2 q, float z, float3 ground, constant U& u) {
    float x = abs(q.x), y = abs(q.y);
    if (x > 20 || y > u.deck.x + 3) return ground;
    float fine = sm(19, 4, z);
    if (x <= u.deck.y && y <= u.deck.x) {
        int style = int(u.deck.w);
        float fromEnd = q.y + u.deck.x, inset = u.deck.y - x;
        float3 surface;
        if (style == 1) { // staggered flagstones, worn grout and mottled faces
            float row = fromEnd / 0.37f;
            float col = q.x / 0.59f + 0.5f * float(fl(row) & 1);
            float face = H(fl(row), fl(col), 876);
            float seam = min(0.37f * (0.5f - abs(fract(row) - 0.5f)), 0.59f * (0.5f - abs(fract(col) - 0.5f)));
            surface = mix(float3(110, 104, 103), float3(187, 172, 150), face);
            surface += 29 * fine * (noise(q.x * 11, q.y * 15, 878) - 0.5f);
            surface *= 1 - fine * 0.38f * sm(0.023f, 0.005f, seam);
        } else if (style == 2) { // poured slabs with expansion joints and scored margins
            float slab = fromEnd / 1.58f;
            surface = float3(165, 162, 153) + 14 * H(fl(slab), 83, 876);
            surface += fine * 31 * (noise(q.x * 41, q.y * 37, 878) - 0.5f);
            float joint = 1.58f * (0.5f - abs(fract(slab) - 0.5f));
            surface *= 1 - fine * 0.47f * sm(0.023f, 0.006f, min(joint, abs(inset - 0.27f)));
        } else { // cedar, or narrow slats on a suspended walkway
            float pitch = style == 3 ? 0.208f : 0.304f;
            float board = fromEnd / pitch;
            float cut = abs(fract(board) - 0.5f);
            float grain = noise(q.x * 1.65f, board * 6, 875);
            surface = mix(float3(119, 71, 42), float3(175, 118, 72), H(fl(board), 67, 877));
            if (style == 3) surface *= float3(0.82f, 0.9f, 1.07f);
            surface *= 1 + 0.27f * (grain - 0.5f) * fine;
            surface *= 1 - 0.49f * fine * sm(0.424f, 0.492f, cut);
            float bolt = length(float2(inset - 0.286f, cut * pitch));
            surface = mix(surface, float3(64, 53, 43), fine * sm(0.027f, 0.014f, bolt));
        }
        float rim = sm(0.36f, 0.07f, inset + 0.4f * (noise(q.x * 3, q.y * 4, 879) - 0.5f));
        return mix(ground, mix(surface, snow * 0.97f, rim), u.banks.w);
    }
    float edge = bankDistance(q, u);
    if (edge > 0.8f) return ground;
    float grain = noise(q.x * 1.6f, q.y * 3.4f, 880);
    float shore = edge + (grain - 0.5f) * 0.28f;
    float rim = sm(-0.38f, 0.04f, shore);
    float variation = noise(q.x * 0.42f, q.y * 0.84f, 882);
    float3 ice = mix(float3(64, 143, 169), float3(163, 216, 233), variation);
    float streak = noise(q.x * 1.07f, q.y * 9.8f, 883);
    ice += 32 * (grain - 0.5f) + 41 * sm(0.62f, 0.85f, streak) * fine;
    if (u.flow != 0) {
        // Fast dark water down the middle, broken ice along the snowy
        // banks. Advect the glints along the actual bend of the channel.
        float along = q.x - u.t * u.flow * 0.74f;
        float across = q.y - u.banks.z * (0.11f * q.x + 0.46f * sin(0.57f * q.x));
        float swell = noise(along * 0.95f, across * 3.1f, 884);
        float flicker = noise(along * 2.2f, across * 11.7f + swell * 1.8f, 885);
        float chop = noise((along - u.t * u.flow * 0.33f) * 1.2f, across * 7.3f, 886);
        float ridged = noise(along*2.7f+flicker,across*24.0f+swell*2,891);
        float rough = noise(along*6.1f,across*54+ridged,892);
        float3 water = mix(float3(14,41,52),float3(65,123,136),saturate(.3f*swell+.30f*chop+.24f*ridged+.25f*rough));
        float shade = sm(.24f,.69f,noise(q.x*.75f+chop*.48f,q.y*.17f,893));
        water = mix(water,float3(148,188,203),.73f*shade*sm(.28f,.76f,ridged+.21f*rough));
        water += 95.0f*sm(.68f,.95f,rough)*sm(.48f,.73f,ridged);
        water *= 1-.43f*sm(-.8f,-.15f,edge);
        water += float3(115, 140, 153) * sm(0.68f, 0.9f, flicker+.21f*(rough-.48f)) * fine;
        float fringe = shore + 0.33f * (noise(q.x * 4, q.y * 6, 887) - 0.5f);
        water += 55 * sm(-0.78f, -0.45f, fringe) * chop;
        ice = mix(water, ice, sm(-0.42f, -0.31f, fringe));
    } else {
        float track = length(float2((x - 4.15f) / 1.96f, (edge + u.banks.y) / 1.15f));
        ice += 46 * fine * sm(0.037f, 0.003f, abs(track - 1));
    }
    ice *= 0.64f + 0.36f * sm(u.deck.y, u.deck.y + 0.84f, x);
    float3 bank = mix(float3(170, 203, 215), snow, sm(0.03f, 0.47f, shore));
    float3 channel = mix(ice, bank, rim);
    return mix(ground, channel, u.banks.w * sm(20, 13, x) * sm(0.8f, 0.47f, shore));
}

float2 pathPoint(float rel, constant U& u, constant float2* pts) {
    float g = (rel + u.sOff) / 0.5;
    int i = clamp(int(floor(g)), 0, u.nPts - 2);
    return pts[i] + (pts[i + 1] - pts[i]) * (g - i);
}
float heading(float s, constant U& u) { float h = 0; for (int i = 0; i < 3; i++) h += u.terms[i].x * sin(s / u.terms[i].y + u.terms[i].z); return h; }

float3 flakeColour(constant U& u) { return snow * max(u.light.r, 0.45f); }

// Composite after the snow and lights. Both axes use the same width in pixels.
float4 framed(float3 scene, uint2 gid, constant U& u) {
    if (u.edgeFade <= 0) return float4(scene, 1);
    float luma = dot(scene, lumW);
    float3 c = scene + (scene-luma)*.055f;
    c = mix(c, c*c*(3.0f-2.0f*c), .147f);
    c += float3(.004f,.008f,.014f)*(1-luma);
    c += float3(.023f,.012f,.004f)*sm(.37f,.81f,luma);
    float2 pos = float2(gid) + 0.5f;
    float2 edge = min(pos, float2(u.w,u.h) - pos);
    c *= sm(0, u.edgeFade, edge.x) * sm(0, u.edgeFade, edge.y);
    return float4(saturate(c),1.0f);
}

float3 cloudSky(uint2 gid, constant U& u, float3 paperColor, float3 inkColor) {
    // Soft, slowly travelling clouds in angular sky coordinates. The
    // cloud field tracks the camera's heading rather than screen pixels.
    float az = u.yaw + atan((float(gid.x) + 0.5f - u.cx) / u.f);
    float altitude = (u.yh - float(gid.y) - 0.5f) / u.f;
    float drift = u.t * 0.006f;
    float cloud = noise(az * 2.0f + drift, altitude * 7.0f, 90) * 0.72f
                + noise(az * 5.0f + drift * 1.3f, altitude * 15.0f, 91) * 0.28f;
    float threshold = mix(0.65f, 0.39f, u.weather.x);
    float body = smoothstep(threshold, threshold + 0.20f, cloud);
    float wisp = smoothstep(0.48f, 0.72f, noise(az * 6.0f + drift * 2.0f, altitude * 35.0f, 92));
    float3 sky = mix(paperColor, inkColor, body * (0.035f + wisp * (u.stars ? 0.06f : 0.09f)));
    if (u.woodblock == 3) {
        float3 skyBase = mix(u.skyTop.rgb, u.skyLow.rgb, clamp(float(gid.y) / u.yh, 0.0f, 1.0f)) / 255.0f;
        float3 cloudColor = u.stars ? float3(0.25f, 0.28f, 0.34f) : mix(float3(0.94f, 0.92f, 0.86f), u.skyLow.rgb / 255.0f, 0.22f);
        sky = mix(skyBase, cloudColor, body * (0.28f + wisp * 0.30f));
        sky = mix(sky, mix(sky, float3(0.43f, 0.47f, 0.50f), 0.45f), u.weather.x * (u.stars ? 0.25f : 0.65f));
        // A tiny distant bird occasionally crosses an open sky.
        float bx = fract((az + u.t * 0.004f) * 0.22f) - 0.5f;
        float by = altitude - 0.26f - 0.018f * sin(u.t * 1.8f);
        float bird = (abs(bx) < 0.012f && abs(by - abs(bx) * 0.32f) < 0.0015f) ? 0.35f : 0.0f;
        sky = mix(sky, u.stars ? float3(0.2f) : float3(0.20f, 0.24f, 0.24f), bird);
    }
    if (u.edgeFade > 0 && !u.stars) {
        float air = noise(az*3+drift,altitude*15.0f,675);
        float veil = noise(az*9.51f+drift*1.5f,altitude*46.0f+air*3.8f,676);
        float high = noise(az*25,altitude*96.0f+veil*1.3f,677);
        float ray = exp(-15.0f*pow(float(gid.x)/float(u.w)-.32f,2.0f) -18.0f*altitude*altitude);
        float shine = (1.0f-sm(0.78f,1.0f,u.light.g));
        sky = mix(sky, float3(.97f,.90f,.82f),0.33f*ray+0.1f*sm(.35f,.77f,air*.61f+veil*.31f+high*.12f));
        sky += float3(.12f,.088f,.038f)*shine*(ray + 0.55f*sm(.34f,.71f,veil*.69f+high*.31f));
        sky += float3(.04f,.04f,.025f)*(high-.5f)*body;
        float sun = length((float2(gid)/float2(u.w,u.h)-float2(0.32f,0.38f))*float2(1.60f,1.0f));
        sky += float3(.35f,.24f,.14f)*exp(-sun*7.0f)*sm(.94f,.73f,u.light.g);
    }
    return sky;
}

kernel void shade(texture2d<float> things [[texture(0)]], texture2d<float> nearT [[texture(1)]], texture2d<float> maskT [[texture(2)]],
                  texture2d<float, access::write> out [[texture(3)]], texture2d<float> flakes [[texture(4)]],
                  device const float* depth [[buffer(0)]],
                  device float* zz [[buffer(1)]], constant U& u [[buffer(2)]], constant Bump* B [[buffer(3)]],
                  constant float2* pts [[buffer(4)]], uint2 gid [[thread_position_in_grid]]) {
    if (int(gid.x) >= u.w || int(gid.y) >= u.h) return;
    int x = gid.x, y = gid.y, i = y * u.w + x;
    float4 th = things.read(gid);
    float3 buf = th.rgb;
    float pass = 1 - th.a, nz = nearT.read(gid).r, z = depth[i];
    if (z < nz - 1) { buf = 0; pass = 1; } // the ground is in front of what was drawn here
    bool winter = u.edgeFade > 0 && u.woodblock == 3;
    if (winter && isinf(z)) {
        if (pass > 0.001f) buf += cloudSky(gid, u, float3(0), float3(0)) * (255.0f * pass);
    } else if (pass > 0.02) {
        float3 c;
        float az = u.yaw + atan((x + 0.5 - u.cx) / u.f);
        if (isinf(z)) {
            float3 skyRow = u.skyTop.rgb + (u.skyLow.rgb - u.skyTop.rgb) * clamp(float(y) / u.yh, 0.0f, 1.0f);
            float up = (u.yh - y - 0.5) / u.f;
            float ridge = 0.03 + 0.05 * noise(az * 2.5, 0, 30) + 0.015 * noise(az * 11, 0, 31);
            if (up < ridge) { // far ranges at the edge of the world, faint through the haze
                float3 r = u.skyLow.rgb * 0.75 + u.skyTop.rgb * 0.25;
                if (up > ridge - 0.012 - 0.01 * noise(az * 30, 0, 32)) r += (snow * u.light.rgb - r) * 0.5;
                c = r + (skyRow - r) * (0.3 + 0.65 * u.haze);
            } else if (u.stars && H(fl(az * 160), int(rint(up * u.f)), 11) > 0.994) {
                c = float3(200, 205, 220) * (0.5 + 0.5 * H(fl(az * 160), int(rint(up * u.f)), 12));
            } else {
                c = skyRow;
            }
        } else {
            // Snow with drifts, bare rock where it's steep, woods seen from afar,
            // and the path. Fine detail fades with distance so it doesn't shimmer.
            float2 p = u.cam + u.fwd * z + u.rgt * (z * (x + 0.5 - u.cx) / u.f);
            // Only distant slopes and the woodland horizon use elevation.
            float2 g = z > 20 ? land(p, u, B) : float2(0);
            float fine = exp(-z / 10);
            float winter = 1.0f - smoothstep(-2.0f, 7.0f, u.weather.w);
            float groundGrain = noise(p.x * 0.6, p.y * 0.6, 1);
            float3 floorColor = mix(float3(71, 88, 54), float3(118, 98, 67), groundGrain);
            c = mix(floorColor, snow, winter) * (0.9 + 0.1 * groundGrain);
            float foam = 0, hummock = 0, frost = 0, dust = 0, beds = 0;
            if (u.edgeFade > 0) {
                foam = noise(p.x*3,p.y*4,641);
                hummock = noise(p.x*10,p.y*8,642);
                frost = noise(p.x*42,p.y*33,643);
                dust = noise(p.x*106,p.y*130,644);
                beds = 0.48f*foam + 0.3f*hummock + .14f*frost + 0.08f*dust;
                c *= 1.0f + fine * (0.23f*(beds-0.5f)+0.078f*(dust-.5f));
                c += float3(8,14,20)*(0.5f-foam);
            } else {
                c *= 1 + 0.06 * fine * (H(fl(p.x * 5), fl(p.y * 5), 2) - 0.5);
            }
            float3 n = float3(0, 0, 1);
            if (z > 20) {
                n = normalize(float3(g.x - land(p + float2(3, 0), u, B).x, g.x - land(p + float2(0, 3), u, B).x, 3));
                float rock = sm(0.25, 0.45, 1 - n.z + 0.15 * (noise(p.x / 15, p.y / 15, 23) - 0.5));
                c += (stone * 0.75 - c) * rock;
            }
            float wood = g.y * sm(60, 140, z);
            if (wood > 0) {
                float3 woods = farWoods * (0.85 + 0.3 * noise(p.x / 6, p.y / 6, 25));
                woods += (mix(float3(75, 95, 60), snow * 0.85, winter) - woods) * 0.3 * noise(p.x / 3, p.y / 3, 26);
                c += (woods - c) * wood;
            }
            float rel = maskT.read(gid).r;
            if (rel > -500) { // trodden snow with soil showing through
                float ps = u.sCam + rel, th = heading(ps, u);
                float2 d = p - pathPoint(rel, u, pts), right = float2(cos(th), -sin(th));
                float hw = 0.6 + 0.18 * sin(ps / 9 + 1) + 0.12 * noise(ps / 3, 0, 7);
                float off = length(d) > hw * 1.3 + 2 ? 9 : abs(dot(d, right)) / hw;

                if (u.edgeFade > 0) {
                    float ridge = off + 0.47f*(beds-0.5f) + 0.08f*(frost-.5f);
                    float edge = sm(0.40f, 1.06f, ridge);
                    float scuff = noise(p.x*8.4f+foam,p.y*8.2f,645);
                    float rut = noise(p.x*3.1f + .38f*frost,p.y*3,646);
                    float melted = sm(.44f,.79f, 0.35f*rut+.31f*scuff+.22f*frost+.12f*dust);
                    float3 packed = mix(float3(168,184,202),float3(210,223,234),beds);
                    packed = mix(packed,float3(139,129,119),melted*.61f);
                    packed *= 1.00f + (scuff + 0.53f*dust - .76f)*.18f*fine;
                    float3 ledge = float3(.87f,.91f,.95f) + .14f * sm(.71f,.93f,ridge);
                    c = mix(packed*mix(float3(1),ledge,sm(.45f,.67f,ridge)),c,edge);
                    c *= 1.0f + .03f*sm(.33f,.01f,abs(ridge-.92f));
                } else {
                    float edge = sm(0.6, 1.05, off + 0.35 * (noise(p.x * 2, p.y * 2, 3) - 0.5));
                    float3 trailBase = mix(float3(126, 102, 75), trodden, winter);
                    float3 tr = trailBase * (1 + 0.12 * fine * (H(fl(p.x * 6), fl(p.y * 6), 4) - 0.5));
                    tr += (soil - tr) * sm(0.62, 0.8, noise(p.x * 1.5, p.y * 1.5, 5)) * 0.7;
                    c = tr + (c - tr) * edge;
                }
            }
            if (u.banks.w > 0 && z < 124) c = crossingColour(bridgeSpace(p, u), z, c, u);

            if (u.edgeFade > 0) {
                float stripe = p.x + 0.61f*p.y;
                float roll = noise(stripe*0.58f,p.y*0.23f,660);
                float leaf = noise(stripe*2.86f,p.y*1.52f,661);
                float tree = noise(stripe*1.34f,p.y*0.48f,662);
                float occlusion = 0.46f*roll + 0.31f*tree + .15f*leaf + 0.08f*hummock;
                float shade = sm(.29f,.69f,occlusion);
                float lighting = (0.91f + 0.19f * dot(n,normalize(float3(-0.5f,0.4f,0.75f))));
                float3 diffuse = u.stars ? u.light.rgb : mix(float3(.52f,.64f,.85f),u.light.rgb,0.25f);
                float ray = sm(.42f,.56f,tree+0.125f*(leaf-.5f));
                float sun = mix(.52f,0.82f*shade+.18f*ray,exp(-z / 54)) + 0.12f*(beds-.5f);
                float3 illum = mix(diffuse,u.light.rgb*1.06f, saturate(sun));
                c *= lighting*illum;
                if(!u.stars && z<32) c+=float3(36,38,45)*fine*sm(.915f,.985f,dust)*sun;
                if (z > 40.0f) {
                    float rock = noise(p.x*.047f,p.y*.047f, 688);
                    float ridges = noise(p.x*.35f+rock, p.y*.24f,689);
                    float mottled = noise(p.x*1.18f, p.y*.86f,690);
                    float ridge = sm(.38f,.55f,rock*.51f+ridges*.31f+mottled*.18f);
                    c *= 1 + sm(43,120,z)*(.29f*(ridge-.5f)+.24f*(mottled-.5f));
                }
            } else {
                float light = 1 + u.dapple * (sm(0.45, 0.7, noise(p.x / 2.5, p.y / 2.5, 6)) - 0.4) * 0.5 * exp(-z / 25);
                c = c * u.light.rgb * light * (0.78 + 0.3 * dot(n, normalize(float3(-0.5, 0.4, 0.75))));
            }
            c += (u.fogc.rgb - c) * fogAt(z, u);
        }
        buf += c * pass;
    }
    if (winter) {
        float3 rgb = mix(buf, flakeColour(u), flakes.read(gid).r);
        out.write(framed(saturate(rgb / 255.0f), gid, u), gid);
        return;
    }
    // Keep alpha free for the flake pass to accumulate coverage. The ink
    // pass repaints the sky, so it needs that coverage separately from RGB.
    out.write(float4(buf, 0), gid);
    zz[i] = pass < 0.5 ? nz : z; // what each pixel shows, at what depth: the print layers by distance
}

// MARK: Falling snow


struct FlakeOut { float4 pos [[position]]; float a [[flat]]; float2 uv; };
vertex FlakeOut flakeV(uint vid [[vertex_id]], uint iid [[instance_id]], constant float4* f [[buffer(0)]], constant U& u [[buffer(2)]]) {
    float4 k = f[iid];
    float x = k.x + ((vid & 1) ? k.z : 0), y = k.y + ((vid & 2) ? k.z * (u.weather.y > u.weather.z ? 5.0f : 1.0f) : 0);
    FlakeOut o; o.pos = float4(x / u.w * 2 - 1, 1 - y / u.h * 2, 0, 1); o.a = k.w;
    o.uv = float2((vid & 1) ? 1 : -1, (vid & 2) ? 1 : -1);
    return o;
}
fragment float4 flakeF(FlakeOut in [[stage_in]], constant uint& rounded [[buffer(1)]], constant U& u [[buffer(2)]]) {
    float coverage = rounded ? 1.0f - smoothstep(0.38f, 1.0f, length(in.uv)) : 1.0f;
    // Source-over white into the single-channel snow mask accumulates
    // coverage, including where flakes overlap.
    if (u.edgeFade > 0 && u.woodblock == 3) return float4(1, 0, 0, in.a * coverage);
    return float4(flakeColour(u), in.a * coverage);
}

// MARK: The woodblock look, as a paper colour per pixel

kernel void printKeys(texture2d<float> fin [[texture(0)]], device const float* zz [[buffer(1)]], constant U& u [[buffer(2)]],
                      device ushort* key [[buffer(5)]], device float* lum [[buffer(6)]], uint2 gid [[thread_position_in_grid]]) {
    if (int(gid.x) >= u.w || int(gid.y) >= u.h) return;
    int i = gid.y * u.w + gid.x;
    float z = zz[i];
    float3 c = fin.read(gid).rgb;
    // Preserve the night palette rather than painting a bright daytime sky.
    // By day, bokashi-like indigo fades into warm paper mist.
    if (!u.stars) {
        if (isinf(z)) c = paper[4] + (paper[0] - paper[4]) * pow(min(1.0f, float(gid.y) / (0.5f * u.h)), 0.8f);
        else c += (paper[0] - c) * (z < 12 ? 0 : z < 30 ? 0.22 : z < 60 ? 0.42 : 0.65);
    }
    float l = dot(c, lumW);
    lum[i] = l;
    if (!u.stars && isfinite(z) && z > 30) { key[i] = l > 200 ? 0 : l > 160 ? 2 : 3; return; }
    int best = 0; float bd = INFINITY;
    for (int k = 0; k < 15; k++) {
        if (z > 12 && (k == 8 || k == 9 || k == 13)) continue; // grass, soil and lights only up close
        float3 d = c - paper[k];
        float e = dot(d * d, lumW);
        if (e < bd) { bd = e; best = k; }
    }
    key[i] = best;
}

// Key-block outlines where depth jumps, heavier up close.
kernel void printEdges(device const float* zz [[buffer(1)]], constant U& u [[buffer(2)]], device const ushort* key [[buffer(5)]],
                       device const float* lum [[buffer(6)]], device uchar* edge [[buffer(7)]], device float* nearZ [[buffer(8)]],
                       uint2 gid [[thread_position_in_grid]]) {
    int w = u.w, h = u.h, x = gid.x, y = gid.y;
    if (x >= w || y >= h) return;
    int i = y * w + x;
    float z = min(zz[i], 1e4f), zr = x + 1 < w ? min(zz[i + 1], 1e4f) : z, zd = y + 1 < h ? min(zz[i + w], 1e4f) : z;
    bool e = abs(log(zr / z)) > 0.12 || abs(log(zd / z)) > 0.12;
    if (z < 15) { // up close the key block also outlines colour shapes, thinly
        if (x + 1 < w && key[i + 1] != key[i] && abs(lum[i + 1] - lum[i]) > 60) e = true;
        if (y + 1 < h && key[i + w] != key[i] && abs(lum[i + w] - lum[i]) > 60) e = true;
    }
    edge[i] = e; nearZ[i] = min(z, zr);
}

kernel void printInk(constant U& u [[buffer(2)]], device ushort* key [[buffer(5)]], device const uchar* edge [[buffer(7)]],
                     device const float* nearZ [[buffer(8)]], uint2 gid [[thread_position_in_grid]]) {
    int w = u.w, x = gid.x, y = gid.y;
    if (x >= w || y >= u.h) return;
    int i = y * w + x;
    bool e = edge[i];
    if (e && nearZ[i] < 55) key[i] = ink; // none in the far mist
}

// Pen and paper: depth edges define silhouettes; sparse, broken parallel
// strokes provide tone. Stroke coordinates combine image and world position
// to introduce irregularity as the viewer moves.
kernel void lineDrawing(texture2d<float> fin [[texture(0)]], texture2d<float> objectDepth [[texture(1)]],
                        texture2d<float, access::write> out [[texture(3)]], texture2d<float> objectLayer [[texture(4)]],
                        device const float* depth [[buffer(0)]], device const float* zz [[buffer(1)]], constant U& u [[buffer(2)]],
                        device const ushort* key [[buffer(5)]], uint2 gid [[thread_position_in_grid]]) {
    if (int(gid.x) >= u.w || int(gid.y) >= u.h) return;
    int i = gid.y * u.w + gid.x;
    float3 original = clamp(fin.read(gid).rgb / 255.0f, 0.0f, 1.0f);
    float value = dot(original, float3(0.30, 0.59, 0.11));
    float3 paperColor = u.stars ? float3(0.055, 0.060, 0.070) : float3(0.92, 0.90, 0.85);
    float3 inkColor = u.stars ? float3(0.68, 0.69, 0.67) : float3(0.08, 0.08, 0.075);
    float4 object = objectLayer.read(gid);
    float objectZ = objectDepth.read(gid).r;
    bool objectVisible = object.a > 0.01f && isfinite(objectZ)
                      && (isinf(depth[i]) || depth[i] >= objectZ - 1.0f);
    if (objectVisible && object.a >= 0.999f) {
        out.write(framed(original, gid, u), gid);
        return;
    }
    // Draw the background separately behind fading objects; screen-space
    // terrain marks must never be applied across their textured surfaces.
    float z = objectVisible ? depth[i] : zz[i];
    if (isinf(z)) {
        float3 sky = cloudSky(gid, u, paperColor, inkColor);
        float3 combined = objectVisible ? object.rgb / 255.0f + sky * (1.0f - object.a) : sky;
        if (u.edgeFade > 0) combined = mix(combined, flakeColour(u) / 255.0f, fin.read(gid).a);
        out.write(framed(saturate(combined), gid, u), gid);
        return;
    }
    float zzSafe = max(0.1f, min(z, 3500.0f));
    float side = (float(gid.x) + 0.5f - u.cx) * zzSafe / u.f;
    float2 world = u.cam + u.fwd * zzSafe + u.rgt * side;
    float height = u.eyeAlt + (u.yh - float(gid.y)) * zzSafe / u.f;
    float tone = u.stars ? clamp((0.28f - value) * 2.8f, 0.0f, 1.0f) : clamp(1.0f - value, 0.0f, 1.0f);
    float spacing = 5.0f;
    float2 q = world * 4.0f;
    float jitter = (noise(world.x * 0.5f, world.y * 0.5f, 72) - 0.5f) * 0.7f;
    float h1 = abs(fract((q.x * 0.72f + q.y * 0.69f) / spacing + jitter) - 0.5f);
    float h2 = abs(fract((-q.x * 0.67f + q.y * 0.74f) / (spacing * 1.28f) - jitter) - 0.5f);
    float along1 = (q.x * 0.69f - q.y * 0.72f) / 13.0f;
    float along2 = (q.x * 0.74f + q.y * 0.67f) / 16.0f;
    float keep1 = H(int(floor(along1)), int(floor((q.x * 0.72f + q.y * 0.69f) / spacing)), 74);
    float keep2 = H(int(floor(along2)), int(floor((-q.x * 0.67f + q.y * 0.74f) / (spacing * 1.28f))), 75);
    float stroke = (tone > 0.32f && h1 < 0.065f && keep1 > 0.12f ? 0.68f : 0.0f)
                 + (tone > 0.72f && h2 < 0.055f && keep2 > 0.32f ? 0.48f : 0.0f);
    stroke *= smoothstep(4.0f, 18.0f, z) * (1.0f - smoothstep(40.0f, 180.0f, z));
    // Flowing water has its own moving highlights. Static terrain hatch
    // marks here would read as blade tracks from the other river scene.
    if (u.flow != 0 && z < 124 && bankDistance(bridgeSpace(world, u), u) < 0) stroke = 0;
    float wash = smoothstep(0.30f, 0.9f, tone) * (u.stars ? 0.06f : 0.12f);
    float outline = u.woodblock == 2 && key[i] == ink ? 0.92f : 0.0f;
    // Sparse, gently imperfect elevation contours only on the terrain, not
    // over tree sprites; they give distant mountains the drawn strata of ink.
    bool isTerrain = isfinite(depth[i]) && abs(depth[i] - z) < 0.5f;
    float ridgePhase = height * 0.45f + (noise(world.x / 15.0f, world.y / 15.0f, 76) - 0.5f) * 0.45f;
    float ridge = isTerrain && z > 55.0f && z < 1600.0f && abs(sin(ridgePhase)) < 0.055f ? 0.50f : 0.0f;
    float amount = clamp(max(outline, max(ridge, wash + stroke)), 0.0f, 0.95f);
    float3 ground = mix(paperColor, inkColor, amount);
    if (u.woodblock == 3) {
        // Recover the background under a fading object before compositing it.
        float3 groundBase = objectVisible ? clamp((original - object.rgb / 255.0f) / max(1.0f - object.a, 0.001f), 0.0f, 1.0f) : original;
        float inkAmount = u.edgeFade > 0 ? 0.0f : clamp(max(ridge * 0.35f, stroke * 0.48f), 0.0f, 0.6f);
        ground = groundBase * (1.0f - inkAmount);
    }
    float3 combined = objectVisible ? object.rgb / 255.0f + ground * (1.0f - object.a) : ground;
    out.write(framed(saturate(combined), gid, u), gid);
}

// MARK: Squares: 1 pt where you're looking, growing to 16 pt at the edges,
// split wherever a square would cover an edge; each takes its most common colour.

kernel void squares(texture2d<float> fin [[texture(0)]], texture2d<float, access::write> out [[texture(3)]],
                    constant U& u [[buffer(2)]], device const ushort* keyBuf [[buffer(5)]],
                    uint2 tg [[threadgroup_position_in_grid]], uint2 lt [[thread_position_in_threadgroup]]) {
    // Light sums (l, l²) for every 2, 4, 8 and 16 pt block of this tile, built
    // once and shared, so each pixel's walk down the tree is four lookups.
    threadgroup float2 B2[64], B4[16], B8[4], B16;
    threadgroup float2 L[256];
    // Votes: a small hash table of (square, colour) -> count and colour sum.
    threadgroup atomic_uint tags[512], cnt[512], sr[512], sg[512], sb[512], best[256];
    threadgroup ushort slotOf[256];
    // Threads in a partial tile still participate in every barrier. Repeat
    // the edge texels for their votes, then write only the real pixels.
    uint2 pixel = tg * 16 + lt;
    uint2 gid = min(pixel, uint2(u.w - 1, u.h - 1));
    int me = lt.y * 16 + lt.x;
    float3 c; uint k;
    if (u.woodblock) { k = keyBuf[gid.y * u.w + gid.x]; c = k == ink ? paper[k] : mix(clamp(fin.read(gid).rgb, 0.0f, 255.0f), paper[k], 0.38f); }
    else {
        c = clamp(fin.read(gid).rgb, 0.0f, 255.0f);
        k = (uint(c.x) >> 4) << 8 | (uint(c.y) >> 4) << 4 | uint(c.z) >> 4; // 4096 colours vote
    }
    float l = dot(c, lumW);
    L[me] = float2(l, l * l);
    for (int i = me; i < 512; i += 256) {
        atomic_store_explicit(&tags[i], 0u, memory_order_relaxed); atomic_store_explicit(&cnt[i], 0u, memory_order_relaxed);
        atomic_store_explicit(&sr[i], 0u, memory_order_relaxed); atomic_store_explicit(&sg[i], 0u, memory_order_relaxed);
        atomic_store_explicit(&sb[i], 0u, memory_order_relaxed);
    }
    atomic_store_explicit(&best[me], 0u, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (me < 64) { int x = (me % 8) * 2, y = (me / 8) * 2; B2[me] = L[y * 16 + x] + L[y * 16 + x + 1] + L[y * 16 + x + 16] + L[y * 16 + x + 17]; }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (me < 16) { int x = (me % 4) * 2, y = (me / 4) * 2; B4[me] = B2[y * 8 + x] + B2[y * 8 + x + 1] + B2[y * 8 + x + 8] + B2[y * 8 + x + 9]; }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (me < 4) { int x = (me % 2) * 2, y = (me / 2) * 2; B8[me] = B4[y * 4 + x] + B4[y * 4 + x + 1] + B4[y * 4 + x + 4] + B4[y * 4 + x + 5]; }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (me == 0) B16 = B8[0] + B8[1] + B8[2] + B8[3];
    threadgroup_barrier(mem_flags::mem_threadgroup);

    // Find the square this pixel ends up in, splitting from 16 down.
    int s = 16, x0 = 0, y0 = 0;
    float fx = u.w * 0.5, fy = u.h * 0.5;
    while (s > 1) {
        float2 sum = s == 16 ? B16 : s == 8 ? B8[(y0 / 8) * 2 + x0 / 8] : s == 4 ? B4[(y0 / 4) * 4 + x0 / 4] : B2[(y0 / 2) * 8 + x0 / 2];
        float a = s * s, mean = sum.x / a, sd = sqrt(max(0.0f, sum.y / a - mean * mean));
        float gx = tg.x * 16 + x0, gy = tg.y * 16 + y0;
        float nx = clamp(fx, gx, gx + s), ny = clamp(fy, gy, gy + s);
        float d = sqrt((nx - fx) / fx * (nx - fx) / fx + (ny - fy) / fy * (ny - fy) / fy);
        float want = u.woodblock ? 1.0f : pow(16.0f, clamp((d - 0.04f) / 0.85f, 0.0f, 1.0f)); // the size wanted this far from the middle
        if (!(s > want || (s > want / 2 && sd > 20))) break;
        s /= 2;
        if (int(lt.x) >= x0 + s) x0 += s;
        if (int(lt.y) >= y0 + s) y0 += s;
    }
    uint leaf = y0 * 16 + x0; // a square's top-left pixel names it

    // Vote: find (or claim) my square's slot for my colour, count me in.
    uint tag = (leaf << 12 | k) + 1, slot = (tag * 2654435761u) >> 23;
    while (true) {
        uint seen = 0;
        if (atomic_compare_exchange_weak_explicit(&tags[slot], &seen, tag, memory_order_relaxed, memory_order_relaxed) || seen == tag) break;
        if (seen != 0) slot = (slot + 1) & 511;
    }
    slotOf[me] = slot;
    atomic_fetch_add_explicit(&cnt[slot], 1u, memory_order_relaxed);
    atomic_fetch_add_explicit(&sr[slot], uint(c.x * 256), memory_order_relaxed);
    atomic_fetch_add_explicit(&sg[slot], uint(c.y * 256), memory_order_relaxed);
    atomic_fetch_add_explicit(&sb[slot], uint(c.z * 256), memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint count = atomic_load_explicit(&cnt[slot], memory_order_relaxed);
    atomic_fetch_max_explicit(&best[leaf], count << 20 | (4095 - k) << 8 | uint(me), memory_order_relaxed); // most votes, then the lowest colour wins
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint w = slotOf[atomic_load_explicit(&best[leaf], memory_order_relaxed) & 255];
    float n = atomic_load_explicit(&cnt[w], memory_order_relaxed) * 256.0f;
    float3 col = float3(atomic_load_explicit(&sr[w], memory_order_relaxed), atomic_load_explicit(&sg[w], memory_order_relaxed),
                        atomic_load_explicit(&sb[w], memory_order_relaxed)) / n;
    if (all(pixel == gid)) out.write(framed(floor(col) / 255, gid, u), gid);
}

// MARK: Direct brush painting
// The sky and ground share the foreground's brush. Their inputs are only
// the walk's depth, path and camera. The renderer never samples a scene image.
struct BrushMark {
    float4 segment, pressure, colour, bristles;
};

namespace pleinair {
float2 turn(float theta) { return float2(cos(theta),sin(theta)); }

// Curves of blue run between two vortices and bend round the sun. The
// bristles lie tangent to the wind, with dabs of butter yellow along it.
float3 sky(float2 q, float v, constant U& u, thread float& angle, thread float& bend) {
    bool night = u.stars != 0;
    bool evening = !night && u.light.y < .9;
    float2 disc = float2(1.085, evening ? .36 : .205);
    float2 d = q-disc;
    float dist = length(d);
    float2 curl = q-float2(.733,.314);
    float r = length(curl);
    float swell = 1.84*sin(q.x*6+1.4*sin(q.y*11)) + .52*sin(q.x*19-q.y*13);
    float band = q.y*39+1.52*swell+.62*sin(q.y*25+q.x*4);
    float vortex = atan2(curl.y,curl.x)+36*r+sin(r*18)*1.55;
    float wave = mix(sin(band)+.24*sin(band*2.46),sin(vortex*2),sm(.248,.105,r));
    float cloud = sm(.27,1.07,wave+.17*sin(q.x*22))*.87;
    float haze = sm(.03,.61,q.y);
    float3 upper = night ? float3(.026,.068,.26) : evening ? float3(.23,.32,.63) : float3(.077,.427,.733);
    float3 lower = night ? float3(.085,.43,.65) : evening ? float3(1,.593,.283) : float3(.75,.923,.81);
    if (evening && u.light.y > .80) { upper = float3(.31,.424,.746); lower = float3(1,.73,.49); }
    float3 lit = night ? float3(.23,.66,.73) : evening ? float3(1,.784,.47) : float3(.96,.923,.690);
    float3 c = mix(upper,lower,haze);
    c += float3(.09,.102,.13)*(wave+.31*sin(2*band));
    c = mix(c,lit,cloud*(night ? .62 : .73));
    float wind = .19+.38*sin(13*q.x+1.35*sin(18*q.y))+.25*sin(q.y*21+q.x*8);
    float2 flow = turn(2*wind);
    flow = mix(flow,turn(2*atan2(curl.y,curl.x)+3.53),sm(.27,.114,r));
    flow = mix(flow,turn(2*atan2(d.y,d.x)+3.13),sm(.26,.119,dist));
    angle = atan2(flow.y,flow.x)*.5;
    bend = mix(.18,.59,sm(.28,.046,min(dist,r)));
    bend *= dot(turn(angle+1.5708),dist < r ? d : curl) < 0 ? -1 : 1;
    float ring = dist*147+.91*sin(4*atan2(d.y,d.x)+13*dist);
    float gold = sm(.29,.056,dist)*(.69+.24*cos(ring)+.22*v);
    c = mix(c,night ? float3(1,.74,.17) : float3(1,.887,.377),gold);
    c = mix(c,float3(1,.736,.075),sm(.057,.044,dist));
    c = mix(c,float3(1,.935,.467),sm(.044,.029,dist));
    if (night) {
        for (int i=0; i<8; ++i) {
            float2 star = float2(.11+1.38*H(51,i,120),.072+.341*H(401,i,121));
            float a = length(q-star);
            c = mix(c,float3(1,.795,.21),exp(-44*a)*(.84+.23*cos(a*390)));
            c = mix(c,float3(1,.97,.69),sm(.016,.007,a));
        }
    }
    angle *= sm(.014,.030,dist);
    bend *= sm(.023,.045,dist);
    return c;
}

float3 pigment(float3 c, constant U& u) {
    float3 night = c*float3(.275,.483,.762)+float3(.003,.039,.11);
    float3 warm = c*float3(1.03,.753,.723)+float3(.066,.022,.04);
    return c*(1-u.light.w-u.skyTop.w) + night*u.light.w + warm*u.skyTop.w;
}

float3 snowfield(float2 p, float z, float rel, float2 q, float v, constant U& u,
                 constant float2* pts, thread float& angle, thread float& bend) {
    float w = sin(12*q.x+1.41*sin(q.y*17))+.69*sin(6*q.x+21*q.y);
    float h = noise(.61*p.x,.72*p.y,2592);
    float shadow = .6*noise(.82*p.x+.29*p.y,.24*p.y,321)+.40*noise(.31*p.x,.66*p.y,322);
    float sun = sm(.32,.69,shadow+.16*(h-.5));
    float3 shade = float3(.347,.502,.785);
    float3 pale = float3(.71,.842,.917);
    float3 warm = float3(1,.951,.749);
    float3 c = mix(shade,pale,sm(.05,.67,sun));
    c = mix(c,warm,sm(.43,.97,sun));
    float ridge = .27*w+.35*(h-.5);
    angle = -.077+ridge;
    bend = .33*sin(9*q.x+12*q.y);
    if (rel > -500) {
        float ps = u.sCam+rel;
        float hw = .6+.18*sin(ps/9+1)+.12*noise(ps/3,0,7);
        float theta = heading(ps,u);
        float off = dot(p-pathPoint(rel,u,pts),float2(cos(theta),-sin(theta)))/hw;
        float edge = abs(off)+.17*(h-.5);
        float worn = sm(1.08,.64,edge);
        float3 path = mix(float3(.426,.502,.725),float3(.913,.751,.506),sun*.97+.05);
        path += float3(.113,.114,.106)*cos(off*13+noise(p.x,p.y,144));
        c = mix(c,path,worn);
        c += float3(.15,.14,.14)*sm(.22,.056,abs(edge-.99));
        angle = mix(angle,1.44-.46*off+.25*w,worn);
        bend = mix(bend,.27*cos(ps*2.48),worn);
    }
    if (z > 23) {
        // A one-pixel change of depth can jump across many metres of a
        // distant peak. Keep its snow bands on the same sky brush cells.
        float distant = sm(42,85,z);
        float ridge = noise(q.x*24+q.y*6,q.y*13,723);
        float stripe = mix(noise(p.x*.057,p.y*.063,723),ridge,distant);
        float snow = sm(.24,.73,stripe+.22*mix(h,v,distant));
        float3 m = mix(float3(.195,.397,.566),float3(.787,.877,.861),snow);
        float range = sm(23,64,z);
        float3 horizon = mix(m,float3(.658,.808,.843),sm(135,1630,z)*.64);
        c = mix(c,horizon,range);
        angle = mix(angle,1.13+.89*w,range);
    }
    if (u.banks.w>0 && z<124) {
        float2 bank = bridgeSpace(p,u);
        if (abs(bank.x)<=u.deck.y && abs(bank.y)<=u.deck.x) {
            float plank = fract(bank.y*3.29);
            float3 timber = mix(float3(.32,.204,.234),float3(.71,.444,.212),v);
            float3 stone = mix(float3(.236,.30,.47),float3(.605,.648,.753),v);
            c = int(u.deck.w)==1 || int(u.deck.w)==2 ? stone : timber;
            c *= .82+.52*plank;
            angle = .13*w;
        } else if (abs(bank.x)<22) {
            // Snow strokes can straddle the shore on the approach.
            float wet = sm(.48,-.36,bankDistance(bank,u))*sm(22,13,abs(bank.x));
            c = mix(c,mix(float3(.19,.485,.66),float3(.62,.85,.92),h*.48+.52*v),wet);
            angle = mix(angle,-.08+.18*w,wet);
            bend = mix(bend,.14*w,wet);
        }
    }
    c = pigment(c,u);
    return c;
}
} // namespace pleinair

kernel void paintLand(device const float* depth [[buffer(0)]], device const float* skyline [[buffer(1)]],
                      constant U& u [[buffer(2)]],
                      constant float2* pts [[buffer(4)]], constant float4& layout [[buffer(5)]],
                      device BrushMark* strokes [[buffer(6)]], texture2d<float> pathMask [[texture(2)]],
                      uint id [[thread_position_in_grid]]) {
    int layer = int(id)/(int(layout.x)*int(layout.y));
    int i = int(id)%int(layout.x)-3, j = int(id)/int(layout.x)%int(layout.y)-3;
    float pitch = float(u.h)/90;
    // Anchor distant strokes to the turning skyline. Re-index at cell
    // boundaries, preserving the seed of every mark that remains in view.
    float2 drift = layout.zw*90;
    int2 cell = int2(i,j)+int2(floor(drift));
    i = cell.x; j = cell.y;
    float4 r = float4(H(i,j,3011+layer),H(j,i,3014+layer),H(i,j,3016+layer),H(i,j,3020+layer));
    float2 centre = (float2(cell)-drift+.18+.64*r.xy)*pitch;
    float2 q = (centre-float2(u.cx,0))/float(u.h)+float2(.8,0);
    float theta = 0, bend = 0, coverage = 1;
    float3 c;
    if (u.baking != 0) {
        c = pleinair::sky(q+layout.zw,r.z,u,theta,bend);
    } else {
        // Let a brush cross the ridge gradually. An integer depth lookup
        // used to switch the entire brush between mountain and sky.
        float x = clamp(centre.x-.5f,0.f,float(u.w-1));
        float ridge = mix(skyline[int(x)],skyline[min(int(x)+1,u.w-1)],fract(x));
        coverage = sm(-.24*pitch,.69*pitch,centre.y-ridge);
        if (coverage <= 0) { strokes[id] = BrushMark{}; return; }
        uint2 sample = uint2(clamp(centre,float2(0),float2(u.w-1,u.h-1)));
        sample.y = max(sample.y, uint(clamp(ceil(skyline[sample.x]-.5f),0.f,float(u.h-1))));
        float z = depth[sample.y*u.w+sample.x];
        if (z < 14 || isinf(z)) { strokes[id] = BrushMark{}; return; }
        coverage *= sm(14,21,z);
        float2 p = u.cam + z*(u.fwd+u.rgt*((centre.x-u.cx)/u.f));
        c = pleinair::snowfield(p,z,pathMask.read(sample).x,q+layout.zw,r.z,u,pts,theta,bend);
    }
    float reach = (layer ? .86+.81*r.w : 1.22+.65*r.w)*pitch;
    float thick = (layer ? .16+.26*r.x : .71+.30*r.x)*pitch;
    float2 axis = pleinair::turn(theta+.34*(r.x-.5));
    float3 variation = float3(.217,.082,-.171)*(r.y-.5)+float3(-.05,.177,.177)*(r.w-.5);
    c = c*(.79+.38*r.z)+variation*(u.baking != 0 ? (u.stars ? .59 : .99) : mix(.99f,.59f,u.light.w));
    BrushMark m;
    m.segment = float4(centre-axis*reach,centre+axis*reach);
    m.pressure = float4(thick,thick*(.39+.64*r.w),bend*pitch,0);
    m.colour = float4(c,(layer ? .90 : 1.0)*coverage);
    m.bristles = float4(r.xyz,0);
    strokes[id] = m;
}

// Two layers of brush marks in a 23 x 19 metre patch of river. The
// extra four cells on either edge carry each curved mark across the seam.
kernel void paintStream(constant U& u [[buffer(2)]], device BrushMark* strokes [[buffer(6)]],
                        uint3 id [[thread_position_in_grid]], uint3 size [[threads_per_grid]]) {
    int2 cells = int2(size.xy) - 8;
    int2 cell = int2(id.xy) - 4;
    int2 key = (cell + cells) % cells;
    int i = key.x, j = key.y, k = int(id.z);
    float4 r = float4(H(i,j,3711+k),H(i,j,3713+k),H(i,j,3715+k),H(i,j,3717+k));
    float2 pitch = float2(u.w,u.h)/float2(cells);
    float2 middle = (float2(cell)+.18+.64*r.xy)*pitch;
    float2 q = float2(key)/float2(cells)*6.2831853;
    float curl = sin(4*q.x+3*q.y+.84*sin(5*q.y))+cos(q.x-7*q.y);
    float glint = sm(.41,.97,.27+.61*r.z+.19*curl+.16*sin(13*q.y+2*q.x));
    float3 c = mix(float3(.034,.225,.471),float3(.299,.746,.867),.14+.79*r.w);
    c = mix(c,float3(.89,.958,.904), glint*(k ? .95 : .82));
    float2 axis = pleinair::turn(.072*curl+.21*(r.x-.5));
    float reach = pitch.x*(k ? .55+.92*r.z : 1.23+.94*r.y);
    float width = pitch.y*(k ? .13+.34*r.w : .78+.55*r.z);
    BrushMark m;
    m.segment = float4(middle-axis*reach,middle+axis*reach);
    m.pressure = float4(width,width*(.36+.58*r.w),pitch.y*(.35*curl+.4*r.y-.2),0);
    m.colour = float4(c,k ? .85 : 1);
    m.bristles = float4(r.xyz,0);
    strokes[id.x+size.x*(id.y+size.y*id.z)] = m;
}

// Project just the channel's footprint. The GPU clips the plane when
// looking down from the bridge or after the crossing passes behind us.
vertex float4 streamV(uint id [[vertex_id]], constant U& u [[buffer(2)]]) {
    float2 across = u.stream.zw;
    float2 along = float2(-across.y,across.x);
    float2 d = u.stream.xy-u.cam + across*((id&1) ? 22.f : -22.f)
             + along*(u.banks.y+4)*((id&2) ? 1.f : -1.f);
    float z = dot(d,u.fwd);
    return float4(2*u.f*dot(d,u.rgt)/u.w, z*(1-2*u.yh/u.h)+2*u.f*(u.banks.x-u.eyeAlt)/u.h,0,z);
}

fragment half4 streamF(float4 pos [[position]], constant U& u [[buffer(2)]],
                        device const float* terrain [[buffer(0)]], texture2d<float> tile [[texture(1)]]) {
    float2 ray = u.fwd+u.rgt*((pos.x-u.cx)/u.f);

    // The first visible water is behind the top of the snow bank.
    // Intersect both heights before masking, so its rim can cross a
    // pixel gradually even if the first terrain hit jumps by metres.
    float slope = u.f/max(.1f,pos.y-u.yh);
    float2 q = bridgeSpace(u.cam+ray*((u.eyeAlt-u.banks.x)*slope),u);
    float2 rim = bridgeSpace(u.cam+ray*((u.eyeAlt-u.banks.x-.45)*slope),u);
    float shore = max(bankDistance(q,u),bankDistance(rim,u)-.52);
    float alpha = u.banks.w*sm(22,13,abs(q.x))*sm(.11,-.38,shore);

    // Measure the footprint before discarding any neighbouring pixels.
    // Both layers need the same stable mip levels right up to the banks.
    float course = u.banks.z*(.11*q.x+.46*sin(.57*q.x));
    float2 uv = float2(q.x, q.y-course+.13*sin(q.x*1.72+q.y*.68))/float2(23,19);
    float2 dx = dfdx(uv)*exp2(.65f), dy = dfdy(uv)*exp2(.65f);
    uint2 pixel = uint2(pos.xy);
    float z = terrain[pixel.y*u.w+pixel.x];
    if (alpha<=0 || z>=124 || pos.y<=u.yh) discard_fragment();
    float2 p = bridgeSpace(u.cam+z*ray,u);
    if (abs(p.x)>=22 || abs(p.y)>u.banks.y+4 || (abs(p.x)<=u.deck.y && abs(p.y)<=u.deck.x)) discard_fragment();
    constexpr sampler strokes(coord::normalized, address::repeat, filter::linear,
                              mip_filter::linear, max_anisotropy(4));
    float3 c = tile.sample(strokes,uv,gradient2d(dx,dy)).rgb;
    // Only the open channel carries moving marks. The ice stays put.
    if (u.flow!=0) {
        float3 ripple = tile.sample(strokes,uv+float2(.35-fract(u.t*.006)*u.flow,.37),gradient2d(dx,dy)).rgb;
        c = mix(c,mix(c,ripple,.35)*float3(.74,.8,.88),sm(-.12,-.72,shore));
    } else {
        c = mix(c,float3(.71,.887,.942),.23);
    }
    c = mix(c,float3(.73,.919,.964),.42*sm(-.72,-.09,shore));
    c = pleinair::pigment(c,u);
    return half4(half3(c),half(alpha));
}

// One seamless patch of oil paint in metres. Only its pigment relief and
// colour variation repeat. The light, footpath and bridge use world positions.
kernel void paintTrail(constant U& u [[buffer(2)]], device BrushMark* strokes [[buffer(6)]],
                       uint3 id [[thread_position_in_grid]], uint3 size [[threads_per_grid]]) {
    int2 cells = int2(size.xy)-8;
    int2 cell = int2(id.xy)-4;
    int2 key = (cell+cells)%cells;
    int i = key.x, j = key.y;
    float4 r = float4(H(i,j,3411),H(j,i,3412),H(i,j,3413),H(j,i,3414));
    float pitch = float(u.w)/float(cells.x);
    float2 centre = (float2(cell)+.19+.62*r.xy)*pitch;
    float2 q = float2(key)*6.2831853/float2(cells);
    float turn = sin(3*q.x+1.41*sin(5*q.y))+.69*sin(2*q.x+6*q.y);
    float2 axis = pleinair::turn(-.077+.27*turn+.31*(r.z-.5));
    float bend = .33*sin(4*q.x+5*q.y);
    float reach = pitch*(1.48+.73*r.w);
    float width = pitch*(.83+.45*r.x);
    float3 c = float3(.46,.47,.48)*(.78+.44*r.z)
             + float3(.193,.093,-.141)*(r.y-.5)+float3(-.042,.141,.14)*(r.w-.5);
    BrushMark m;
    m.segment = float4(centre-axis*reach,centre+axis*reach);
    m.pressure = float4(width,width*(.70+.26*r.w),bend*pitch,0);
    m.colour = float4(c,1);
    m.bristles = float4(r.xyz,0);
    uint n = id.x+size.x*id.y;
    strokes[n] = m;
    centre += float2(-axis.y,axis.x)*width*(r.z-.48)-axis*reach*.12;
    m.segment = float4(centre-axis*reach*.73,centre+axis*reach*.86);
    m.pressure = float4(width*.39,width*.15,(bend+.21*r.y)*pitch,0);
    m.bristles.x = r.w;
    m.colour = float4(c*(.69+.68*r.x),.86);
    strokes[n+size.x*size.y] = m;
}
vertex float4 trailV(uint id [[vertex_id]]) {
    return float4((id&1) ? 1.f : -1.f,(id&2) ? 1.f : -1.f,0,1);
}
fragment half4 trailF(float4 pos [[position]], constant U& u [[buffer(2)]],
                      device const float* terrain [[buffer(0)]], constant float2* pts [[buffer(4)]],
                      texture2d<float> tile [[texture(1)]], texture2d<float> path [[texture(2)]]) {
    uint2 pixel = uint2(pos.xy);
    float z = terrain[pixel.y*u.w+pixel.x];
    float2 p = u.cam + min(z,38.f)*(u.fwd+u.rgt*((pos.x-u.cx)/u.f));
    float2 uv = p/11.52;
    float2 dx = dfdx(uv)*1.15, dy = dfdy(uv)*1.15;
    if (z>=36) discard_fragment();
    // A mask quad contains the start of the segment. Project the actual
    // terrain hit onto the centreline so step boundaries cannot move the paint.
    float rel = path.read(pixel).x;
    float worn = 0;
    float2 axis = float2(0,1);
    if (rel > -500) {
        for (int i=0; i<2; ++i) {
            float theta = heading(u.sCam+rel,u);
            axis = float2(sin(theta),cos(theta));
            rel += dot(p-pathPoint(rel,u,pts),axis);
        }
        float station = u.sCam+rel;
        float off = dot(p-pathPoint(rel,u,pts),float2(axis.y,-axis.x));
        float hw = .6+.18*sin(station/9+1)+.12*noise(station/3,0,7);
        worn = sm(1.06,.62,abs(off)/hw);
    }
    constexpr sampler strokes(coord::normalized, address::repeat, filter::linear,
                              mip_filter::linear, max_anisotropy(4));
    float3 pigment = tile.sample(strokes,uv,gradient2d(dx,dy)).rgb;
    if (worn>0) {
        float3 track = tile.sample(strokes,uv.yx,gradient2d(dx.yx,dy.yx)).rgb;
        pigment = mix(pigment,track,worn);
    }
    float angle, bend;
    float3 c = pleinair::snowfield(p,z,rel,p*.1,pigment.r,u,pts,angle,bend);
    float3 relief = pigment-.5;
    c += relief*(.33+.88*c);
    return half4(half3(c),half(sm(36,22,z)));
}

struct BrushPoint {
    float4 pos [[position]];
    float2 local;
    float4 shape [[flat]];
    half4 colour [[flat]];
    float3 tip [[flat]];
};
vertex BrushPoint ribbonV(uint vid [[vertex_id]], uint iid [[instance_id]],
                          device const BrushMark* strokes [[buffer(0)]], constant U& u [[buffer(2)]]) {
    BrushMark m = strokes[iid];
    if (m.bristles.w == -2) {
        float2 t = float2(vid&1,vid>>1);
        float2 p = mix(m.segment.xy,m.segment.zw,t);
        BrushPoint o;
        o.pos = float4(p/float2(u.w,u.h)*float2(2,-2)+float2(-1,1),0,1);
        o.local = mix(m.pressure.xy,m.pressure.zw,t);
        o.shape = m.colour;
        o.colour = half4(0);
        o.tip = float3(0,0,-2);
        return o;
    }
    if (m.colour.a <= 0) {
        BrushPoint empty = {};
        empty.pos = float4(-2,-2,0,1);
        return empty;
    }
    float2 ab = m.segment.zw-m.segment.xy;
    float length = max(.001f,metal::length(ab));
    float2 n = float2(-ab.y,ab.x)/length;
    float t = float(vid&1);
    float side = vid&2 ? 1.0 : -1.0;
    float y = side*(mix(m.pressure.x,m.pressure.y,t)*1.23+max(0.0f,side*m.pressure.z)+.25);
    float2 p = m.segment.xy+ab*t+n*y;
    BrushPoint o;
    o.pos = float4(p/float2(u.w,u.h)*float2(2,-2)+float2(-1,1),0,1);
    o.local = float2(t,y);
    o.shape = m.pressure; o.colour = half4(m.colour);
    // One continuous filtering footprint per ribbon. Estimate once at
    // the heel, away from the rapidly narrowing tip.
    float footprint = max(384/length, 50/max(m.pressure.x,.32f));
    o.tip = float3(floor(m.bristles.x*16),clamp(log2(footprint)-.85,0.0f,4.0f),m.bristles.w);
    return o;
}

// Red holds pigment coverage, green holds impasto relief. A brush may
// separate into two bundles at the end as it runs out of paint.
kernel void mixBristles(texture2d<float,access::write> brush [[texture(0)]], uint2 id [[thread_position_in_grid]]) {
    int k = int(id.y)/128;
    float t = (float(id.x)+.5)/float(brush.get_width());
    float y = ((float(id.y%128)+.5)/128-.5)*2.64;
    float r = H(k,0,450), s = H(k,2,451);
    float arch = 4*t*(1-t);
    y += (.083*sin(t*11+6*r)+.052*sin(t*19+10*s))*arch;
    float twist = .49*sin(t*7+r*5)+.93*sin(t*4.1+s*7);
    float fibre = y*(12.5+11*r)+twist;
    float streak = noise(t*4.3, y*6+twist*.21,500+k);
    float dry = noise(t*8,y*32+twist,550+k);
    float ridge = .5+.5*sin(fibre+1.18*sin(y*11+s*5)+streak*1.4);
    float fine = .5+.5*sin(fibre*2.61+t*2.4+5*s+1.8*dry);
    float taper = pow(arch,.22+.19*r);
    float pressure = taper*(.936+.24*(ridge-.46)+.12*(fine-.45)+.37*(streak-.50));
    float coverage = sm(-.11,.07,pressure-abs(y));
    coverage *= 1-.84*sm(.32,.041,dry)*sm(.42,1,t);
    float relief = .14*ridge+.11*fine+.20*sm(-.22,-.85,y)-.19*sm(.22,.81,y)-.137;
    relief += .30*(streak-.51)+.21*(dry-.5);
    float highlight = .082*sm(.74,.99,ridge)+.095*sm(.80,.99,fine)*sm(.1,-.68,y);
    brush.write(float4(coverage,.5+relief,highlight*4,1),id);
}

half4 pigment(BrushPoint in, texture2d<half> brush) {
    float t = in.local.x;
    float arch = 4*t*(1-t);
    float radius = mix(in.shape.x,in.shape.y,t);
    float y = (in.local.y - in.shape.z*arch)/max(radius,.32);
    float2 uv = float2(t,(in.tip.x+clamp(.5+y/2.64,.006,.994))/16);
    // Filter fine fibres as their footprint shrinks. The upper bound keeps
    // the sixteen tips in the atlas separate.
    constexpr sampler linearTip(coord::normalized, address::clamp_to_edge, filter::linear,
                                mip_filter::linear, lod_clamp(0.0f, 4.0f));
    half3 tip = brush.sample(linearTip,uv,level(in.tip.y)).rgb;
    half3 c = in.colour.rgb*(.5h+tip.g)+half3(.25h,.208h,.119h)*tip.b;
    if (in.shape.w == 0) {
        tip.r *= half(sm(0,.048,min(t,1-t)) * sm(1.19,.95,abs(y)));
    }
    return half4(c,tip.r*in.colour.a);
}

fragment half4 ribbonF(BrushPoint in [[stage_in]], texture2d<half> brush [[texture(0)]]) {
    return pigment(in,brush);
}

struct Plates { half4 snow [[color(0)]]; half4 bare [[color(1)]]; };
vertex float4 clearV(uint vid [[vertex_id]], uint iid [[instance_id]], device const float4* rect [[buffer(0)]],
                     constant U& u [[buffer(2)]]) {
    float4 r = rect[iid];
    float2 p = mix(r.xy,r.zw,float2(vid&1,vid>>1));
    return float4(p/float2(u.w,u.h)*float2(2,-2)+float2(-1,1),0,1);
}
fragment Plates clearF() { return Plates{half4(0),half4(0)}; }
fragment Plates plateF(BrushPoint in [[stage_in]], texture2d<half> brush [[texture(0)]]) {
    half4 paint = pigment(in,brush);
    return Plates{paint, in.tip.z == 2 ? half4(0) : paint};
}

fragment half4 objectF(BrushPoint in [[stage_in]], device const float* terrain [[buffer(0)]],
                       texture2d<half> brush [[texture(0)]], constant U& u [[buffer(2)]],
                       texture2d<half> snow [[texture(3)]], texture2d<half> bare [[texture(4)]]) {
    uint2 pixel = uint2(in.pos.xy);
    bool tile = in.tip.z == -2;
    float z = tile ? in.shape.x : in.shape.w;
    if (z>0 && terrain[pixel.y*u.w+pixel.x] < z-.72) discard_fragment();
    if (!tile) return pigment(in,brush);
    constexpr sampler linear(coord::pixel, filter::linear, address::clamp_to_edge);
    half4 p = snow.sample(linear,in.local);
    if (in.shape.z < 1) p = mix(bare.sample(linear,in.local),p,half(in.shape.z));
    if (p.a < .002h) discard_fragment();
    half3 c = p.rgb/p.a;
    half night = half(u.light.w), warm = half(u.skyTop.w);
    half3 fog = half3(.655,.769,.839)*(1.h-night-warm)
        + half3(.922,.580,.471)*warm + half3(.094,.208,.502)*night;
    half v = dot(c,half3(.24,.61,.15));
    c = c*(half3(u.light.xyz)+night*half3(.06,.18,.32))
        + night*(half3(.018,.052,.14)*(.32h+v) + half3(.62,.29,.033)*max(0.h,c.r-c.b));
    return half4(mix(c,fog,half(in.shape.y)),p.a*half(in.shape.w));
}

// The foreground pass stores premultiplied paint. Pan the sky underneath
// using fractional texel positions, then apply canvas tooth and the edge fade.
kernel void finishPainting(texture2d<float> canvas [[texture(0)]],
                           array<texture2d<float>,4> skies [[texture(4)]],
                           constant float4& weights [[buffer(10)]],
                           texture2d<float,access::write> output [[texture(3)]],
                           constant U& u [[buffer(2)]], constant float2& origin [[buffer(9)]],
                           uint2 id [[thread_position_in_grid]]) {
    constexpr sampler smoothSky(coord::pixel, address::clamp_to_edge, filter::linear);
    float4 paint = canvas.read(id);
    float3 sky = 0;
    for (int i=0; i<4; ++i) {
        if (weights[i] > 0) sky += weights[i]*skies[i].sample(smoothSky,float2(id)+.5+origin).rgb;
    }
    float3 c = paint.rgb + (1-paint.a)*sky;
    float linen = .010*sin(id.x*2.13)*cos(id.y*2.43)+.028*(H(id.x,id.y,3050)-.5);
    output.write(framed(saturate(c+linen),id,u),id);
}

"""#
