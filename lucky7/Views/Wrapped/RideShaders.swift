// Views/Wrapped/RideShaders.swift
// The prototype's shaders (page.html), in Metal. Compiled when Wrapped opens, so nobody
// needs Xcode's separate Metal toolchain just to build the app.
// v always runs from 0,0 at the bottom left to 1,1 at the top right, like in the prototype.

import simd

/// Same layout as `World` in the shader.
nonisolated struct RideWorldUniforms {
    var eye = SIMD4<Float>()
    var uv = SIMD4<Float>(0, 0, 1, 1)
    var size = SIMD2<Float>()
    var amount: Float = 1
    var front: Float = 0
    var mode: Int32 = 0
    var slice: Int32 = 0
    var buildings: Int32 = 0
    var pad: Int32 = 0
}

/// Same layout as `Corner` in the shader.
nonisolated struct RideCorner {
    var clip: SIMD4<Float>
    var world: SIMD4<Float>
}

/// Same layout as `Final` in the shader.
nonisolated struct RideFinalUniforms {
    var centre = SIMD2<Float>(0.5, 0.64)
    var time: Float = 0
    var led: Float = 0.3
    var speed: Float = 0
    var dim: Float = 1
    var bloom: Float = 1
    var scrim: Float = 0
}

/// Same layout as `Dots` in the shader.
nonisolated struct RideDotsUniforms {
    var colours: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    var middle: SIMD2<Float>
    var time: Float
    var strength: Float
    var navy: Float
    var pad: Float = 0
}

nonisolated enum RideShaders {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    constexpr sampler smp(filter::linear, mip_filter::linear, address::clamp_to_edge, max_anisotropy(8));

    struct Full { float4 pos [[position]]; float2 v; };

    static float4 at(texture2d<float> t, float2 v) { return t.sample(smp, float2(v.x, 1 - v.y)); }
    // like smoothstep, but a may be bigger than b
    static float ss(float a, float b, float x) { float t = saturate((x - a) / (b - a)); return t * t * (3 - 2 * t); }
    static float hash(float2 p) { return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453); }

    vertex Full full(uint i [[vertex_id]]) {
        const float2 p[3] = { {-1, -1}, {3, -1}, {-1, 3} };
        Full o; o.pos = float4(p[i], 0, 1); o.v = p[i] * 0.5 + 0.5; return o;
    }

    // ---- the ride frame itself. lift moves it up, for the phone scene ----
    fragment float4 rideCopy(Full in [[stage_in]], texture2d<float> a [[texture(0)]], constant float &lift [[buffer(0)]]) {
        float2 u = float2(in.v.x, in.v.y - lift);
        return float4(at(a, max(u, 0)).rgb * (lift > 0 ? ss(-0.02, 0.12, u.y) : 1), 1);
    }

    // ---- darkens the headlight spot on the road, so the road text can be read ----
    fragment float4 rideBeam(Full in [[stage_in]], texture2d<float> a [[texture(0)]], texture2d<float> mask [[texture(1)]], constant float &amount [[buffer(0)]]) {
        float2 v = in.v;
        float3 b = at(a, v).rgb;
        float l = dot(b, float3(0.3, 0.5, 0.2)), k = (0.1 + max(l - 0.1, 0.0) * 0.2) / max(l, 0.1);
        float r = amount * ss(0.565, 0.5, v.y) * ss(0.22, 0.32, v.y) * (1 - ss(0.3, 0.5, abs(v.x - 0.5))) * (1 - at(mask, v).a);
        return float4(b * mix(1.0, k, r), 1);
    }

    // ---- a flat thing standing in the 3D world ----
    struct Corner { float4 clip; float4 world; };
    struct World { float4 eye; float4 uv; float2 size; float amount; float front; int mode; int slice; int buildings; int pad; };
    struct Flat { float4 pos [[position]]; float2 v; float d; float3 w; };

    vertex Flat flatVertex(uint i [[vertex_id]], constant Corner *corners [[buffer(0)]]) {
        const float2 q[4] = { {0, 0}, {1, 0}, {0, 1}, {1, 1} };
        const int c[4] = { 3, 2, 0, 1 };   // corners are top left, top right, bottom right, bottom left
        Flat o; o.pos = corners[c[i]].clip; o.v = q[i]; o.d = o.pos.w; o.w = corners[c[i]].world.xyz; return o;
    }

    // mode 0: paint on the road. mode 1: a session video. mode 2: the green sign
    fragment float4 flatFragment(Flat in [[stage_in]], texture2d_array<float> a [[texture(0)]], texture2d<float> bg [[texture(1)]], texture2d<float> mask [[texture(2)]],
                                 constant World &u [[buffer(0)]], constant float4 *lo [[buffer(1)]], constant float4 *hi [[buffer(2)]]) {
        float2 v = in.v, s = float2(in.pos.x / u.size.x, 1 - in.pos.y / u.size.y);
        float2 uv = u.uv.xy + float2(v.x, 1 - v.y) * u.uv.zw;
        float4 t = a.sample(smp, uv, u.slice);
        float px = fwidth(v.x) * 72;
        if (u.mode == 0) {
            float worn = 0.82 + 0.18 * sin(v.x * 91 + sin(v.y * 47) * 3) * sin(v.y * 133 + v.x * 20);
            float3 b = at(bg, s).rgb;
            float cover = t.a * worn * (1 - at(mask, s).a) * ss(26, 9, in.d) * u.amount;
            float3 paint = float3(0.86, 0.93, 1) * (0.62 + 0.5 * dot(b, float3(0.4))) + b * 0.5;
            return float4(paint * cover, cover);
        }
        float3 c = t.rgb;
        float fog = 1 - exp(-in.d * 0.0085);
        if (u.mode == 1) {
            float2 g = fract(v * float2(72, 96)) - 0.5;
            float dots = mix(1.25 * ss(0.62, 0.3, length(g)), 1.0, ss(0.12, 0.4, px));
            c = pow(c, 1.18) * 1.12 * mix(1.0, dots, 0.55);
        }
        c = mix(c, float3(0.03, 0.09, 0.3), fog * (u.mode == 2 ? 0.25 : 0.6));
        float k = u.amount;
        if (u.buildings > 0) {
            // hidden when a building box is between the eye and this point
            float3 r = in.w - u.eye.xyz;
            for (int i = 0; i < u.buildings; i++) {
                float3 t0 = (lo[i].xyz - u.eye.xyz) / r, t1 = (hi[i].xyz - u.eye.xyz) / r, n = min(t0, t1), x = max(t0, t1);
                if (max(max(n.x, n.y), max(n.z, 0.0)) < min(min(x.x, x.y), min(x.z, 1.0))) discard_fragment();
            }
            // and where the ride isn't the colour of an empty window: a sign or lamp is in front
            float3 b = at(bg, s).rgb;
            k *= 1 - u.front * ss(0.1, 0.19, length(float2(b.g - b.r - 0.135, b.b - b.g - 0.25)));
        }
        return float4(c * k, k);
    }

    // ---- light bursts made of dots, behind the logo and the cards ----
    struct Dots { float4 c1; float4 c2; float4 c3; float2 mid; float t; float amp; float navy; float pad; };

    fragment float4 rideDots(Full in [[stage_in]], constant Dots &u [[buffer(0)]]) {
        float2 px = in.v * float2(402, 874);
        float cs = 5;
        float2 id = floor(px / cs), g = fract(px / cs) - 0.5, p = (id + 0.5) * cs, q = (p - u.mid) / 402;
        float r = length(q), a = atan2(q.y, q.x), ring = 0;
        for (int i = 0; i < 3; i++) {
            float R = fract(u.t * 0.11 + float(i) / 3) * 1.25;
            ring += ss(0.17, 0, abs(r - R)) * ss(1.25, 0.5, R) * ss(0, 0.2, R);
        }
        float ray = pow(0.5 + 0.5 * sin(a * 9 + sin(a * 4) * 2 + u.t * 0.25), 5) * ss(0.12, 0.6, r) * ss(1.35, 0.6, r);
        float w = 0.5 + 0.5 * sin(a * 2 + u.t * 0.3 + r * 3);
        float3 col = w < 0.5 ? mix(u.c1.rgb, u.c2.rgb, w * 2) : mix(u.c2.rgb, u.c3.rgb, w * 2 - 1);
        float I = (ring * 0.75 + ray * 0.8 + 0.05 * ss(1.2, 0.2, r)) * u.amp;
        I *= 0.75 + 0.25 * hash(id + floor(u.t * 3));
        float s = 0.1 + 0.42 * saturate(I), d = ss(s, s - 0.14, length(g));
        float3 navy = float3(0.006, 0.03, 0.12) * (1 - 0.45 * ss(0.2, 1.1, r)) + float3(0.02, 0.1, 0.32) * ss(0.26, 0.1, length(g)) * ss(1.2, 0.1, r);
        return float4(col * d * (0.12 + I * 1.15) + navy * u.navy * (1 - d * min(I, 1.0)), 1);
    }

    // ---- glow ----
    fragment float4 rideBright(Full in [[stage_in]], texture2d<float> a [[texture(0)]]) {
        float2 s = 1 / float2(a.get_width(), a.get_height());
        float3 c = 0;
        for (int i = 0; i < 4; i++) c += at(a, in.v + (float2(i & 1, i >> 1) * 2 - 1) * s).rgb;
        c *= 0.25;
        return float4(c * ss(0.45, 1, max(c.r, max(c.g, c.b))), 1);
    }

    fragment float4 rideBlur(Full in [[stage_in]], texture2d<float> a [[texture(0)]], constant float2 &d [[buffer(0)]]) {
        float3 s = 0; float w = 0;
        for (int i = -8; i <= 8; i++) { float f = i, k = exp(-f * f / 22); s += at(a, in.v + d * f).rgb * k; w += k; }
        return float4(s / w, 1);
    }

    fragment float4 rideRays(Full in [[stage_in]], texture2d<float> a [[texture(0)]], constant float2 &c [[buffer(0)]]) {
        float3 s = 0; float w = 0; float2 d = (c - in.v) * 0.72;
        for (int i = 0; i < 40; i++) { float f = float(i) / 40, k = pow(1 - f, 1.5); s += at(a, in.v + d * f).rgb * k; w += k; }
        return float4(s / w, 1);
    }

    // ---- titles, drawn into their own picture first so the LED dots can cover them ----
    struct Title { float4 rect; float alpha; };
    struct TitleOut { float4 pos [[position]]; float2 uv; float alpha [[flat]]; };

    vertex TitleOut titleVertex(uint i [[vertex_id]], constant Title &t [[buffer(0)]]) {
        const float2 q[4] = { {0, 0}, {1, 0}, {0, 1}, {1, 1} };
        float2 p = (t.rect.xy + q[i] * t.rect.zw) / float2(402, 874);
        TitleOut o; o.pos = float4(p.x * 2 - 1, 1 - p.y * 2, 0, 1); o.uv = q[i]; o.alpha = t.alpha; return o;
    }

    fragment float4 titleFragment(TitleOut in [[stage_in]], texture2d<float> a [[texture(0)]]) { return a.sample(smp, in.uv) * in.alpha; }

    // ---- everything together: speed blur, glow, colour, titles, LED dots, vignette ----
    struct Final { float2 c; float t; float led; float speed; float dim; float bloom; float scr; };

    static float3 split(texture2d<float> a, float2 u, float2 c) {
        float2 k = (u - c) * 0.0035 * length(u - c);
        return float3(at(a, u + k).r, at(a, u).g, at(a, u - k).b);
    }

    fragment float4 rideFinal(Full in [[stage_in]], texture2d<float> a [[texture(0)]], texture2d<float> b1 [[texture(1)]], texture2d<float> b2 [[texture(2)]],
                              texture2d<float> ry [[texture(3)]], texture2d<float> mask [[texture(4)]], texture2d<float> tx [[texture(5)]], constant Final &u [[buffer(0)]]) {
        float2 v = in.v, px = v * float2(402, 874), id = floor(px / 3), g = fract(px / 3) - 0.5;
        float3 col = split(a, v, u.c);
        float keep = u.speed > 0.001 ? at(mask, v).a : 0;
        float sp = u.speed * ss(0.1, 0.55, length((v - u.c) * float2(0.6, 1))) * (1 - keep);
        if (sp > 0.01) {
            float3 m = 0;
            for (int i = 0; i < 10; i++) { float f = (float(i) / 9 - 0.3) * sp * 0.085; m += split(a, v + (u.c - v) * f, u.c); }
            col = mix(col, m / 10, min(1.0, sp * 2));
        }
        float3 B = at(b1, v).rgb * 0.55 + at(b2, v).rgb * 0.75, R = at(ry, v).rgb;
        float line = 0.5 + 0.5 * sin(px.y * 6.28318 / 3);
        col += (B + R * 0.55) * u.bloom * mix(1.0, 0.72 + 0.5 * line, 0.75);
        col = mix(col, 0.72 + 0.28 * (1 - exp(-max(col - 0.72, 0.0) / 0.28)), step(0.72, col));
        float l = dot(col, float3(0.25, 0.6, 0.15));
        col = mix(float3(l), col, 1.16);
        col += float3(-0.004, 0.002, 0.026) * (1 - ss(0, 0.4, l));
        col = saturate(col);
        col = mix(col, col * col * (3 - 2 * col), 0.3);
        col *= 1 - u.scr * mix(mix(0.8, 0.47, saturate((1 - v.y) / 0.24)), 0.0, ss(0.24, 0.42, 1 - v.y));
        float4 T = at(tx, v);
        col = col * (1 - T.a) + T.rgb;
        float tl = max(T.r, max(T.g, T.b)), dt = ss(0.56, 0.34, length(g)), k = u.led * (1 - 0.5 * (1 - at(a, v).a));
        col *= mix(1.0, dt * 1.42 + 0.05, max(k * (0.35 + 0.65 * ss(0, 0.35, l)), 0.6 * ss(0.15, 0.7, tl)));
        float vg = ss(1.15, 0.35, length((v - 0.5) * float2(0.8, 1.15)));
        col *= mix(0.62, 1.0, vg) * u.dim;
        col += (fract(sin(dot(px + fract(u.t) * 91, float2(41.3, 289.1))) * 43758.5) - 0.5) * 0.018;
        return float4(col, 1);
    }
    """

    // MARK: - Banner

    /// On its own, so My Sessions doesn't have to compile the whole ride.
    static let banner = """
    #include <metal_stdlib>
    using namespace metal;

    struct Full { float4 pos [[position]]; float2 v; };
    static float ss(float a, float b, float x) { float t = saturate((x - a) / (b - a)); return t * t * (3 - 2 * t); }
    static float hash(float2 p) { return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453); }

    vertex Full full(uint i [[vertex_id]]) {
        const float2 p[3] = { {-1, -1}, {3, -1}, {-1, 3} };
        Full o; o.pos = float4(p[i], 0, 1); o.v = p[i] * 0.5 + 0.5; return o;
    }

    fragment float4 banner(Full in [[stage_in]], constant float &t [[buffer(0)]]) {
        float2 px = in.v * float2(354, 173), id = floor(px / 4), g = fract(px / 4) - 0.5, p = (id + 0.5) * 4;
        float2 q = (p - float2(250 + sin(t * 0.5) * 16, -34)) / 160;
        float r = length(q * float2(0.82, 1));
        float band = ss(0.34, 0, abs(r - (0.86 + 0.07 * sin(t * 0.8 + q.x * 3)))) + 0.5 * ss(0.22, 0, abs(r - (0.4 + 0.05 * sin(t))));
        float x = p.x / 366;
        float3 red = float3(0.88, 0.12, 0.2), orange = float3(1, 0.66, 0.05), green = float3(0.08, 0.82, 0.28);
        float3 c = x < 0.5 ? mix(red, orange, ss(0.2, 0.55, x)) : mix(orange, green, ss(0.55, 0.95, x));
        c = mix(c, float3(0.09, 0.5, 0.95), ss(0.7, 0.2, r) * 0.95);
        float I = band * (0.6 + 0.4 * sin(t * 1.3 + id.x * 0.21 - id.y * 0.33)) * (0.8 + 0.3 * hash(id + floor(t * 4)));
        I *= ss(0, 0.4, x + 0.48);
        float s = clamp(I * 0.62, 0.0, 0.56), m = max(abs(g.x), abs(g.y)) * 0.5 + length(g) * 0.5;
        return float4(c * ss(s, s - 0.12, m) * (0.35 + I), 1);
    }
    """
}
