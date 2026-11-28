// Exhaust plumes (track P2 owns this module): the ray march of the
// clusters' proxies into R6's volumes layer, the impostors of small plumes
// and the SPS extension's glow. The field is PlumeLook's PlumeMember.sample
// (OrbitScene), line by line, plus the turbulence; radiance is linear light
// times FrameUniforms.exposure.x (R1), held below 6e4 (R6).
let plumeShaderSource = #"""
// ------------------------------------------------------------------ plumes ---

struct PlumeFrame {
    float4 wienK;       // rgb: the blackbody's c0 per channel (exp(c0 + c1/T + c2/T²) cd/m²), w: march steps
    float4 wienA;       // rgb: c1 (K), w: the turbulence clock (s)
    float4 sun;         // xyz: unit to the Sun (world), w: 1 with the clouds' layer bound
    float4 sunLight;    // rgb: the Sun's lux at the plumes, w: 1 to take R4's shadow
    float4 ambient;     // rgb: the mean radiance where R3's probe is not drawn (cd/m², not pre-exposed)
    float4 params;      // x: frame index, y: 1 with aerial perspective, z: a half-res texel's angle (rad)
    float4 wienC;       // rgb: c2 (K²)
    float4 flow;        // the turbulence: x the shutter (s), y where the far field is self-similar (core lengths),
                        // z one over the noise's standard deviation, w eddies per tile
    float4 flowRates;   // x: u'/ΔU in the shear layer, y: self-similar, z: the decay's rate, w: the fade's integral
    float4 flowRates2;  // x: the noise's integral length over its cell, y: the ice's ramp, zw: the Lagrangian
                        // times' first station and spacing (core lengths)
    float4 lagrangian;  // the Lagrangian integral time over L/u' at the four stations
    float4 jet[16];     // where the jet's mean is j/15 of its centreline's: x the fluctuation's threshold, y the
                        // next station's less it, z its r.m.s. over the mean, w the next's less it
                        // (JetFluctuations.thresholds, .spreads)
    float4 layers[40];  // its bands' layers, two a band: x the phase in its life, yzw its offset (tiles)
    float4 vertical;    // xyz: the local vertical (world, unit), the mixing jets' smoke's ambient axis
};

struct PlumeCluster {
    float4 origin;      // xyz: camera-relative, on the exits' plane, w: rings
    float4 axis;        // xyz: unit, w: first member
    float4 u;           // xyz: unit across, w: members
    float4 v;           // xyz: unit across, w: the vessel's sunlit share
    float4 rings[4];    // (x, r) pairs along the axis
    float4 light;       // xyz: the cluster light's centre, w: its length
    float4 lightAxis;   // xyz: its axis, w: its radius
    float4 lightColor;  // rgb: its intensity (cd)
    float4 reserved[4];
};

struct PlumeMember {
    float4 exit;        // xyz camera-relative, w: exit radius
    float4 axis;        // xyz unit, w: length
    float4 shape;       // growth, shape length, far spread, core length
    float4 simons;      // vacuum blend, exponent, limiting angle, source offset
    float4 gas;         // extinction, albedo, core temperature, expansion cooling
    float4 flame;       // temperature, start, ambient temperature, afterburning
    float4 sheath;      // extinction, thickness, length, soot burn-out
    float4 sheathLight; // rgb: the film's blackbody, w: the radius' offset (merged)
    float4 particles;   // extinction, albedo, temperature, cooling length
    float4 particles2;  // angle, source offset, onset, phase g
    float4 structure;   // cell length, cells, strength, upstream
    float4 base;        // rgb: the base's blackbody, w: extinction
    float4 disk;        // distance, radius, extinction, the air's confinement
    float4 diskLight;   // rgb: the disk's blackbody, w: the density's scale (merged)
    float4 noise;       // eddy size at the lip (m), its growth, the fluctuations' share, w: the seed offset's z
    float4 glow;        // rgb (cd/m²), w: length
    float4 extent;      // x: tan of the 1 % Simons angle (0 none), y: the particles', z: flame length (m), w: flame spread
    float4 bendDirection; // xyz: the bend's direction (unit, world; 0 none), w: the hand-over's fade's start
    float4 bendSpan;    // x: the x its stations span, y: where it fades out to its length (-1: its last 30 %),
                        // z: its largest offset, w: the hand-over's fade's end (-1: none)
    float4 bendNear;    // the centreline's offsets at x = span (k/7)², k 0-3
    float4 bendFar;     // k 4-7
    float4 flow;        // x: the exhaust's speed (m/s), y: the stream along it (m/s), zw: the seed offset's xy
    float4 condensate;  // rgb: the ice's scattering per channel over green's, w: the gas's density over the
                        // exit's where it begins (0: no ice, the boundary billows; -1: no ice, nor billows)
    float4 deckCentre;  // the ground it meets: xyz the opening's centre, w the deck's share of the flow
    float4 deckNormal;  // xyz the deck's normal, w the wall jet's reach (0: none)
    float4 deckAxis;    // xyz the opening's axis, w its half side
    float4 deckHeat;    // x the recovered core temperature (K), y the wall jet's thickness at the impact, z its growth
};

// The jet's radius at x (PlumeMember.radius).
inline float plume_jetRadius(const device PlumeMember &m, float x) {
    float re = m.exit.w, xp = max(x, 0.0);
    return max(re + m.sheathLight.w + m.shape.x * (1.0 - exp(-xp / max(m.shape.y, 1e-6)))
               + m.shape.z * max(0.0, xp - m.shape.w) + m.extent.w * max(0.0, xp - m.flame.y), 0.2 * re);
}

// The wall jet along the ground the member meets (PlumeImpingement.wallJet):
// p's equivalent free-jet x and r, and the deck's share; false where the
// free jet takes the sample.
inline bool plume_wallJet(const device PlumeMember &m, float3 p, float xFree, float rFree, thread float &x,
                          thread float &r, thread float &dilution) {
    if (m.deckNormal.w <= 0.0) { return false; }
    float3 n = m.deckNormal.xyz, dc = p - m.deckCentre.xyz;
    float z = dot(dc, n);
    float3 v = cross(n, m.deckAxis.xyz);
    if (z < 0.0 || max(abs(dot(dc, m.deckAxis.xyz)), abs(dot(dc, v))) <= m.deckAxis.w) { return false; }
    float h = dot(m.deckCentre.xyz - m.exit.xyz, n) / dot(m.axis.xyz, n);
    float3 d = p - (m.exit.xyz + m.axis.xyz * h);
    d -= n * dot(d, n);
    float rho = length(d);
    if (rho > m.deckNormal.w) { return false; }
    float xw = h + rho, big = plume_jetRadius(m, xw), delta = m.deckHeat.y + m.deckHeat.z * rho;
    float rw = z * big / delta;
    if (xFree < h && rw / big >= rFree / plume_jetRadius(m, xFree)) { return false; }
    x = xw;
    r = rw;
    dilution = min(1.0, big * big / (2.0 * max(rho, 1e-6) * delta));
    return true;
}

// The centreline's offset into the stream at x along the axis
// (PlumeBend.offset): between the stations linearly in √(x/span).
inline float plume_bendOffset(const device PlumeMember &m, float x) {
    float span = m.bendSpan.x;
    if (span <= 0.0 || x <= 0.0) { return 0.0; }
    float t = min(sqrt(x / span), 1.0) * 7.0;
    int i = min(int(t), 6);
    float f = t - float(i);
    // Stations i and i + 1 picked by selects, not a local array.
    float4 n = m.bendNear, g = m.bendFar;
    float4 lo = i < 3 ? n : float4(n.w, g.x, g.y, g.z);
    float4 hi = i < 3 ? float4(n.y, n.z, n.w, g.x) : float4(g.x, g.y, g.z, g.w);
    int j = i < 3 ? i : i - 3;
    float a = j == 0 ? lo.x : j == 1 ? lo.y : j == 2 ? lo.z : lo.w;
    float b = j == 0 ? hi.x : j == 1 ? hi.y : j == 2 ? hi.z : hi.w;
    return mix(a, b, f);
}

constant int PLUME_RINGS = 8;
constant int PLUME_SIDES = 24;

inline float plume_smoothstep(float a, float b, float x) {
    float t = clamp((x - a) / (b - a), 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}

inline float2 plume_ringDevice(const device PlumeCluster &c, int i) {
    float4 r = c.rings[i / 2];
    return (i & 1) == 0 ? r.xy : r.zw;
}

// A corner of the proxy's polygon: ring `ring` at side `side`.
inline float3 plume_proxyPoint(const device PlumeCluster &c, int ring, int side, float widen) {
    float2 xr = plume_ringDevice(c, ring);
    float phi = 2.0 * M_PI_F * float(side) / float(PLUME_SIDES);
    return c.origin.xyz + c.axis.xyz * xr.x + (c.u.xyz * cos(phi) + c.v.xyz * sin(phi)) * (xr.y * widen);
}

// A full radiator's luminance in linear Rec. 709 (cd/m²), PlumeLook.blackbody:
// per channel exp(c0 + c1/T + c2/T²).
inline float3 plume_blackbody(float t, constant PlumeFrame &pf) {
    if (t < 300.0) { return float3(0.0); }
    float u = 1.0 / t;
    return exp(pf.wienK.rgb + (pf.wienA.rgb + pf.wienC.rgb * u) * u);
}

// Henyey-Greenstein, normalised over the sphere.
inline float plume_phase(float cosTheta, float g) {
    float d = 1.0 + g * g - 2.0 * g * cosTheta;
    return (1.0 - g * g) / (4.0 * M_PI_F * d * sqrt(d));
}

// Interleaved gradient noise (Jimenez 2014), turned each frame.
inline float plume_jitter(float2 p, float frame) {
    p += 5.588238 * fmod(frame, 64.0);
    return fract(52.9829189 * fract(dot(p, float2(0.06711056, 0.00583715))));
}

// ------------------------------------------------------------ the proxy ---
// A solid of revolution about the cluster's axis, its polygon of
// PLUME_SIDES circumscribed about each ring, every edge's sides then both
// caps, counter-clockwise seen from outside; edges past the last ring
// collapse to a point.

struct PlumeProxyOut {
    float4 position [[position]];
    uint cluster [[flat]];
};

vertex PlumeProxyOut plume_proxy_vertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                                        const device PlumeCluster *clusters [[buffer(1)]],
                                        constant FrameUniforms &frame [[buffer(ORBIT_BUFFER_FRAME)]]) {
    const device PlumeCluster &c = clusters[iid];
    int rings = int(c.origin.w);
    float widen = 1.0 / cos(M_PI_F / float(PLUME_SIDES));
    int sideVerts = (PLUME_RINGS - 1) * PLUME_SIDES * 6;
    float3 p;
    int v = int(vid);
    float3 o = c.origin.xyz, a = c.axis.xyz;
    if (v < sideVerts) {
        int quad = v / 6, corner = v % 6;
        int edge = quad / PLUME_SIDES, side = quad % PLUME_SIDES;
        if (edge >= rings - 1) {
            p = o;
        } else {
            // (A, B, C), (A, C, D): A ring k at φi, B ring k at φi+1, C ring k+1 at φi+1, D ring k+1 at φi.
            int ringOf[6] = {0, 0, 1, 0, 1, 1};
            int sideOf[6] = {0, 1, 1, 0, 1, 0};
            p = plume_proxyPoint(c, edge + ringOf[corner], side + sideOf[corner], widen);
        }
    } else {
        int k = v - sideVerts;
        int cap = k / (PLUME_SIDES * 3), tri = (k % (PLUME_SIDES * 3)) / 3, corner = k % 3;
        int ring = cap == 0 ? 0 : max(rings - 1, 0);
        float2 xr = plume_ringDevice(c, ring);
        if (corner == 0) {
            p = o + a * xr.x;
        } else {
            // Start cap: (centre, φi+1, φi); end cap: (centre, φi, φi+1).
            bool next = (cap == 0) == (corner == 1);
            p = plume_proxyPoint(c, ring, tri + (next ? 1 : 0), widen);
        }
    }
    PlumeProxyOut out;
    out.position = frame.viewProjection * float4(p, 1.0);
    out.cluster = iid;
    return out;
}

// The interval of t over which o + t d lies inside the cone r <= a + b x
// on its nappe a + b x >= 0 (x along the axis), in the axis' frame: x(t) =
// ox + t dx, the perpendicular part o + t d. Empty as (1, 0).
inline float2 plume_coneInterval(float ox, float dx, float3 op, float3 dp, float a, float b) {
    const float big = 1e30;
    float k = a + b * ox, kd = b * dx;
    float A = kd * kd - dot(dp, dp), B = 2.0 * (kd * k - dot(op, dp)), C = k * k - dot(op, op);
    // The nappe: a + b x(t) >= 0.
    float2 nappe = float2(-big, big);
    if (abs(kd) > 1e-12) {
        float th = -k / kd;
        nappe = kd > 0.0 ? float2(th, big) : float2(-big, th);
    } else if (k < 0.0) {
        return float2(1.0, 0.0);
    }
    float2 inside;
    if (abs(A) < 1e-12) {
        if (abs(B) < 1e-12) {
            inside = C >= 0.0 ? float2(-big, big) : float2(1.0, 0.0);
        } else {
            float t = -C / B;
            inside = B > 0.0 ? float2(t, big) : float2(-big, t);
        }
    } else {
        float disc = B * B - 4.0 * A * C;
        if (A < 0.0) {
            if (disc < 0.0) { return float2(1.0, 0.0); }
            float q = sqrt(disc);
            float t0 = (-B + q) / (2.0 * A), t1 = (-B - q) / (2.0 * A);
            inside = float2(min(t0, t1), max(t0, t1));
        } else {
            if (disc <= 0.0) {
                inside = float2(-big, big);
            } else {
                float q = sqrt(disc);
                float t0 = (-B - q) / (2.0 * A), t1 = (-B + q) / (2.0 * A);
                // Two pieces, one on each nappe: the nappe picks one.
                inside = nappe.x > -big ? float2(t1, big) : float2(-big, t0);
            }
        }
    }
    return float2(max(inside.x, nappe.x), min(inside.y, nappe.y));
}

// ------------------------------------------------------------- the field ---
// One member's absorption, scattering, emission (cd/m³) and the scattering
// weighted by its phase's g, at camera-relative p; PlumeMember.sample.

struct PlumeSample {
    float absorption;
    float scattering;
    float3 emission;
    float g;            // scattering-weighted asymmetry
    float3 tinted;      // the scattering per channel (ice scatters blue more; the rest grey)
};

inline void plume_add(thread PlumeSample &s, float sigma0, float albedo, float3 light, float scale,
                      float3 tint = float3(1.0)) {
    float sigma = sigma0 * scale;
    if (sigma <= 0.0) { return; }
    float a = sigma * (1.0 - albedo);
    s.absorption += a;
    s.scattering += sigma * albedo;
    s.tinted += sigma * albedo * tint;
    s.emission += a * light;
}

// ------------------------------------------------------- the turbulence ---
// PlumeTurbulence: flow noise in the jet's own terms. Eddies born at the lip
// at ℓ0, growing with the mixing layer (ℓ = ℓ0 + k x; along the axis the
// noise is laid out in eddies, s = ln(1 + k x/ℓ0)/k), carried at the local
// mean speed (the stream's plus the jet's excess: a top hat in the
// potential core, a Gaussian of half-width R/2 outside it, uniform in a free
// expansion), decaying as a jet's turbulence does (a Lagrangian integral
// time of a few L/u', from the shear layer about the core to the self-similar
// far field). Each octave band of lifetimes holds two layers of the
// volume noise, cross-faded half a life apart and re-seeded at each birth by
// a hash of the band's cycle (the CPU's, PlumeFrame.layers) offset by the
// cluster's seed; a sample blends the two bands about its own lifetime,
// keeping the variance. The shutter's average keeps less of the noise where
// the flow is fast, and streaks it along the flow.

// PlumeTurbulence.basis: the rotation off the texture's lattice (rows).
constant float3 PLUME_NOISE_BASIS[3] = {
    float3(0.584199530, -0.609737127, 0.535659916),
    float3(0.751791527, 0.655226729, -0.074077211),
    float3(-0.305811069, 0.445980458, 0.841178353)};


// The early reject's radius at x (PlumeMember.fieldExtent downstream of the
// exit), R the radius there.
inline float plume_reach(const device PlumeMember &m, float x, float R) {
    float re = m.exit.w, de = 2.0 * re;
    float e = x < 0.0 ? 1.6 * re : 1.55 * R;
    if (x >= 0.0) {
        if (m.extent.x > 0.0) { e = max(e, (x + m.simons.w) * m.extent.x); }
        if (m.extent.y > 0.0) { e = max(e, (x + m.particles2.y) * m.extent.y); }
        if (m.disk.z > 0.0 && abs(x - m.disk.x) < m.disk.y + de) { e = max(e, 1.1 * m.disk.y); }
    }
    return e;
}

// The flow that carries the noise (PlumeTurbulence.Flow): x along the jet,
// the share of its excess speed there, the stream along it and the excess
// over it at the exit (m/s), the potential core (m), the lip's eddies (m)
// and their growth.
struct PlumeFlow {
    float x, profile, coflow, excess, core, l0, k;
};

inline PlumeFlow plume_mixFlow(PlumeFlow a, PlumeFlow b, float w) {
    PlumeFlow f;
    f.x = mix(a.x, b.x, w);
    f.profile = mix(a.profile, b.profile, w);
    f.coflow = mix(a.coflow, b.coflow, w);
    f.excess = mix(a.excess, b.excess, w);
    f.core = mix(a.core, b.core, w);
    f.l0 = mix(a.l0, b.l0, w);
    f.k = mix(a.k, b.k, w);
    return f;
}

// Member m's flow x along it and r off its bent centreline, R its radius
// there.
inline PlumeFlow plume_flowAt(const device PlumeMember &m, float x, float r, float big) {
    PlumeFlow f;
    float re = m.exit.w, core = m.shape.w;
    float rc = re * max(0.0, 1.0 - x / max(core, 1e-6));
    float eta = max(r - rc, 0.0) / max(big - rc, 0.05 * re);
    float gauss = exp(-2.7725887 * eta * eta);
    f.x = x;
    f.profile = gauss + (1.0 - gauss) * m.simons.x;
    f.coflow = m.flow.y;
    f.excess = m.flow.x - m.flow.y;
    f.core = core;
    f.l0 = max(m.noise.x, 1e-4);
    f.k = m.noise.y;
    return f;
}

// Member m's flow at p, and whether its field reaches p
// (PlumeTurbulence.flow, .reaches): in its wall jet on the deck, the
// equivalent free jet's.
inline bool plume_memberFlow(const device PlumeMember &m, float3 p, thread PlumeFlow &f) {
    float3 d = p - m.exit.xyz;
    float x = dot(d, m.axis.xyz);
    float xw = 0.0, rw = 0.0, dilution = 1.0;
    if (m.deckNormal.w > 0.0 && plume_wallJet(m, p, x, length(d - m.axis.xyz * x), xw, rw, dilution)) {
        float big = plume_jetRadius(m, xw);
        if (rw > plume_reach(m, xw, big)) { return false; }
        f = plume_flowAt(m, xw, rw, big);
        return true;
    }
    if (x < 0.0 || x > m.axis.w) { return false; }
    float r = length(d - m.axis.xyz * x - m.bendDirection.xyz * plume_bendOffset(m, x));
    float big = plume_jetRadius(m, x);
    if (r > plume_reach(m, x, big)) { return false; }
    f = plume_flowAt(m, x, r, big);
    return true;
}

// The sample as the member asking for the noise holds it: its index in the
// cluster (count: the merged one), its x, r and radius there.
struct PlumeAsking {
    int k;
    float x, r, big;
};

// A cluster's flow at p (PlumeTurbulence.flow): the member whose axis
// passes nearest, bent as the first's is there (PlumeTurbulence.nearest),
// where it reaches p, mixed into the merged far field's (members[first +
// count]) by wm, the merge's window.
inline bool plume_clusterFlow(const device PlumeMember *members, int first_, int count, float wm, float3 p,
                              PlumeAsking asking, thread PlumeFlow &f) {
    PlumeFlow best;
    bool found = false;
    if (wm < 1.0) {
        int nearest = 0;
        float xn = 0.0, rn2 = 0.0;
        if (count > 1) {
            const device PlumeMember &m0 = members[first_];
            float x0 = max(dot(p - m0.exit.xyz, m0.axis.xyz), 0.0);
            float3 q = p - m0.bendDirection.xyz * plume_bendOffset(m0, x0);
            rn2 = INFINITY;
            for (int k = 0; k < count; k++) {
                const device PlumeMember &mk = members[first_ + k];
                float3 d = q - mk.exit.xyz;
                float x = dot(d, mk.axis.xyz);
                float3 e = d - mk.axis.xyz * x;
                float dd = dot(e, e);
                // Of the members p lies along.
                if (x >= 0.0 && x <= mk.axis.w && dd < rn2) {
                    rn2 = dd;
                    nearest = k;
                    xn = x;
                }
            }
        }
        if (nearest == asking.k) {
            // The member asking holds the sample already.
            best = plume_flowAt(members[first_ + nearest], asking.x, asking.r, asking.big);
            found = true;
        } else if (count > 1 && members[first_ + nearest].deckNormal.w <= 0.0) {
            const device PlumeMember &mn = members[first_ + nearest];
            float big = plume_jetRadius(mn, max(xn, 0.0)), rn = sqrt(rn2);
            found = rn2 < INFINITY && rn <= plume_reach(mn, xn, big);
            if (found) { best = plume_flowAt(mn, xn, rn, big); }
        } else {
            // A lone member, or one meeting the deck (its wall jet's own
            // geometry).
            found = plume_memberFlow(members[first_ + nearest], p, best);
        }
        // Where the nearest does not reach p (an engine tailing off among
        // full ones), the member asking's flow, or the first that reaches.
        if (!found && asking.k >= 0 && asking.k < count) {
            best = plume_flowAt(members[first_ + asking.k], asking.x, asking.r, asking.big);
            found = true;
        }
        for (int k = 0; k < count && !found; k++) { found = plume_memberFlow(members[first_ + k], p, best); }
    }
    PlumeFlow far;
    bool farFound = false;
    if (wm > 0.0) {
        if (asking.k == count) {
            far = plume_flowAt(members[first_ + count], asking.x, asking.r, asking.big);
            farFound = true;
        } else {
            farFound = plume_memberFlow(members[first_ + count], p, far);
        }
    }
    if (farFound) {
        f = found ? plume_mixFlow(best, far, wm) : far;
        return true;
    }
    f = best;
    return found;
}

// The intensity u'/ΔU and the Lagrangian integral time over L/u' at xi core
// lengths down the jet (PlumeTurbulence.intensity, .lagrangianTime).
inline float plume_intensity(float xi, constant PlumeFrame &pf) {
    return mix(pf.flowRates.x, pf.flowRates.y, clamp((xi - 1.0) / (pf.flow.y - 1.0), 0.0, 1.0));
}

inline float plume_lagrangian(float xi, constant PlumeFrame &pf) {
    float t = clamp((xi - pf.flowRates2.z) / pf.flowRates2.w, 0.0, 3.0);
    float4 l = pf.lagrangian;
    return t < 1.0 ? mix(l.x, l.y, t) : t < 2.0 ? mix(l.y, l.z, t - 1.0) : mix(l.z, l.w, t - 2.0);
}

// The turbulence at camera-relative p in a cluster whose first member is
// `m` (the noise's frame), carried by the cluster's flow there
// (PlumeTurbulence.field): x the noise, of zero mean and unit variance, y
// the depth the shutter's average keeps of it.
inline float2 plume_noise(const device PlumeMember &m, PlumeFlow f, float3 p, constant PlumeFrame &pf,
                          texture3d<float> noise, sampler ns) {
    float3 d = p - m.exit.xyz;
    float x = max(dot(d, m.axis.xyz), 0.0);
    d -= m.bendDirection.xyz * plume_bendOffset(m, x);
    float3 perp = d - m.axis.xyz * x;
    float l0 = max(m.noise.x, 1e-4), k = m.noise.y;
    float l = l0 + k * x;
    float xf = f.x, core = max(f.core, 1e-6), xi = xf / core;
    float excess = f.excess * min(1.0, core / max(xf, 1e-3));
    float e = f.excess * f.profile;
    float lf = f.l0 + f.k * xf;
    // Integral lengths the flow sweeps past here a second, at its speed
    // here (the camera rides with the vessel).
    float sweep = abs(f.coflow + excess * f.profile) / (pf.flowRates2.x * lf);
    float intensity = plume_intensity(xi, pf);
    float tau = lf / max(intensity * abs(excess), 0.5);
    float lagrangian = plume_lagrangian(xi, pf);
    float b = clamp(log2(lagrangian * pf.flowRates2.x / pf.flowRates.w * tau * 8192.0), 0.0, 18.999);
    // The streak's rate over a band's life, the self-similar mixing
    // layer's middle (PlumeTurbulence.streakRate).
    float streakRate = 0.5 * pf.lagrangian.w / (pf.flowRates.w * pf.flowRates.y);
    int j0 = int(b);
    // The next band blends in over the octave's middle 30 %
    // (PlumeTurbulence.blend): most samples read one band.
    float beta = plume_smoothstep(0.35, 0.65, b - float(j0));
    // The noise's frame, off the texture's lattice, in tiles; the cluster's
    // seed's offset.
    float3 across = float3(dot(PLUME_NOISE_BASIS[0], perp), dot(PLUME_NOISE_BASIS[1], perp),
                           dot(PLUME_NOISE_BASIS[2], perp)) / (l * pf.flow.w);
    float3 along = float3(dot(PLUME_NOISE_BASIS[0], m.axis.xyz), dot(PLUME_NOISE_BASIS[1], m.axis.xyz),
                          dot(PLUME_NOISE_BASIS[2], m.axis.xyz)) / pf.flow.w;
    float3 seedOffset = float3(m.flow.z, m.flow.w, m.noise.w);
    float total = 0.0, weight = 0.0, depths = 0.0;
    for (int i = 0; i < 2; i++) {
        float wb = i == 0 ? 1.0 - beta : beta;
        if (wb <= 1e-3) { continue; }
        int band = j0 + i;
        float life = exp2(float(band) - 13.0);
        // The shutter's average (PlumeTurbulence.shutterAverage).
        float depth = rsqrt(1.0 + pf.flow.x * (sweep + pf.flowRates.z / life) / 2.0);
        float stretch = 1.0 + streakRate * min(pf.flow.x, pf.flowRates.w * life) / life;
        for (int layer = 0; layer < 2; layer++) {
            float4 lay = pf.layers[2 * band + layer];
            float w = wb * (1.0 - abs(2.0 * lay.x - 1.0));
            float age = lay.x * life;
            // Laid out where the flow carried it from since the layer's birth
            // (PlumeTurbulence.Flow.carriedFrom: a midpoint step back), at
            // most half-way back to the exit by its death
            // (PlumeTurbulence.carryLimit times its phase).
            float mid = xf - 0.5 * age * (f.coflow + e * min(1.0, core / max(xf, 1e-3)));
            float from = x - min(age * (f.coflow + e * min(1.0, core / max(mid, 1e-3))), 0.5 * x * lay.x);
            float s = k > 1e-5 ? log(1.0 + k * from / l0) / k : from / l0;
            float4 t = noise.sample(ns, across + along * (s / stretch) + lay.yzw + seedOffset);
            float n = 2.0 * (layer == 0 ? t.r : t.g) - 1.0;
            total += w * n;
            weight += w * w;
            depths += w * w * depth * depth;
        }
    }
    float norm = max(weight, 1e-12);
    return float2(pf.flow.z * total * rsqrt(norm), sqrt(depths / norm));
}

// The sample's turbulence, evaluated once, when a member first needs it,
// on the cluster's flow there.
struct PlumeNoiseAt {
    const device PlumeMember *members;
    int first, count;
    float wm;
    bool done;
    float2 value;
};

// The noise (x) and the shutter's depth (y), (0, 0) where no member's flow
// reaches p.
inline float2 plume_noiseAt(thread PlumeNoiseAt &n, PlumeAsking asking, float3 p, constant PlumeFrame &pf,
                            texture3d<float> noise, sampler ns) {
    if (!n.done) {
        PlumeFlow f;
        n.value = plume_clusterFlow(n.members, n.first, n.count, n.wm, p, asking, f)
            ? plume_noise(n.members[n.first], f, p, pf, noise, ns) : float2(0.0);
        n.done = true;
    }
    return n.value;
}

// ----------------------------------------------------- the fluctuations ---
// JetFluctuations: the exhaust's share fluctuates about its mean as a
// rectified Gaussian of the noise, (n - t)+ / E[(n - t)+], its threshold t
// set by the r.m.s. Dowling and Dimotakis (1990) measured where the mean has
// fallen to its share of the centreline's (PlumeFrame.thresholds): 1 + 0.24 n
// on the axis, an intermittent edge where the mean is thin; its mean is the
// mean field's. None in the potential core or within a ballooned plume's
// boundary, which billows.

// Abramowitz and Stegun 7.1.26's polynomial at |z|: the unit normal's tail
// Φ(-|z|) is half of it times e^(-z²/2).
inline float plume_normalTail(float z) {
    float t = 1.0 / (1.0 + 0.3275911 * 0.70710678 * abs(z));
    return ((((1.061405429 * t - 1.453152027) * t + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t;
}

// E[(n - t)+] for a unit normal n (JetFluctuations.positivePart): φ(t) and
// Φ(-t) (Abramowitz and Stegun 7.1.26) share one exponential.
inline float plume_positivePart(float t) {
    float e = exp(-0.5 * t * t), tail = 0.5 * plume_normalTail(t) * e;
    float upper = t >= 0.0 ? tail : 1.0 - tail;     // Φ(-t)
    return max(0.39894228 * e - t * upper, 1e-12);
}

// The jet's threshold, and the fluctuation's r.m.s. over the mean, where its
// mean is g of the centreline's (JetFluctuations.threshold(meanShare:),
// .spread(meanShare:)): linear in the table.
inline float2 plume_threshold(float g, constant PlumeFrame &pf) {
    float s = clamp(g, 0.0, 1.0) * 15.0;
    int i = min(int(s), 14);
    float f = s - float(i);
    float4 e = pf.jet[i];
    return float2(e.x + e.y * f, e.z + e.w * f);
}

// E[(n - t)+] over the jet's thresholds (t ≤ 0.7) without an exponential
// (JetFluctuations.positivePartApproximation): -t below -2.6 (within
// 0.06 %), else a polynomial of degree 7 (within 5e-5).
inline float plume_positivePartJet(float t) {
    if (t < -2.6) { return -t; }
    float x = (2.0 * min(t, 0.7) + 1.9) / 3.3;
    return ((((((0.009232227 * x - 0.005121836) * x - 0.05182828) * x - 0.010591066) * x + 0.18120124) * x
             + 0.346270441) * x - 1.36783254) * x + 1.041547268;
}

// The factor on the mean, weighted by `strength` (JetFluctuations.factor),
// E[(n - t)+] given.
inline float plume_factor(float n, float t, float strength, float positive) {
    return 1.0 + strength * (max(n - t, 0.0) / positive - 1.0);
}

// How mixed the jet is at x, r (JetFluctuations.mixedness), R its radius.
inline float plume_mixedness(const device PlumeMember &m, float x, float r, float big, constant PlumeFrame &pf) {
    float core = max(m.shape.w, 1e-6), re = m.exit.w;
    float rc = re * max(0.0, 1.0 - x / core);
    float eta = max(r - rc, 0.0) / max(big - rc, 0.05 * re);
    float lateral = plume_smoothstep(0.0, 0.5, eta);
    float axial = clamp((x / core - 1.0) / (pf.flow.y - 1.0), 0.0, 1.0);
    return 1.0 - (1.0 - lateral) * (1.0 - axial);
}

// One member's field at p, added to s. MODE 2: every fluctuation; 1: only a
// ballooned kerosene plume's billowing boundary (a cluster none of whose
// members has a mixing jet: the S-IC's F-1s at burnout); 0: the mean alone
// (an ice fan, a solid motor's smoke, a glow in vacuum). The march's three
// variants compile the rest out.
template <int MODE>
inline void plume_member_t(thread PlumeSample &s, const device PlumeMember &m, int index, float3 p,
                           constant PlumeFrame &pf, thread PlumeNoiseAt &na, texture3d<float> noise, sampler ns,
                           thread float4 &columns, float3 sunDir, float3 horizontal) {
    float3 d = p - m.exit.xyz;
    float x = dot(d, m.axis.xyz);
    float upstream = m.structure.w, length_ = m.axis.w;
    // In the wall jet along the ground it meets, the equivalent free jet's
    // x and r, scaled by the deck's share of the flow.
    float xw = 0.0, rw = 0.0, wallDilution = 1.0;
    bool wall = m.deckNormal.w > 0.0
        && plume_wallJet(m, p, x, length(d - m.axis.xyz * x), xw, rw, wallDilution);
    if (!wall && (x < -upstream || x > length_)) { return; }
    // r from the centreline bent into the stream.
    float3 radial = d - m.axis.xyz * x - m.bendDirection.xyz * plume_bendOffset(m, x);
    float r = length(radial);
    if (wall) {
        x = xw;
        r = rw;
        radial = m.deckNormal.xyz * rw;
    }
    float re = m.exit.w, de = 2.0 * re;
    float xp = max(x, 0.0);
    float R = plume_jetRadius(m, xp);
    float k = m.diskLight.w * (wall ? m.deckCentre.w * wallDilution : 1.0);
    // The early reject: PlumeMember.extent.
    if (r > plume_reach(m, x, R)) { return; }

    float g0 = s.scattering;
    float before = s.absorption + s.scattering;
    // The base's recirculation, upstream of the exit too.
    if (m.base.w > 0.0 && x < 0.4 * de) {
        float mb = (1.0 - plume_smoothstep(0.6, 1.0, r / (1.6 * re))) * plume_smoothstep(-upstream, -0.5 * upstream, x)
            * (1.0 - plume_smoothstep(0.0, 0.4 * de, x));
        plume_add(s, m.base.w * mb, 0.0, m.base.rgb, k);
    }
    if (x >= 0.0) {
        float q = r / R;
        float w = clamp(0.06 + 0.45 * x / (x + 6.0 * de), 0.06, 0.5);
        float pc = 1.0 - plume_smoothstep(1.0 - w, 1.0 + w, q);
        float v = m.simons.x;
        // The free expansion's field is cut at the jet's boundary as much as
        // the air confines it.
        float cut = plume_smoothstep(1.0, 1.5, q);
        float confine = 1.0 - m.disk.w * cut, meanConfine = confine;
        // The fluctuations (JetFluctuations): the jet's mixed fluid by its
        // factor, a ballooned plume's boundary billowing; the noise is read
        // only where one of them is, faded out where the eddies are under a
        // few texels across (TurbulenceSpectrum's cut-off).
        float jet = 1.0, spread = 0.0, drawn = m.noise.z, jetT = 0.0, jetS = 0.0, jetMu = 1.0;
        if (MODE > 0 && drawn > 0.0) {
            // The jet's mixing, faded out as the free expansion takes the
            // field over (JetFluctuations.jetShare).
            float a = MODE == 2 && v < 0.95
                ? plume_mixedness(m, x, r, R, pf) * (1.0 - plume_smoothstep(0.85, 0.95, v)) : 0.0;
            // (Not a clear exhaust's ice fan, nor a solid's smoke: JetFluctuations.billows.)
            bool billow = v > 0.0 && m.disk.w > 0.0 && m.condensate.w == 0.0 && cut > 0.0 && cut < 1.0;
            if (a > 0.0 || billow) {
                float eddy = m.noise.x + m.noise.y * x;
                float footprint = length(p) * pf.params.z;
                drawn *= plume_smoothstep(1.5, 4.0, eddy / max(footprint, 1e-6));
                if (drawn > 0.0) {
                    float2 nd = plume_noiseAt(na, PlumeAsking{index, x, r, R}, p, pf, noise, ns);
                    drawn *= nd.y;
                    if (MODE == 2 && a > 0.0 && drawn > 0.0) {
                        float2 th = plume_threshold(pc, pf);
                        jetT = th.x;
                        jetS = a * drawn;
                        jetMu = plume_positivePartJet(th.x);
                        jet = plume_factor(nd.x, th.x, jetS, jetMu);
                        spread = jetS * th.y;
                    }
                    if (billow && drawn > 0.0) {
                        // The expansion's gas is there the boundary's share of the time.
                        float gamma = 1.0 - cut, gc = clamp(gamma, 1e-4, 1.0 - 1e-4);
                        float tb = log((1.0 - gc) / gc) / 1.702;
                        confine = 1.0 - m.disk.w + m.disk.w * gamma * plume_factor(nd.x, tb, drawn, plume_positivePart(tb));
                    }
                }
            }
        }
        float simons = 0.0, dilution = (re / R) * (re / R);
        if (v > 0.0) {
            // The free expansion's field (Simons).
            float theta = atan2(r, x + m.simons.w);
            float lim = m.simons.z;
            simons = theta < lim ? pow(max(cos(0.5 * M_PI_F * theta / lim), 0.0), m.simons.y) : 0.0;
            float d2 = (x + m.simons.w) * (x + m.simons.w) + r * r;
            dilution = dilution * (1.0 - v) + m.simons.w * m.simons.w / max(d2, 1e-9) * v;
        }
        float pcf = pc * jet;
        float profile = mix(pcf, simons * confine, v);
        float meanProfile = mix(pc, simons * meanConfine, v);
        float fadeFrom = m.bendSpan.y >= 0.0 ? m.bendSpan.y : 0.7 * length_;
        float fade = fadeFrom < length_ ? 1.0 - plume_smoothstep(fadeFrom, length_, x) : 1.0;
        // The hand-over to P4's trail: a linear ramp, as the trail's puffs fade
        // in (LR5), so that the two sum to one.
        if (m.bendSpan.w > 0.0) { fade *= 1.0 - clamp((x - m.bendDirection.w) / max(m.bendSpan.w - m.bendDirection.w, 1e-6), 0.0, 1.0); }
        float rho = profile * dilution * fade;
        float mixing = x > m.shape.w ? m.shape.w / x : 1.0;
        float cells = 1.0;
        if (m.structure.x > 0.0 && x < m.structure.y * m.structure.x) {
            cells += m.structure.z * cos(2.0 * M_PI_F * x / m.structure.x) * exp(-x / max(m.structure.y * m.structure.x, 1e-6));
        }
        // The gas: the core, and the afterburning flame in the mixing layer.
        if (m.gas.x > 0.0) {
            float ta = m.flame.z;
            // A wall jet's core recovers most of its total temperature.
            float tCore = ta + ((wall ? m.deckHeat.x : m.gas.z) - ta) * mixing * pow(max(dilution, 1e-12), m.gas.w);
            float t = tCore * cells;
            // How much of the heat is the burning flame's own.
            float burning = 0.0;
            if (m.flame.x > 0.0 && m.flame.w > 0.0) {
                float fx = plume_smoothstep(m.flame.y - 0.25 * de, m.flame.y + 0.25 * de, x);
                float qf = 0.85 * max(0.0, 1.0 - x / max(m.shape.w, de));
                float fr = plume_smoothstep(qf - 0.15, qf + 0.05, q);
                float hold = x > m.extent.z ? m.extent.z / x : 1.0;
                float tFlame = ta + (m.flame.x - ta) * hold;
                t += (max(t, tFlame) - t) * m.flame.w * fx * fr;
                burning = m.flame.w * fx * fr * hold;
            }
            float burnt = 1.0;
            if (m.sheath.w > 0.0) { burnt -= 0.75 * m.flame.w * plume_smoothstep(m.sheath.w, 1.5 * m.sheath.w, x); }
            // The mixed heat's excess over the air follows the exhaust's
            // share in the jet's own gas (JetFluctuations.heatLight): drawn
            // D δ (the light's log-contrast held to 1 a unit of the noise in
            // blue; not where the light moves under 2 % a σ, the jet's share
            // of the gas taken), no hotter than the hottest gas, the light
            // B(t) e^(b δ) to first order in ln B, b = D d ln B/dT, over its
            // mean for the rectified fluctuation, closed form. The jet's gas
            // is pc jet (1 - v) of the profile; the free expansion's, its
            // billows included, takes the mean light, so the shares' means
            // add to the mean field's.
            float3 light = plume_blackbody(t, pf);
            float excess = (1.0 - burning) * max(t - ta, 0.0), sigma = (1.0 - v) * spread;
            float u = 1.0 / max(t, 300.0);
            float green = -(pf.wienA.g + 2.0 * pf.wienC.g * u) * u * u * excess * sigma;
            if (MODE == 2 && green > 0.02 && profile > 0.0) {
                float sj = jetS, u2 = u * u, sm = sj / jetMu;
                float perNoise = -(pf.wienA.b + 2.0 * pf.wienC.b * u) * u2 * excess * sm;
                float d = excess * (perNoise > 1.0 ? 1.0 / perNoise : 1.0);
                float hottest = max(t, max(wall ? m.deckHeat.x : m.gas.z, m.flame.x));
                float dt = min(jet - 1.0, max(hottest - t, 0.0) / d);
                // The mean, (1 - s)(Φ(τ) + G) + (s/μ)(z G + φ(τ)), G = E Φ(z),
                // E = e^(κ²/2 - κτ), z = κ - τ, with 7.1.26's exponential
                // folded: h = e^(-τ²/2) serves Φ(τ) and φ(τ), and G is
                // E - ½ P(z) h for z ≥ 0, ½ P(z) h below (the exponents add to
                // -τ²/2); two exponentials a channel, a channel at a time.
                float h = exp(-0.5 * jetT * jetT), tailT = 0.5 * plume_normalTail(jetT) * h;
                float shared = (1.0 - sj) * (jetT >= 0.0 ? 1.0 - tailT : tailT) + sm * 0.39894228 * h;
                float wj = pcf * (1.0 - v) / profile;
                for (int c = 0; c < 3; c++) {
                    float b = -(pf.wienA[c] + 2.0 * pf.wienC[c] * u) * u2 * d, kappa = b * sm, z = kappa - jetT;
                    float tail = 0.5 * plume_normalTail(z) * h;
                    float g = z >= 0.0 ? exp(kappa * (0.5 * kappa - jetT)) - tail : tail;
                    light[c] *= 1.0 + wj * (exp(b * (dt + sj)) / (shared + g * (1.0 - sj + sm * z)) - 1.0);
                }
            }
            plume_add(s, m.gas.x * rho * cells * burnt, m.gas.y, light, k);
        }
        // The film.
        if (m.sheath.x > 0.0 && x < m.sheath.z + 0.5 * de) {
            float t = m.sheath.y;
            float band = plume_smoothstep(1.0 - t - 0.06, 1.0 - t + 0.04, q) * (1.0 - plume_smoothstep(1.0 + 0.4 * t, 1.0 + t, q));
            float along = 1.0 - plume_smoothstep(m.sheath.z - 0.3 * de, m.sheath.z + 0.3 * de, x);
            plume_add(s, m.sheath.x * band * along * min(1.0, dilution) * fade * jet, m.gas.y, m.sheathLight.rgb, k);
        }
        // Ice frozen from the exhaust's water: as dense as the gas, where it
        // has expanded past saturation (PlumeLook.Ice).
        if (m.particles.x > 0.0 && m.condensate.w > 0.0) {
            // Frozen where the mean has expanded past saturation.
            float mean = meanProfile * dilution;
            float on = 1.0 - plume_smoothstep(m.condensate.w / pf.flowRates2.y, m.condensate.w, mean);
            plume_add(s, m.particles.x * profile * dilution * on * fade, m.particles.y, float3(0.0), k,
                      m.condensate.rgb);
        } else if (m.particles.x > 0.0 && x > 0.5 * m.particles2.z) {
            // Particles: alumina, or condensate.
            float pp = pcf, dil = (re / R) * (re / R);
            if (v > 0.0) {
                float tp = atan2(r, x + m.particles2.y);
                float pa = m.particles2.x;
                float ppv = tp < pa ? pow(max(cos(0.5 * M_PI_F * tp / pa), 0.0), 2.0) * confine : 0.0;
                pp = mix(pcf, ppv, v);
                float dp2 = (x + m.particles2.y) * (x + m.particles2.y) + r * r;
                dil = dil * (1.0 - v) + m.particles2.y * m.particles2.y / max(dp2, 1e-9) * v;
            }
            float on = m.particles2.z > 0.0 ? plume_smoothstep(0.5 * m.particles2.z, m.particles2.z, x) : 1.0;
            float temp = m.particles.z > 0.0 ? m.particles.z * pow(1.0 + 3.0 * x / m.particles.w, -1.0 / 3.0) : 0.0;
            // Hot alumina absorbs (and so glows) more than its white smoke.
            float albedo = mix(m.particles.y, 0.5, plume_smoothstep(1400.0, 2000.0, temp));
            plume_add(s, m.particles.x * pp * dil * on * fade, albedo, plume_blackbody(temp, pf), k);
        }
        // The Mach disk.
        if (m.disk.z > 0.0) {
            float dx = (x - m.disk.x) / (0.25 * m.disk.y + 0.05 * de);
            float md = exp(-dx * dx) * (1.0 - plume_smoothstep(0.8, 1.1, r / max(m.disk.y, 1e-6)));
            plume_add(s, m.disk.z * md, 0.0, m.diskLight.rgb, k);
        }
        // The glow, emission only.
        if (m.glow.w > 0.0) {
            float along = pow(max(1.0 - x / m.glow.w, 0.0), 1.6) * plume_smoothstep(0.0, 0.03 * m.glow.w, x);
            s.emission += m.glow.rgb * (along * (1.0 - plume_smoothstep(0.7, 1.0, q)) / (2.0 * R) * k);
        }
        // The columns the smoke is lit through (SmokeLight), this member's
        // extinction here over its chords, a uniform column's: towards the
        // Sun, to its edge (the self-shadow, every mode) and the whole line
        // through the point; along the ambient's axis, to its up side and
        // the whole line, each scaled by the column's aspect there as
        // GaussianMedium.ambientColumn scales a Gaussian's (min σ over σ
        // along the axis, R over R / sin for a long column), which leaves
        // the chord across the column in the axis' plane. The last three
        // for a mixing jet's smoke (MODE 2) alone.
        float added = s.absorption + s.scattering - before;
        if (added > 0.0) {
            float qq = min(q, 1.0), unit = 0.7 * added * R;
            float3 lp = sunDir - m.axis.xyz * dot(sunDir, m.axis.xyz);
            float sa = length(lp);
            float c = r > 1e-6 && sa > 1e-6 ? dot(radial / r, lp / sa) : 0.0;
            float across = sqrt(max(1.0 - qq * qq * (1.0 - c * c), 0.0)), slant = unit / max(sa, 0.15);
            columns.x += slant * (across - qq * c);
            if (MODE == 2) {
                columns.y += slant * 2.0 * across;
                // The ambient's axis across the member, unit (the vertical
                // less its share along the axis; 0 along it), on the CPU.
                float ca = r > 1e-6 ? dot(radial / r, horizontal) : 0.0;
                float acrossA = sqrt(max(1.0 - qq * qq * (1.0 - ca * ca), 0.0));
                columns.z += unit * (acrossA - qq * ca);
                columns.w += unit * 2.0 * acrossA;
            }
        }
    }
    s.g += (s.scattering - g0) * m.particles2.w;
}

// The member's fluctuating field (the march's, the tests' probes).
inline void plume_member(thread PlumeSample &s, const device PlumeMember &m, int index, float3 p,
                         constant PlumeFrame &pf, thread PlumeNoiseAt &na, texture3d<float> noise, sampler ns,
                         thread float4 &columns, float3 sunDir, float3 horizontal) {
    plume_member_t<2>(s, m, index, p, pf, na, noise, ns, columns, sunDir, horizontal);
}

// The radius about the axis at x within which most of a member's field
// lies: PlumeMember.denseRadius.
inline float plume_denseRadius(const device PlumeMember &m, float x) {
    float re = m.exit.w;
    float dense = re + m.shape.x * (1.0 - exp(-x / max(m.shape.y, 1e-6))) + m.shape.z * max(0.0, x - m.shape.w);
    if (m.simons.x > 0.02) {
        float half_ = 2.0 * m.simons.z / M_PI_F * acos(pow(0.5, 1.0 / max(m.simons.y, 1e-3)));
        float cone = (x + m.simons.w) * tan(min(half_, 1.4));
        if (m.particles.x > 0.0) { cone = max(cone, (x + m.particles2.y) * tan(min(m.particles2.x, 1.4))); }
        dense = min(dense, cone);
    }
    return max(dense, re);
}

// The interval of ray parameter s (points dir·s, the camera at the origin)
// in the shadow of the capsule from a to b of `radius`, the Sun along
// `sun`: where the ray, seen along the Sun, crosses the capsule's outline (a
// stadium: the two end circles and the band between them, convex, so one
// interval) on the side away from the Sun. Empty when x > y.
inline float2 plume_shadowInterval(float3 dir, float3 sun, float3 a, float3 b, float radius) {
    float3 d = dir - sun * dot(dir, sun);
    float3 pa = a - sun * dot(a, sun), pb = b - sun * dot(b, sun);
    float dd = dot(d, d);
    float lo = INFINITY, hi = -INFINITY;
    if (dd < 1e-12) { return float2(1.0, 0.0); }
    // The end circles.
    for (int k = 0; k < 2; k++) {
        float3 c = k == 0 ? pa : pb;
        float dc = dot(d, c), disc = dc * dc - dd * (dot(c, c) - radius * radius);
        if (disc >= 0.0) {
            float q = sqrt(disc);
            lo = min(lo, (dc - q) / dd);
            hi = max(hi, (dc + q) / dd);
        }
    }
    // The band: within radius of the segment's line, between its ends.
    float3 ab = pb - pa;
    float len = length(ab);
    if (len > 1e-6) {
        float3 u = ab / len, n = normalize(cross(sun, u));
        float2 band = float2(-INFINITY, INFINITY);
        float dn = dot(d, n), an = dot(pa, n), du = dot(d, u), au = dot(pa, u);
        // |s dn - an| <= radius
        if (abs(dn) > 1e-9) {
            float s0 = (an - radius) / dn, s1 = (an + radius) / dn;
            band = float2(max(band.x, min(s0, s1)), min(band.y, max(s0, s1)));
        } else if (abs(an) > radius) {
            band = float2(1.0, 0.0);
        }
        // 0 <= s du - au <= len
        if (abs(du) > 1e-9) {
            float s0 = au / du, s1 = (au + len) / du;
            band = float2(max(band.x, min(s0, s1)), min(band.y, max(s0, s1)));
        } else if (-au < 0.0 || -au > len) {
            band = float2(1.0, 0.0);
        }
        if (band.y > band.x) {
            lo = min(lo, band.x);
            hi = max(hi, band.y);
        }
    }
    // Away from the Sun: no nearer the Sun than the capsule's sunward side.
    float front = max(dot(a, sun), dot(b, sun)) + radius, ds = dot(dir, sun);
    if (abs(ds) > 1e-9) {
        float s = front / ds;
        if (ds > 0.0) { hi = min(hi, s); } else { lo = max(lo, s); }
    } else if (front < 0.0) {
        return float2(1.0, 0.0);
    }
    return float2(lo, hi);
}

// ------------------------------------------------------------- the march ---
// The fragment intersects its ray with the cluster's proxy (the slab
// between its end rings and each edge's cone), clamps it at the scene and
// marches it in the frame's steps, jittered, with Hillaire's energy-
// conserving step, stopping once the transmittance is under 2 %. The
// members are lit by their own glow, the Sun (R4's shadow, C2's cloud
// shadow), the ambient (R3's SH9; A2's sky in air and the earthshine in
// vacuum where the probe is not drawn) and the cluster's own light on its
// smoke. A mixing jet's smoke takes the Sun and the ambient through LR5's
// smoke scattering function (SmokeScattering: HG's single scattering and
// C2's two-stream, tabulated, through the plume's columns to the Sun and
// along the ambient's axis); every other cluster, their single scattering.
// C2's clouds dim what lies within and behind them; A2's air between the
// camera and the plume dims it and adds its own light.

// The ambient light scattered towards the eye along view ray v by a medium
// of Henyey-Greenstein asymmetry g (cd/m², not pre-exposed): R3's probe's
// SH9 when it is drawn (lighting.probe.w), else the mean radiance about the
// plumes, isotropic (A2's sky in air, the earthshine stand-in in vacuum;
// PlumeSystem.prepare).
inline float3 plume_sh9InScatter(constant LightingUniforms &lighting, float3 v, float g, constant PlumeFrame &pf) {
    return lighting.probe.w > 0.5 ? orbit_sh9InScatter(lighting, v, g) : pf.ambient.rgb;
}

// LR5's two-stream (SmokeScattering.streams) of the mixing jets' smoke,
// tabulated on the CPU for its asymmetry (SmokeStreamsTable, in the
// pf.params.w's): the diffuse downward flux (less the direct beam) and the
// upward flux at depth t, u above the column's far side, per unit flux
// into its top, for the streams' k (plume_smokeK). The table holds them
// over their fall with depth, e^(-m t), m the lesser of 1 and k smoothed
// about k = 1 (SmokeStreamsTable.decay), sampled trilinearly on its grid:
// t and u mapped t/(t + 2) on 32 points, k from 5/3 to 0 on 16
// (SmokeStreamsTable's depthPoints, albedoPoints, scale and kMax).
inline float plume_smokeK(float w, float g) {
    w = clamp(w, 0.0, 1.0);
    float a = (5.0 / 3.0) * (1.0 - w);
    return sqrt(a * (a + w * (1.0 - g)));
}

inline float2 plume_smokeStreams(texture3d<float> table, sampler linear, float t, float u, float k) {
    t = max(t, 0.0);
    u = max(u, 0.0);
    float3 c = float3((t / (t + 2.0) * 31.0 + 0.5) / 32.0, (u / (u + 2.0) * 31.0 + 0.5) / 32.0,
                      ((1.0 - 0.6 * k) * 15.0 + 0.5) / 16.0);
    float m = 0.5 * (1.0 + k - sqrt((1.0 - k) * (1.0 - k) + 0.04));
    return table.sample(linear, c).xy * exp(-m * t);
}

// A mixing jet's smoke's light per unit albedo (SmokeScattering.source over
// w, cd/m² per unit extinction; SmokeStreamsTable.source): the Sun's
// illuminance `sun` (every shadow but the smoke's own applied) and the
// ambient's in-scatter, E/π along and against its axis, through the
// columns (x: the depth to the Sun, y: the chord along it; z: the depth to
// the axis' up side, w: the chord along it), for a grey albedo w. The
// unscattered share everywhere: the Sun's single scattering (phase), the
// ambient's in-scatter carried in from each side of its axis, shared as
// orbit_smokeAmbientDiffuse shares it; where either column is 0.01 deep,
// the light the two-stream scatters many times, the Sun's and each side's
// of the ambient, from the table.
inline float3 plume_smokeLight(float3 sun, float3 ambient, float3 ambientUp, float3 ambientDown, float cosSun,
                               float cosAxis, float phase, float4 columns, float w, float g, texture3d<float> table,
                               sampler linear) {
    float up = clamp(columns.z, 0.0, columns.w), below = columns.w - up;
    float fromUp = exp(-up), fromDown = exp(-below);
    float3 wu = ambientUp * (0.5 * (1.0 + cosAxis)), wd = ambientDown * (0.5 * (1.0 - cosAxis));
    float3 unscattered = select(float3(0.5 * (1.0 + cosAxis) * fromUp + 0.5 * (1.0 - cosAxis) * fromDown),
                                (wu * fromUp + wd * fromDown) / max(wu + wd, float3(1e-30)), wu + wd > 1e-30);
    float3 light = sun * (phase * exp(-columns.x)) + ambient * unscattered;
    if (max(columns.y, columns.w) >= 0.01) {
        float k = plume_smokeK(w, g);
        float2 st = plume_smokeStreams(table, linear, columns.x, max(columns.y - columns.x, 0.0), k);
        float2 sa = plume_smokeStreams(table, linear, up, below, k);
        float2 sb = plume_smokeStreams(table, linear, below, up, k);
        light += sun * orbit_smokeStreamRadiance(float3(st.x), float3(st.y), -cosSun)
            + M_PI_F * (ambientUp * orbit_smokeStreamRadiance(float3(sa.x), float3(sa.y), -cosAxis)
                        + ambientDown * orbit_smokeStreamRadiance(float3(sb.x), float3(sb.y), cosAxis));
    }
    return light;
}

// The march, its members in one of plume_member_t's modes: three fragment
// functions below, a pipeline each (PlumeMarchEffect), so that a cluster
// does not pay for the registers of fluctuations it cannot have.
template <int MODE>
inline EffectVolumeOut plume_march(PlumeProxyOut in, constant FrameUniforms &frame, constant EffectSlotUniforms &e,
                                   constant AtmosphereUniforms &air, constant LightingUniforms &lighting,
                                   constant PlumeFrame &pf, const device PlumeCluster *clusters,
                                   const device PlumeMember *members, const device float4 *horizontals,
                                   texture3d<float> noise,
                                   texture2d<float> cloudLayer, texture2d<float> cloudDepth,
                                   texture2d<float> halfResDepth, depth2d_array<float> shadowAtlas,
                                   texture2d<float> cloudShadow, texture3d<float> froxels, texture3d<float> smokeTable,
                                   sampler ns,
                                   sampler linear, sampler shadowCompare) {
    uint2 texel = uint2(in.position.xy);
    const device PlumeCluster &c = clusters[in.cluster];
    float3 dir = (frame.viewToWorld * float4(orbit_effectViewRay(in.position.xy, e, frame), 0.0)).xyz;
    // The ray in the cluster's frame (the camera at the world's origin).
    float3 a = c.axis.xyz;
    float3 o = -c.origin.xyz;
    float ox = dot(o, a), dx = dot(dir, a);
    float3 op = o - a * ox, dp = dir - a * dx;
    int rings = int(c.origin.w);
    float2 first = plume_ringDevice(c, 0), last = plume_ringDevice(c, max(rings - 1, 0));
    // The proxy's own interval along the ray, then cut at the scene; a
    // proxy the scene cuts, or hides wholly, is drawn rather than discarded,
    // to write a cut back code (orbit_backCode) for the reconstruction.
    float enter = frame.camera.x, exit = 1e30;
    float sceneExit = orbit_effectSceneDistance(texel, halfResDepth, frame);
    if (abs(dx) > 1e-9) {
        float t0 = (first.x - ox) / dx, t1 = (last.x - ox) / dx;
        enter = max(enter, min(t0, t1));
        exit = min(exit, max(t0, t1));
    } else if (ox < first.x || ox > last.x) {
        discard_fragment();
    }
    for (int k = 0; k + 1 < rings; k++) {
        float2 p0 = plume_ringDevice(c, k), p1 = plume_ringDevice(c, k + 1);
        float b = (p1.y - p0.y) / max(p1.x - p0.x, 1e-6);
        float2 span = plume_coneInterval(ox, dx, op, dp, p0.y - b * p0.x, b);
        enter = max(enter, span.x);
        exit = min(exit, span.y);
    }
    if (exit <= enter) { discard_fragment(); }
    bool cut = sceneExit < exit;
    exit = min(exit, sceneExit);
    if (exit <= enter) {
        EffectVolumeOut hidden;
        hidden.color = float4(0.0);
        hidden.front = float4(ORBIT_EFFECT_NO_FRONT, ORBIT_EFFECT_NO_FRONT, ORBIT_EFFECT_NO_FRONT,
                              orbit_backCode(0.0, true));
        return hidden;
    }

    // The frame's steps, or the cluster's own (a glow-only one's fewer).
    int steps = c.reserved[0].z > 0.5 ? int(c.reserved[0].z) : max(int(pf.wienK.w), 1);
    float len = length(dir);
    float3 view = dir / len;
    // Half the steps in the near field (x up to c.reserved[0].x), where the
    // structure and the brightest light are, half beyond, in ray order.
    float nearX = c.reserved[0].x;
    float2 seg0 = float2(enter, exit), seg1 = float2(exit, exit);
    int n0 = steps;
    if (abs(dx) > 1e-9) {
        float tNear = (nearX - ox) / dx;
        if (tNear > enter && tNear < exit) {
            seg0 = float2(enter, tNear);
            seg1 = float2(tNear, exit);
            n0 = steps / 2;
        }
    }
    // A cluster seen across (more than 30° off its axis): its steps
    // equiangular about its axis (Kulla and Fajardo 2012), as dense as
    // 1 / (h² + distance²) along the ray, h the ray's closest approach to
    // the axis or half the members' spread about it and their dense radius
    // there (PlumeMember.denseRadius), so a small dense core (a retro's
    // alumina, a pair of them) is not stepped over; a single member's own
    // axis and dense radius.
    int first_ = int(c.axis.w), count = int(c.u.w);
    bool equiangular = false;
    float t0 = 0.0, hk = 1.0, phiA = 0.0, dphi = 0.0;
    {
        float3 dpm = dir - a * dx, opm = op;
        float k2 = dot(dpm, dpm), k = sqrt(k2);
        if (k > 0.5 * len) {
            t0 = -dot(opm, dpm) / k2;
            float rho0 = length(opm + dpm * t0);
            float3 p0 = dir * t0;
            float spread = 0.0, dense = 0.0;
            for (int j = 0; j < count; j++) {
                const device PlumeMember &mj = members[first_ + j];
                float3 rel = mj.exit.xyz - c.origin.xyz;
                spread = max(spread, length(rel - a * dot(rel, a)) + mj.bendSpan.z);
                dense = max(dense, plume_denseRadius(mj, max(dot(p0 - mj.exit.xyz, mj.axis.xyz), 0.0)));
            }
            float h = max(rho0, 0.5 * (spread + dense));
            if ((exit - enter) * k > 4.0 * h) {
                equiangular = true;
                hk = h / k;
                phiA = atan((enter - t0) / hk);
                dphi = (atan((exit - t0) / hk) - phiA) / float(steps);
            }
        }
    }
    // A clear exhaust's ice in vacuum: its density falls as 1/d² off the
    // free expansion's virtual source (c.reserved[1]), so its steps go
    // equiangular about that point, as dense as 1/(h² + d²) along the ray,
    // whenever the ray spans more than four of its closest approaches to it
    // (no less than an exit radius), and whenever it is seen across (more
    // than 30° off the axis): ice never takes the axis's steps, which crowd
    // into the empty core. h is that closest approach, but no less than the
    // onset surface's distance from the source at the ray's angle to the
    // axis (the ice is nil inside it, S √(pv(θ)/onset): 72 m along a J-2's
    // axis, under a metre across it): the onset shapes only the spacing.
    // A ray that passes far from the source (its span no more than four of
    // its closest approaches) keeps the near and far halves unless the
    // axis's steps took it: within 30° of the axis, and more than 30° off it
    // too where it also passes far from the axis (the axis's own gate fails).
    if (c.reserved[0].w > 0.5) {
        float3 source = c.reserved[1].xyz;
        float ts = dot(source, dir) / (len * len);
        const device PlumeMember &mi = members[first_];
        float theta = acos(clamp(abs(dx) / len, 0.0, 1.0));
        float lim = mi.simons.z;
        float pv = theta < lim ? pow(max(cos(0.5 * M_PI_F * theta / lim), 0.0), mi.simons.y) : 0.0;
        float onset = mi.condensate.w > 0.0 ? mi.simons.w * sqrt(pv / mi.condensate.w) : 0.0;
        float hRay = max(length(source - dir * ts), c.reserved[1].w), h = max(hRay, onset);
        if ((exit - enter) * len > 4.0 * hRay || equiangular) {
            equiangular = true;
            t0 = ts;
            hk = h / len;
            phiA = atan((enter - t0) / hk);
            dphi = (atan((exit - t0) / hk) - phiA) / float(steps);
        }
    }
    float jitter = plume_jitter(in.position.xy, pf.params.x);
    float3 sunDir = pf.sun.xyz;
    float3 sunLux = pf.sunLight.rgb * c.v.w;
    // Its share of the two-stream: all of it while the jet mixes, faded out
    // as the free expansion takes the plume over (v 0.85-0.95, as the jet's
    // fluctuations fade), so that it is none by the time the cluster leaves
    // this variant (Plumes.variant: every member's v at 0.95).
    float smokeShare = MODE == 2 ? 1.0 - plume_smoothstep(0.85, 0.95, members[first_].simons.x) : 0.0;
    // A mixing jet's smoke takes the ambient along the local vertical (its sky
    // above, the ground below; SmokeScattering's axis is SH9's dominant
    // direction, which near the ground is about it, L).
    float cosSun = dot(view, sunDir), cosAxis = clamp(dot(view, pf.vertical.xyz), -1.0, 1.0);
    // R4's shadow at eight points evenly over the part of the ray its
    // vessel's shadow can cover (the cluster's capsule, c.reserved[2-3],
    // swept away from the Sun), interpolated between them, and lit outside
    // it: the vessel's shadow through its sunlit ice or smoke one sharp
    // column (R4 read at every step costs about 2 ms more at max-Q); and
    // C2's at its middle; none of it for a cluster in the Earth's shadow.
    float shadows[8] = {1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0};
    bool sunlit = c.v.w > 0.0 && max(sunLux.r, max(sunLux.g, sunLux.b)) > 0.0;
    float2 shade = float2(1.0, 0.0);
    if (sunlit && pf.sunLight.w > 0.5 && c.reserved[3].w > 0.5) {
        shade = plume_shadowInterval(dir, sunDir, c.reserved[2].xyz, c.reserved[3].xyz, c.reserved[2].w);
        shade = float2(max(shade.x, enter), min(shade.y, exit));
        if (shade.y > shade.x) {
            for (int i = 0; i < 8; i++) {
                float3 p = dir * (shade.x + float(i) / 7.0 * (shade.y - shade.x));
                shadows[i] = orbit_sunShadow(p, sunDir, lighting, shadowAtlas, shadowCompare);
            }
        }
    }
    if (sunlit) { sunLux *= orbit_cloudSunTransmittance(dir * (0.5 * (enter + exit)), air, cloudShadow, linear); }
    // C2's clouds at this texel: their opacity and where they begin.
    float cloudAlpha = 0.0, cloudEntry = 1e30, cloudBack = 1e30, cloudFront = 1e30;
    if (pf.sun.w > 0.5) {
        float2 uv = in.position.xy * e.target.zw;
        uint2 size = uint2(cloudDepth.get_width(), cloudDepth.get_height());
        float4 z;
        if (abs(float(size.x) * e.target.z - 1.0) < 1e-3 && abs(float(size.y) * e.target.w - 1.0) < 1e-3) {
            // The clouds' texels are the march's: read them exactly.
            uint2 t = min(texel, size - 1u);
            cloudAlpha = clamp(cloudLayer.read(t).a, 0.0, 0.9999);
            z = cloudDepth.read(t);
        } else {
            cloudAlpha = clamp(cloudLayer.sample(linear, uv).a, 0.0, 0.9999);
            // The depth codes are not filtered across the no-depth code
            // (60): the nearest of the four, as C2's slot reads them.
            float4 fronts = cloudDepth.gather(linear, uv, int2(0), component::x);
            float4 means = cloudDepth.gather(linear, uv, int2(0), component::y);
            float4 entries = cloudDepth.gather(linear, uv, int2(0), component::z);
            z = float4(min(min(fronts.x, fronts.y), min(fronts.z, fronts.w)),
                       min(min(means.x, means.y), min(means.z, means.w)),
                       min(min(entries.x, entries.y), min(entries.z, entries.w)), 0.0);
        }
        if (cloudAlpha > 1e-4 && z.z < 59.5) {
            cloudFront = exp2(z.x);
            cloudEntry = exp2(min(z.z, z.x));
            float mean = exp2(z.y);
            cloudBack = cloudEntry + 2.0 * max(mean - cloudEntry, 0.0);
        }
    }

    float mergeX = c.reserved[0].y;
    float3 lightCentre = c.light.xyz, lightAxis = c.lightAxis.xyz;
    float lightLength = c.light.w, lightRadius = c.lightAxis.w;
    float3 lightColor = c.lightColor.rgb;
    float transmittance = 1.0, front = ORBIT_EFFECT_NO_FRONT;
    float3 radiance = float3(0.0);
    // Through the clouds: the same, dimmed by them within and beyond.
    float transmittanceC = 1.0, frontC = ORBIT_EFFECT_NO_FRONT;
    float3 radianceC = float3(0.0);
    float meanDepth = 0.0, meanWeight = 0.0;
    float exposure = frame.exposure.x;
    // The far end of the last step that added anything visible (1/4096 of
    // coverage or of the front's radiance), for the back code; an opaque
    // stop hides what is behind, so the scene no longer cuts it.
    float lastVisible = 0.0;
    bool opaque = false;
    for (int i = 0; i < steps; i++) {
        float s, ds;
        // The step's stratum [sA, sB], which its jittered s samples.
        float sA, sB;
        if (equiangular) {
            float phi = phiA + (float(i) + jitter) * dphi;
            float cp = cos(phi);
            s = t0 + hk * tan(phi);
            ds = hk * dphi / (cp * cp);
            sA = t0 + hk * tan(phiA + float(i) * dphi);
            sB = t0 + hk * tan(phiA + float(i + 1) * dphi);
        } else {
            bool second = i >= n0;
            float2 seg = second ? seg1 : seg0;
            ds = (seg.y - seg.x) / float(second ? steps - n0 : n0);
            float k = float(second ? i - n0 : i);
            s = seg.x + (k + jitter) * ds;
            sA = seg.x + k * ds;
            sB = sA + ds;
        }
        float3 p = dir * s;
        PlumeSample x = {0.0, 0.0, float3(0.0), 0.0, float3(0.0)};
        // The columns to the Sun and along the ambient's axis: depth, chord.
        float4 columns = float4(0.0);
        // The members, and beyond mergeX the merged far field in their
        // place, blended over 15 % of that distance.
        float wm = mergeX > 0.0 ? plume_smoothstep(mergeX, 1.15 * mergeX, dot(p - c.origin.xyz, a)) : 0.0;
        // The fluctuations are drawn until the plume in front is 90 % opaque:
        // what lies behind gives a tenth of the pixel's light at most, its
        // fluctuations a few per cent of it, and reading the noise there
        // costs more than the fluctuations' own sums (about 0.5 ms at max-Q).
        // Without them the field is its mean.
        PlumeNoiseAt na = {members, first_, count, wm, transmittance < 0.1, float2(0.0)};
        if (wm < 1.0) {
            for (int k = 0; k < count; k++) {
                plume_member_t<MODE>(x, members[first_ + k], k, p, pf, na, noise, ns, columns, sunDir,
                                     horizontals[first_ + k].xyz);
            }
        }
        if (wm > 0.0) {
            PlumeSample y = {0.0, 0.0, float3(0.0), 0.0, float3(0.0)};
            float4 columnsY = float4(0.0);
            plume_member_t<MODE>(y, members[first_ + count], count, p, pf, na, noise, ns, columnsY, sunDir,
                                 horizontals[first_ + count].xyz);
            x.absorption = mix(x.absorption, y.absorption, wm);
            x.scattering = mix(x.scattering, y.scattering, wm);
            x.emission = mix(x.emission, y.emission, wm);
            x.g = mix(x.g, y.g, wm);
            x.tinted = mix(x.tinted, y.tinted, wm);
            columns = mix(columns, columnsY, wm);
        }
        float sigma = x.absorption + x.scattering;
        if (sigma <= 0.0 && max(x.emission.r, max(x.emission.g, x.emission.b)) <= 0.0) { continue; }
        float3 source = x.emission;
        if (x.scattering > 0.0) {
            float g = x.g / x.scattering;
            float3 ambient = plume_sh9InScatter(lighting, view, g, pf);
            // The shadow's mean over the step's stratum (its eight points
            // interpolated, lit outside them), not its value at the
            // jittered s: a column narrower than a step darkens every pixel
            // by its share of the step, not a few pixels wholly each frame.
            float shadow = 1.0;
            float lo = max(sA, shade.x), hi = min(sB, shade.y);
            if (hi > lo) {
                float k7 = 7.0 / max(shade.y - shade.x, 1e-6);
                float u0 = (lo - shade.x) * k7, u1 = (hi - shade.x) * k7;
                // Weighted as the step samples its stratum: uniformly in s,
                // or for equiangular steps in φ (s = t0 + hk tan φ), each
                // linear piece's mean over φ in closed form.
                float dark = 0.0;
                for (int j = min(int(u0), 6); j <= min(int(u1), 6); j++) {
                    float ua = max(u0, float(j)), ub = min(u1, float(j + 1));
                    if (ub <= ua) { continue; }
                    float la = mix(shadows[j], shadows[j + 1], ua - float(j));
                    float lb = mix(shadows[j], shadows[j + 1], ub - float(j));
                    if (equiangular) {
                        float sa = shade.x + ua / k7, sb = shade.x + ub / k7;
                        float fa = atan((sa - t0) / hk), fb = atan((sb - t0) / hk);
                        dark += (1.0 - la) * (fb - fa) - (lb - la) / max(sb - sa, 1e-6)
                            * ((t0 - sa) * (fb - fa) + hk * log(cos(fa) / cos(fb)));
                    } else {
                        dark += (ub - ua) / k7 * (1.0 - 0.5 * (la + lb));
                    }
                }
                shadow = 1.0 - dark / (equiangular ? max(dphi, 1e-9) : max(sB - sA, 1e-6));
            }
            float3 sun = sunLux * shadow;
            float phase = plume_phase(cosSun, g);
            if (MODE == 2 && smokeShare > 0.0 && abs(g - pf.params.w) < 1e-3) {
                // A mixing jet's smoke (the F-1s in air, whose far field
                // becomes the trail and the launch cloud) is lit by LR5's
                // scattering function, as they are (plume_smokeLight; its
                // smoke is grey: soot, condensate), faded into the single
                // scattering as the plume balloons.
                // E/π from the sky above and the ground below, per step
                // (not held through the march).
                bool probe = lighting.probe.w > 0.5;
                float3 above = probe ? orbit_sh9Irradiance(lighting, pf.vertical.xyz) : pf.ambient.rgb;
                float3 under = probe ? orbit_sh9Irradiance(lighting, -pf.vertical.xyz) : pf.ambient.rgb;
                float3 light = plume_smokeLight(sun, ambient, above, under, cosSun, cosAxis, phase, columns,
                                                x.tinted.g / sigma, g, smokeTable, linear);
                if (smokeShare < 1.0) { light = mix(sun * (phase * exp(-columns.x)) + ambient, light, smokeShare); }
                source += x.tinted * light;
            } else {
                // Every other cluster (the ice fans, the ballooned plumes, a
                // mixing jet whose smoke the table does not hold; none hands
                // over to the trail): P2's single scattering of both.
                source += x.tinted * (sun * (phase * exp(-columns.x)) + ambient);
            }
            // The cluster's own light on its smoke outside its luminous
            // column, isotropic: a line source's falloff, I / (d² + d L / 2
            // + R²), as 2I/(dL) near a long one and I/d² far off.
            float3 rel = p - lightCentre;
            float along = clamp(dot(rel, lightAxis), -0.5 * lightLength, 0.5 * lightLength);
            float d = length(rel - lightAxis * along);
            float irradiance = plume_smoothstep(lightRadius, 2.0 * lightRadius, d)
                / (d * d + 0.5 * d * lightLength + lightRadius * lightRadius);
            source += x.scattering * lightColor * (irradiance / (4.0 * M_PI_F));
        }
        float dtau = sigma * ds * len;
        float stepT = exp(-dtau);
        float3 added = sigma > 1e-7 ? source / sigma * (1.0 - stepT) : source * ds * len;
        float3 stepLight = transmittance * added;
        if (transmittance * (1.0 - stepT) >= 1.0 / 4096.0
            || max(stepLight.r, max(stepLight.g, stepLight.b)) * exposure >= e.front.z / 16.0) {
            lastVisible = sB;
        }
        radiance += stepLight;
        // The clouds' transmittance to here.
        float tc = s < cloudEntry ? 1.0
            : pow(1.0 - cloudAlpha, clamp((s - cloudEntry) / max(cloudBack - cloudEntry, 1e-3), 0.0, 1.0));
        radianceC += transmittanceC * tc * added;
        float lum = dot(stepLight, float3(0.2126, 0.7152, 0.0722));
        meanDepth += lum * s;
        meanWeight += lum;
        transmittance *= stepT;
        transmittanceC *= mix(1.0, stepT, tc);
        if (front >= ORBIT_EFFECT_NO_FRONT && orbit_frontReached(1.0 - transmittance, radiance * exposure, e)) {
            front = orbit_frontCode(s);
        }
        if (frontC >= ORBIT_EFFECT_NO_FRONT && orbit_frontReached(1.0 - transmittanceC, radianceC * exposure, e)) {
            frontC = orbit_frontCode(s);
        }
        if (transmittance < 0.02) {
            opaque = true;
            break;
        }
    }
    cut = cut && !opaque;
    // In front of the clouds the composite lays the plume over them, so it
    // carries their dimming itself; behind their front they lie over it.
    bool overClouds = front < orbit_frontCode(cloudFront);
    float3 color = overClouds ? radianceC : radiance;
    float coverage = overClouds ? 1.0 - transmittanceC : 1.0 - transmittance;
    float frontOut = overClouds ? frontC : front;
    if (!cut && coverage <= 1e-5 && max(color.r, max(color.g, color.b)) <= 0.0) { discard_fragment(); }
    // A2's air in front of the plume.
    if (pf.params.y > 0.5) {
        float depthMean = meanWeight > 0.0 ? meanDepth / meanWeight : 0.5 * (enter + exit);
        float4 haze = atmo_aerialPerspective(froxels, linear, in.position.xy * e.target.zw, depthMean * len, air);
        color = color * haze.a + haze.rgb * coverage;
    }
    color *= exposure;
    if (orbit_isNotFinite(color) || orbit_isNotFinite(coverage)) { color = float3(0.0); coverage = 0.0; }
    EffectVolumeOut out;
    out.color = float4(orbit_effectRadiance(max(color, float3(0.0))), clamp(coverage, 0.0, 1.0));
    out.front = float4(frontOut, frontOut, frontOut, orbit_backCode(lastVisible, cut));
    return out;
}

#define PLUME_MARCH_ARGUMENTS \
    PlumeProxyOut in [[stage_in]], constant FrameUniforms &frame [[buffer(ORBIT_BUFFER_FRAME)]], \
    constant EffectSlotUniforms &e [[buffer(ORBIT_EFFECT_BUFFER_SLOTS)]], \
    constant AtmosphereUniforms &air [[buffer(ORBIT_BUFFER_ATMOSPHERE)]], \
    constant LightingUniforms &lighting [[buffer(ORBIT_BUFFER_LIGHTING)]], constant PlumeFrame &pf [[buffer(0)]], \
    const device PlumeCluster *clusters [[buffer(1)]], const device PlumeMember *members [[buffer(2)]], \
    const device float4 *horizontals [[buffer(3)]], \
    texture3d<float> noise [[texture(0)]], texture2d<float> cloudLayer [[texture(1)]], \
    texture2d<float> cloudDepth [[texture(2)]], \
    texture2d<float> halfResDepth [[texture(ORBIT_EFFECT_TEXTURE_HALFRES_DEPTH)]], \
    depth2d_array<float> shadowAtlas [[texture(ORBIT_TEXTURE_SHADOW_ATLAS)]], \
    texture2d<float> cloudShadow [[texture(ORBIT_TEXTURE_CLOUD_SHADOW)]], \
    texture3d<float> froxels [[texture(ORBIT_TEXTURE_AERIAL_PERSPECTIVE)]], \
    texture3d<float> smokeTable [[texture(3)]], sampler ns [[sampler(0)]], \
    sampler linear [[sampler(ORBIT_SAMPLER_LINEAR_CLAMP)]], sampler shadowCompare [[sampler(ORBIT_SAMPLER_SHADOW_COMPARE)]]

fragment EffectVolumeOut plume_march_fragment(PLUME_MARCH_ARGUMENTS) {
    return plume_march<2>(in, frame, e, air, lighting, pf, clusters, members, horizontals, noise, cloudLayer, cloudDepth,
                          halfResDepth, shadowAtlas, cloudShadow, froxels, smokeTable, ns, linear, shadowCompare);
}

fragment EffectVolumeOut plume_march_billow_fragment(PLUME_MARCH_ARGUMENTS) {
    return plume_march<1>(in, frame, e, air, lighting, pf, clusters, members, horizontals, noise, cloudLayer, cloudDepth,
                          halfResDepth, shadowAtlas, cloudShadow, froxels, smokeTable, ns, linear, shadowCompare);
}

fragment EffectVolumeOut plume_march_still_fragment(PLUME_MARCH_ARGUMENTS) {
    return plume_march<0>(in, frame, e, air, lighting, pf, clusters, members, horizontals, noise, cloudLayer, cloudDepth,
                          halfResDepth, shadowAtlas, cloudShadow, froxels, smokeTable, ns, linear, shadowCompare);
}

// --------------------------------------------------------- the impostors ---
// Camera-facing strips along each member: the light and opacity seen
// through its axis at each station (PlumeLook's march on the CPU), plus the
// ambient's in-scatter times the station's response to it (as the march
// lights it), fading across; premultiplied over the scene, hazed by A2's
// air.

struct PlumeVertex {
    float4 position;   // camera-relative world position, w = 1
    float4 color;      // rgb: radiance through the axis (cd/m²), a: opacity
    float4 shape;      // x: across (-1...1), y: along (0 exit ... 1 tail), z: ambient response, w: phase g
};

struct PlumeImpostorOut {
    float4 position [[position]];
    float3 world;
    float4 color;
    float4 shape;
};

vertex PlumeImpostorOut plume_impostor_vertex(uint vid [[vertex_id]],
                                              const device PlumeVertex *verts [[buffer(0)]],
                                              constant FrameUniforms &frame [[buffer(ORBIT_BUFFER_FRAME)]]) {
    PlumeVertex v = verts[vid];
    PlumeImpostorOut o;
    o.position = frame.viewProjection * v.position;
    o.world = v.position.xyz;
    o.color = v.color;
    o.shape = v.shape;
    return o;
}

fragment float4 plume_impostor_fragment(PlumeImpostorOut in [[stage_in]],
                                        constant FrameUniforms &frame [[buffer(ORBIT_BUFFER_FRAME)]],
                                        constant AtmosphereUniforms &air [[buffer(ORBIT_BUFFER_ATMOSPHERE)]],
                                        constant LightingUniforms &lighting [[buffer(ORBIT_BUFFER_LIGHTING)]],
                                        constant PlumeFrame &pf [[buffer(0)]],
                                        texture3d<float> froxels [[texture(ORBIT_TEXTURE_AERIAL_PERSPECTIVE)]],
                                        sampler linear [[sampler(ORBIT_SAMPLER_LINEAR_CLAMP)]]) {
    float x2 = in.shape.x * in.shape.x;
    float across = pow(max(1.0 - x2, 0.0), 1.5);
    float alpha = clamp(in.color.a * across, 0.0, 1.0);
    float3 ambient = plume_sh9InScatter(lighting, normalize(in.world), in.shape.w, pf);
    float3 c = (in.color.rgb + in.shape.z * ambient) * across;
    if (pf.params.y > 0.5) {
        float4 haze = atmo_aerialPerspective(froxels, linear, in.position.xy * frame.viewport.zw, length(in.world), air);
        c = c * haze.a + haze.rgb * alpha;
    }
    c *= frame.exposure.x;
    if (orbit_isNotFinite(c)) { c = float3(0.0); alpha = 0.0; }
    return float4(min(max(c, float3(0.0)), float3(6.0e4)), alpha);
}

// ------------------------------------------------------ the nozzle glow ---
// The SPS extension's draws again, emitting as a grey body at the wall's
// temperature (NozzleGlow): highest at the extension's top, falling as
// r^-0.45 along it, lagged in simulation time; added over the vessel pass's
// shading. And a J-2's draws again, its chamber's surfaces behind the
// throat showing the hot gas in front of them (ChamberGlow).

struct PlumeGlowDraw {
    float4x4 model;
    float4 pivot;       // xyz: the nozzle's pivot (part frame), w: the extension's top radius (m)
    float4 direction;   // xyz: its axis (part frame), w: heat fraction
    float4 chamberExit; // a chamber's glow: xyz the exit's centre (world), w the throat's depth (m)
    float4 chamberAxis; // xyz the exhaust's axis (world), w the injector face's depth (m; 0: the SPS's glow)
    float4 chamberLight;// rgb the gas's light per metre (cd/m² per m), w the chamber's radius (m)
    float4 chamberThroat;// x the throat's radius (m), y the convergent section's end's depth (m), z the exit's radius
};

struct PlumeGlowOut {
    float4 position [[position]];
    float3 world;
    float radius;
    float heat;
    float top;
};

vertex PlumeGlowOut plume_glow_vertex(uint vid [[vertex_id]],
                                      const device VertexV2 *vertices [[buffer(0)]],
                                      constant PlumeGlowDraw &d [[buffer(1)]],
                                      constant FrameUniforms &f [[buffer(ORBIT_BUFFER_FRAME)]]) {
    VertexV2 v = vertices[vid];
    float3 p = (d.model * float4(v.positionAO.xyz, 1.0)).xyz;
    float3 rel = v.positionAO.xyz - d.pivot.xyz;
    float3 radial = rel - d.direction.xyz * dot(rel, d.direction.xyz);
    PlumeGlowOut o;
    o.position = f.viewProjection * float4(p, 1.0);
    o.world = p;
    o.radius = length(radial);
    o.heat = d.direction.w;
    o.top = d.pivot.w;
    return o;
}

// Whether the view ray (the camera at the origin) reaches the chamber's
// surface at camera-relative `world`, `depth` into the nozzle whose exit's
// centre is `exitC` (axis `ax`, downstream), through the exit (radius re)
// and the throat (rt, `throat` deep) (ChamberGlow): it crosses the throat's
// plane within it before the surface, and the exit's plane within it, or
// starts inside the bell. Both apertures passed, the line of sight is clear:
// the bell narrows from one to the other.
inline bool plume_chamberSeen(float3 world, float3 exitC, float3 ax, float depth, float throat, float rt, float re) {
    if (depth <= throat) { return true; }
    float3 ray = normalize(world);
    float along = dot(ray, ax);
    if (abs(along) < 1e-6) { return false; }
    float3 centre = exitC - ax * throat;
    float t = dot(centre, ax) / along;
    if (t <= 0.0 || t >= length(world) || length(ray * t - centre) > rt + 0.004) { return false; }
    float cameraDepth = dot(exitC, ax);
    if (cameraDepth < 0.0) {
        float te = cameraDepth / along;
        return te > 0.0 && length(ray * te - exitC) <= re;
    }
    return length(exitC - ax * cameraDepth) <= re;
}

fragment float4 plume_glow_fragment(PlumeGlowOut in [[stage_in]],
                                    constant FrameUniforms &frame [[buffer(ORBIT_BUFFER_FRAME)]],
                                    constant AtmosphereUniforms &air [[buffer(ORBIT_BUFFER_ATMOSPHERE)]],
                                    constant PlumeFrame &pf [[buffer(0)]],
                                    constant PlumeGlowDraw &d [[buffer(1)]],
                                    texture3d<float> froxels [[texture(ORBIT_TEXTURE_AERIAL_PERSPECTIVE)]],
                                    sampler linear [[sampler(ORBIT_SAMPLER_LINEAR_CLAMP)]]) {
    float3 c;
    if (d.chamberAxis.w > 0.0) {
        // ChamberGlow: the chamber's surfaces behind the throat show the
        // hot gas between the throat and them (the convergent section, the
        // chamber wall, the injector face): the gas side only, not the
        // engine's outer wall about it (ChamberGlow.luminance).
        float3 ax = d.chamberAxis.xyz;
        float3 rel = in.world - d.chamberExit.xyz;
        float depth = -dot(rel, ax);
        float r = length(rel + ax * depth);
        float throat = d.chamberExit.w, injector = d.chamberAxis.w, rc = d.chamberLight.w;
        float rt = d.chamberThroat.x, convergent = d.chamberThroat.y;
        float gas = mix(rt, rc, clamp((depth - throat) / max(convergent - throat, 1e-6), 0.0, 1.0));
        if (depth < throat - 0.005 || depth > injector + 0.01 || r > gas + 0.004) { return float4(0.0); }
        // Seen through the exit and the throat (else the chamber's gas side
        // shows through the engine's wall by the glow pass's depth bias in
        // views from the side).
        if (!plume_chamberSeen(in.world, d.chamberExit.xyz, ax, depth, throat, rt, d.chamberThroat.z)) {
            return float4(0.0);
        }
        float cosine = max(abs(dot(normalize(in.world), ax)), 0.2);
        float path = min(max(depth - throat, 0.0) / cosine, 2.0 * (injector - throat) + 2.0 * rc);
        c = d.chamberLight.rgb * path;
    } else {
        // NozzleGlow.temperature: 1,480 K at the top, r^-0.45 down the
        // bell, a radiating wall's T^4 moving with the heat.
        float steady = 1480.0 * pow(max(in.radius, in.top) / max(in.top, 1e-4), -0.45);
        float a4 = 300.0 * 300.0 * 300.0 * 300.0;
        float t = pow(a4 + max(in.heat, 0.0) * (steady * steady * steady * steady - a4), 0.25);
        c = 0.8 * plume_blackbody(t, pf);
    }
    if (pf.params.y > 0.5) {
        float4 haze = atmo_aerialPerspective(froxels, linear, in.position.xy * frame.viewport.zw, length(in.world), air);
        c *= haze.a;
    }
    c *= frame.exposure.x;
    if (orbit_isNotFinite(c)) { c = float3(0.0); }
    return float4(min(max(c, float3(0.0)), float3(6.0e4)), 0.0);
}
"""#

extension ShaderModule {
    public static let plume = ShaderModule(name: "Plume",
                                           headers: [.effectSlots, .atmosphereCommon, .shadowCommon, .cloudShadow,
                                                     .sphericalHarmonics, .gaussianMedium],
                                           source: plumeShaderSource)
}
