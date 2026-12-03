// Liqviz's shaders: the glass around the notch with its four strands (laneRim), and the melt.
// Coordinates are points, y down, origin at the top-left of the layer.
#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Rounded box with per-corner radii and "continuous" (squircle) corners: the corner uses an L^n norm, so curvature
// ramps in instead of jumping like a circular arc. r = (topLeft, topRight, bottomRight, bottomLeft).
static float sdBox(float2 p, float2 c, float2 half_, float4 r) {
    float2 q0 = p - c;
    float rr = q0.x > 0 ? (q0.y > 0 ? r.z : r.y) : (q0.y > 0 ? r.w : r.x);
    rr = min(rr, min(half_.x, half_.y));
    float2 q = abs(q0) - half_ + rr;
    float2 m = max(q, 0.0);
    const float n = 2.6;
    float len = pow(pow(m.x, n) + pow(m.y, n), 1.0 / n);
    return min(max(q.x, q.y), 0.0) + len - rr;
}

// Height of the edge at u (0…1, left to right), smoothly interpolated from n samples.
static float edgeAt(float u, device const float *e, int n) {
    float x = clamp(u, 0.0, 1.0) * float(n - 1);
    int i = int(floor(x));
    float f = x - float(i);
    return mix(e[i], e[min(i + 1, n - 1)], f * f * (3.0 - 2.0 * f));
}

// ---------- Glass wrapped around the notch ----------
// Black only for the hardware notch; glass wraps it from the screen top down, so there are no horn tips at the
// join. The bottom edge follows e (the outermost strand). The seam along the notch is a faint even line.
static float wrapSDF(float2 p, float4 body4, float4 panel4, device const float *e, int n, thread float &bd, thread float &level) {
    float cx = body4.x, bw = body4.y, bh = body4.z, br = body4.w;
    float W = panel4.x, H = panel4.y, R = panel4.z;
    bd = sdBox(p, float2(cx, (bh - 40.0) / 2.0), float2(bw / 2.0, (bh + 40.0) / 2.0), float4(0, 0, br, br));
    float top = -40.0, bottom = bh + H;
    float glass = sdBox(p, float2(cx, (top + bottom) / 2.0), float2(W / 2.0, (bottom - top) / 2.0), float4(0, 0, R, R));
    float left = cx - W / 2.0, right = cx + W / 2.0;
    float corner = smoothstep(R * 0.6, R * 0.6 + 24.0, p.x - left) * smoothstep(R * 0.6, R * 0.6 + 24.0, right - p.x);
    float lowEdge = smoothstep(bottom - H * 0.5, bottom, p.y);
    level = edgeAt((p.x - left) / W, e, n) * corner * lowEdge;
    return max(glass - level, -bd);
}

// ---------- Strands ----------
// Four strands (drums, bass, melody, voice), N samples each, heights in pt below the glass's bottom edge. Each is
// drawn as three nested thin glowing lines (amplitude 1, 0.72, 0.45), like a wire mesh.
static half4 strandGlow(float2 pos, float4 body4, float4 panel4, device const float *sd, int sn,
                        device const float *e, int n) {
    if (sn < 256) return half4(0);
    // Layout: 4×N heights, 4 brightness, 4×RGBA, line width, glow, 4 per-strand width ×, 4 per-strand glow ×.
    int N = (sn - 30) / 4;
    float lw = max(0.3, sd[4 * N + 20]), glowK = sd[4 * N + 21];
    float W = panel4.x, left = body4.x - W / 2.0, bottom = body4.z + panel4.y;
    float u = (pos.x - left) / W;
    if (u < 0.0 || u > 1.0) return half4(0);
    float x = u * float(N - 1);
    int k = min(int(floor(x)), N - 2);
    float f = x - float(k);
    float outlineY = bottom + edgeAt(u, e, n);
    half3 acc = half3(0);
    float alpha = 0;
    for (int lane = 0; lane < 4; lane++) {
        float h = mix(sd[lane * N + k], sd[lane * N + k + 1], f * f * (3.0 - 2.0 * f));
        float lwL = lw * sd[4 * N + 22 + lane], glowL = sd[4 * N + 26 + lane];
        float bright = sd[4 * N + lane] * glowK;
        half3 laneColor = half3(sd[4 * N + 4 + lane * 4], sd[4 * N + 5 + lane * 4], sd[4 * N + 6 + lane * 4]);
        bright *= sd[4 * N + 7 + lane * 4];      // colour opacity
        // Every strand, including the one forming the outline, is visible only where it has left its resting
        // line: flat strands vanish at any thickness (no line across the glass); the glass rim draws the edge.
        float gap = max(0.0, outlineY - (bottom + h));
        float sharp = exp(-gap / 1.5);
        bright *= pow(sin(3.14159 * u), 0.8);            // fade toward the ends, where all strands meet
        for (int s = 0; s < 3; s++) {
            float amp = 1.0 - 0.28 * float(s);
            float dy = pos.y - (bottom + h * amp);          // strands rest on the glass's bottom edge
            float moving = smoothstep(0.6, 3.0, abs(h * amp));
            float core = exp(-(dy * dy) / (0.25 * lwL * lwL)) * (0.55 - 0.15 * float(s)) * moving * max(sharp, 0.8);
            float halo = exp(-(dy * dy) / (5.0 * lwL * lwL)) * 0.07 * glowL * moving;
            float i = (core + halo) * bright;
            acc += laneColor * half(i);
            alpha = max(alpha, i);
        }
    }
    return half4(acc, half(min(alpha, 1.0)));
}


// The glass and its strands. The glass shows the captured backdrop, bent near its edge (thick-glass lensing), with
// colour fringes and a fixed light. e: the bottom edge (n samples). sd: the strands (StemFeed.strands).
// audio4 = (unused, melody position 0…1 left→right, melody amount 0…1, time)
[[ stitchable ]] half4 laneRim(float2 pos, SwiftUI::Layer layer, float4 body4, float4 panel4, float4 audio4,
                               device const float *e, int n, half4 tint, device const float *sd, int sn) {
    float mPos = audio4.y, mAmt = audio4.z, t = audio4.w;
    float bd, level, tmp, tl;
    float d = wrapSDF(pos, body4, panel4, e, n, bd, level);
    float aa = clamp(0.5 - d, 0.0, 1.0);
    float bodyA = clamp(0.5 - bd, 0.0, 1.0);
    half4 glowS = strandGlow(pos, body4, panel4, sd, sn, e, n);
    if (aa <= 0.0 && bodyA <= 0.0) return half4(min(glowS.rgb, half3(1.0)), glowS.a);

    float2 g = float2(wrapSDF(pos + float2(1, 0), body4, panel4, e, n, tmp, tl) - wrapSDF(pos - float2(1, 0), body4, panel4, e, n, tmp, tl),
                      wrapSDF(pos + float2(0, 1), body4, panel4, e, n, tmp, tl) - wrapSDF(pos - float2(0, 1), body4, panel4, e, n, tmp, tl));
    float2 nrm = normalize(g + 1e-5);
    float depth = max(-d, 0.0);
    float away = smoothstep(0.0, 28.0, bd);

    float ramp = 1.0 - smoothstep(0.0, 22.0, depth);
    // Bass no longer bends or wobbles the whole panel (that read as stretching); it only sags the edge.
    float bendPx = 8.0 * ramp * ramp * away;
    float2 c = float2(body4.x, body4.z + panel4.y * 0.5);
    float2 s = c + (pos - c) * 0.96 - nrm * bendPx;
    s += float2(sin(pos.y * 0.09 + t * 1.3), cos(pos.x * 0.07 - t * 1.1)) * 0.4 * away;
    float fr = 1.6 * ramp * ramp * away;
    half3 col = half3(layer.sample(s + nrm * fr).r, layer.sample(s).g, layer.sample(s - nrm * fr).b);
    col = (col + layer.sample(s + float2(1.2, 0)).rgb + layer.sample(s - float2(1.2, 0)).rgb) / 3.0h;
    col = col * 0.8h + tint.rgb * 0.04h;

    float edgeOnly = smoothstep(0.0, 4.0, bd);
    float2 L = normalize(float2(-0.6, -0.8));                      // fixed light: no flicker
    // Near the notch the directional highlight would light one side only (the light sits top-left), so there it
    // fades out and an even glass rim of the same strength takes over: both corners get the same profile.
    float nearSeam = 1.0 - smoothstep(2.0, 14.0, bd);
    float spec = pow(max(dot(nrm, L), 0.0), 3.0) * exp(-depth / 2.0) * 0.8 * (1.0 - nearSeam);
    float back = pow(max(dot(nrm, -L), 0.0), 5.0) * exp(-depth / 2.0) * 0.3 * (1.0 - nearSeam);
    float seamRim = exp(-depth / 2.2) * 0.5 * nearSeam * smoothstep(0.0, 1.5, bd);
    float border = exp(-d * d / 0.6) * 0.32 * mix(0.6, 1.0, edgeOnly);
    float glow = exp(-depth / 2.5) * 0.12 * edgeOnly;
    // Melody highlight: a bright patch on the rim at the pitch position (bass notes left, high notes right).
    float W = panel4.x, left = body4.x - W / 2.0;
    float mx = left + (0.08 + 0.84 * mPos) * W;
    float spot = exp(-pow((pos.x - mx) / 34.0, 2.0)) * exp(-depth / 3.0) * smoothstep(body4.z, body4.z + 10.0, pos.y);
    half3 white = half3(1.0);
    half3 mel = mix(white, tint.rgb, 0.35h);
    col += white * half(spec + back + border + glow + seamRim) + mel * half(spot * mAmt * 1.6);
    col += glowS.rgb;                                  // strands that swing inside the glass glow through it
    half4 glassC = half4(col * half(aa), half(aa));
    half4 outside = half4(min(glowS.rgb, half3(1.0)), glowS.a) * half(1.0 - aa);
    return mix(glassC + outside, half4(0, 0, 0, 1), half(bodyA));
}

// Melt: the glass bends away when nothing plays. For each drawn pixel, where to sample from.
// box: notch centre x, notch bottom y, glass width, direction (1 outward, 0 inward). m: 0 = whole, 1 = gone
// (slightly below 0 on the spring back, which briefly swells it). The part touching the notch stays put; lower
// down the sides pinch toward the centre (or spread outward) and the lower edge sags in a slow wave.
[[ stitchable ]] float2 melt(float2 pos, float4 box, float m) {
    float cx = box.x, half_w = max(1.0, box.z * 0.5);
    float u = clamp((pos.x - cx) / half_w, -1.5, 1.5);
    float k = smoothstep(0.0, 70.0, pos.y);                       // 0 at the top edge, 1 well below the notch
    float spread = 1.0 + 1.3 * m * k;
    float pinch = box.w > 0.5 ? 1.0 / max(0.2, spread) : spread;  // sample nearer the centre = content spreads out
    float sag = m * abs(m) * 30.0 * k * (1.0 - 0.6 * u * u);      // centre droops most
    float wave = sin(u * 7.0 + m * 5.0) * m * 6.0 * k;
    return float2(cx + (pos.x - cx) * pinch, pos.y - sag - wave);
}
