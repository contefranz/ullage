// GPU particles (track P3 owns this module): the emit, simulate and compact
// kernels, the three render classes (additive streaks at full resolution,
// smoke through R6's OIT layer, as P3's billboards or LR4's Gaussian sprites,
// chunks in the opaque pass), the volume noise, and the self-test's golden
// kernels. The physics mirrors OrbitCore's
// ParticlePhysics and ParticleKinematics, and the sampling OrbitScene's
// EmitSampler, line for line; ParticleSystem.swift and EffectAnchors.swift
// hold the Swift mirrors of the structs. Radiance is linear light (cd/m²)
// times FrameUniforms.exposure.x, held below 6e4 (R1's rule).
let particleShaderSource = #"""
// ---------------------------------------------------------- particles ---

struct Particle {
    float4 positionRadius;   // xyz: relative to its anchor (m, anchor axes), w: radius (m)
    float4 velocityAge;      // xyz: relative to its anchor (m/s), w: age (s)
    packed_float3 state;     // x: lifetime (s), y: temperature (K), z: spawn radius (m); a Gaussian sprite's
                             // extinction cross-section (m²)
    uint packed;             // bits 0-5 material, 6-13 anchor, 14-15 frames shown past its lifetime, 16-31 look seed
                             // (a Gaussian sprite's: 16-23, and 24-31 its droplets' share of its extinction, /255)
};

struct ParticleMaterial {
    float4 albedo;           // rgb, w: render class (0 streak, 1 smoke, 2 chunk)
    float4 emission;         // rgb: cd/m², w: the temperature it is given at (K; 0: fixed)
    float4 look;             // x: optical depth at spawn, y: HG g, z: fade in, w: fade out (lifetime fractions)
    float4 motion;           // x: density (kg/m³; 0 gas parcel), y: Cd, z: buoyancy, w: entrainment α
    float4 thermal;          // x: spread rate (m/s), y: cooling time (s; < 0 none), z: 1 sublimates, w: flags (1 flash,
                             // 2 killed at ground, 4 a Gaussian sprite)
    float4 shape;            // x: streak time (s), y: chunk shape (0 plate, 1 tetrahedron), z: chunk aspect, w: spin (rad/s);
                             // a Gaussian sprite's x: noise depth, y: droplets' albedo, z: their asymmetry
};

struct ParticleAnchor {
    float4 origin;           // xyz: camera-relative (m), w: 1 live, 2 live and lit by the Sun above any air (the studio)
    float4 toWorld0;         // anchor axes to world, columns; w: 1 when it falls freely (at `gravity`)
    float4 toWorld1;
    float4 toWorld2;
    float4 up;               // xyz: unit (anchor axes), w: the origin's altitude (m)
    float4 east;             // xyz: unit, w: the ground's altitude (m)
    float4 north;            // xyz: unit, w: the body's radius (m)
    float4 gravity;          // xyz: the body's gravity at the origin (m/s², anchor axes), w: air profile (-1: vacuum)
    float4 air;              // xyz: the air's velocity at the origin less the wind (m/s), w: sunlit fraction
    float4 rotation;         // xyz: the body's rotation (rad/s; free fall only), w: ice's temperature in vacuum (K)
};

struct ParticleRequest {
    float4 origin;           // xyz: the source now (anchor axes, m), w: shape (0 point, 1 ball, 2 sphere, 3 disc, 4 ring, 5 band, 6 line)
    float4 axis;             // xyz: unit, w: shape's first parameter (m)
    float4 shape;            // x: shape's second parameter (m), y: 1 radial, z: spread (rad), w: temperature (K; 0 the air's)
    float4 speed;            // xy: speed range (m/s), zw: radius range (m)
    float4 velocity;         // xyz: added (m/s), w: lifetime's lower bound (s)
    float4 sourceVelocity;   // xyz, w: lifetime's upper bound (s)
    float4 sourceAcceleration; // xyz, w: ages' lower bound (s)
    float4 ages;             // x: ages' upper bound (s), y: count, z: a Gaussian sprite's extinction cross-section
                             // (m²; 0 the material's), w: its droplets' share of it
    uint4 ids;               // x: material, y: anchor, z: seed, w: its first particle's index among the frame's
};

struct ParticleFrame {
    float4 time;             // x: dt (s), y: turbulence time (s), z: 1 holds flashes, w: 1 advances
    uint4 counts;            // x: capacity, y: particles to emit, z: requests, w: the current alive list (0 or 1)
    uint4 limits;            // x: chunks drawn at most, y: substeps at most, z: anchors
    float4 view;             // x: 1 culls against the frame's view (FrameUniforms), y: the faintest streak drawn
                             // (its brightest, pre-exposed: ParticleSystem.faintestStreak), z: the Gaussian
                             // sprites' shading (1 High's, 0 the Medium tier's: ParticleSystem.gaussianShading)
    float4 noise;            // xyz: the volume noise's drift on the turbulence clock (tiles, EffectTimeRules.noiseDrift)
};

#define PARTICLE_COUNTER_FREE 0
#define PARTICLE_COUNTER_ALIVE 1      // + list
#define PARTICLE_COUNTER_DRAW 3       // + render class
#define PARTICLE_COUNTER_EMITTED 6
#define PARTICLE_COUNTER_DROPPED 7
#define PARTICLE_COUNTERS 8
#define PARTICLE_CLASS_STREAK 0
#define PARTICLE_CLASS_SMOKE 1
#define PARTICLE_CLASS_CHUNK 2
#define PARTICLE_FLAG_FLASH 1u
#define PARTICLE_FLAG_GROUND 2u
#define PARTICLE_FLAG_GAUSSIAN 4u
#define PARTICLE_NO_DRAG 1e30
#define PARTICLE_AIR_LEVELS 64
#define PARTICLE_AIR_TOP 100000.0
#define PARTICLE_VACUUM_TEMPERATURE 3.0
#define PARTICLE_FLASH_HOLD_FRAMES 3u
#define PARTICLE_ADIABATIC 0.2857             // R / cp of dry air
#define PARTICLE_EXPANSION 0.4                // γ - 1 of a cloud spreading into vacuum
#define PARTICLE_STREAK_MIN_PIXELS 3.0        // a streak's least width
#define PARTICLE_GAUSSIAN_SIGMA (1.0 / 3.0)   // a Gaussian sprite's sigma over its radius (GaussianSprite)
#define PARTICLE_GAUSSIAN_EXTENT 2.0          // its quad's largest half-size over its radius
#define PARTICLE_GAUSSIAN_EDGE 0.01           // the column its quad reaches out to

inline uint particle_materialIndex(uint p) { return p & 63u; }
inline uint particle_anchorIndex(uint p) { return (p >> 6) & 255u; }
inline uint particle_shown(uint p) { return (p >> 14) & 3u; }
inline uint particle_lookSeed(uint p) { return p >> 16; }
inline bool particle_isGaussian(device const ParticleMaterial &m) {
    return (uint(m.thermal.w) & PARTICLE_FLAG_GAUSSIAN) != 0u;
}
inline uint particle_pack(uint m, uint a, uint shown, uint seed) {
    return (m & 63u) | ((a & 255u) << 6) | ((min(shown, 3u) & 3u) << 14) | ((seed & 0xffffu) << 16);
}

// ------------------------------------------------------------ physics ---
// ParticlePhysics and ParticleKinematics in Float.

struct ParticleAir {
    float density;           // kg/m³
    float temperature;       // K
    float pressure;          // Pa
    float3 velocity;         // m/s, anchor axes
};

struct ParticleState {
    float3 position;
    float3 velocity;
    float radius;
    float temperature;
};

inline ParticleAir particle_vacuum() {
    ParticleAir a;
    a.density = 0.0;
    a.temperature = PARTICLE_VACUUM_TEMPERATURE;
    a.pressure = 0.0;
    a.velocity = float3(0.0);
    return a;
}

// (1 - e^-s)/s and (s - 1 + e^-s)/s², by their series where s is small.
inline float2 particle_phi(float s) {
    if (s < 0.05) {
        float one = 1.0 - s * (0.5 - s * (1.0 / 6.0 - s * (1.0 / 24.0 - s / 120.0)));
        float two = 0.5 - s * (1.0 / 6.0 - s * (1.0 / 24.0 - s * (1.0 / 120.0 - s / 720.0)));
        return float2(one, two);
    }
    float one = (1.0 - exp(-s)) / s;
    return float2(one, (1.0 - one) / s);
}

// P1's exact linear-drag step (ParticleKinematics.step); tau PARTICLE_NO_DRAG is ballistic.
inline void particle_step(thread float3 &x, thread float3 &v, float3 air, float3 g, float tau, float dt) {
    float s = dt / max(tau, 1e-9);
    float2 p = particle_phi(s);
    float decay = exp(-s);
    float3 slip = v - air;
    float3 nv = air + slip * decay + g * (dt * p.x);
    x = x + air * dt + slip * (dt * p.x) + g * (dt * dt * p.y);
    v = nv;
}

inline float particle_tau(device const ParticleMaterial &m, float r, float t, ParticleAir a, float speed) {
    if (a.density <= 0.0 || speed <= 0.0 || m.motion.y <= 0.0) { return PARTICLE_NO_DRAG; }
    float ratio = m.motion.x > 0.0 ? m.motion.x / a.density : a.temperature / max(t, 1.0);
    return 8.0 * ratio * r / (3.0 * m.motion.y * speed);
}

inline float particle_terminalTime(device const ParticleMaterial &m, float r, float t, ParticleAir a, float g) {
    if (a.density <= 0.0 || g <= 0.0 || m.motion.y <= 0.0) { return PARTICLE_NO_DRAG; }
    float ratio = m.motion.x > 0.0 ? m.motion.x / a.density : a.temperature / max(t, 1.0);
    return sqrt(8.0 * ratio * r / (3.0 * m.motion.y * g));
}

inline float3 particle_effectiveGravity(device const ParticleMaterial &m, float t, ParticleAir a, float3 g) {
    if (a.density <= 0.0 || m.motion.z == 0.0) { return g; }
    float rho = m.motion.x > 0.0 ? m.motion.x : a.density * a.temperature / max(t, 1.0);
    return g * (1.0 - m.motion.z * a.density / max(rho, 1e-12));
}

// Murphy and Koop's vapour pressure over ice (Pa) and Hertz-Knudsen with
// diffusion in series, solved exactly over the step (ParticlePhysics.sublimatedRadius).
inline float particle_sublimatedRadius(float r, float dt, float ts, ParticleAir a) {
    if (r <= 0.0) { return 0.0; }
    const float r0 = 461.5233;              // R / M of water, J/(kg K)
    float pv = exp(9.550426 - 5723.265 / ts + 3.53068 * log(ts) - 0.00728332 * ts);
    float excess = pv / (r0 * ts);
    float k = sqrt(r0 * ts / (2.0 * M_PI_F));
    float invD = a.pressure > 0.0 ? a.pressure / (2.11e-5 * pow(max(a.temperature, 1.0) / 273.15, 1.94) * 101325.0) : 0.0;
    float invK = 1.0 / k;
    float f = r * invK + 0.5 * r * r * invD - excess * dt / 917.0;
    if (f <= 0.0) { return 0.0; }
    return 2.0 * f / (invK + sqrt(invK * invK + 2.0 * f * invD));
}

// ParticlePhysics.grown: entrainment and spreading; the gas mixed as an ideal
// gas at the air's pressure (r³ (1 - Ta/T) kept), or cooled adiabatically
// spreading into vacuum; then relaxed to the air's temperature.
inline float2 particle_grown(ParticleState s, device const ParticleMaterial &m, ParticleAir a, float h, float path) {
    bool vacuum = a.density <= 0.0;
    float radius = s.radius + (vacuum ? 0.0 : m.motion.w * path) + m.thermal.x * h;
    float ambient = vacuum ? PARTICLE_VACUUM_TEMPERATURE : a.temperature;
    float t = s.temperature;
    if (radius > s.radius && s.radius > 0.0 && t > 0.0) {
        float q = s.radius / radius, q3 = q * q * q;
        t = vacuum ? t * pow(q3, PARTICLE_EXPANSION) : ambient / (1.0 - q3 * (1.0 - ambient / t));
    }
    if (m.thermal.y >= 0.0) { t = ambient + (t - ambient) * (m.thermal.y > 0.0 ? exp(-h / m.thermal.y) : 0.0); }
    return float2(radius, t);
}

// The frame an anchor's particles move in (ParticlePhysics.Environment):
// x the body's gravity, y the anchor's own acceleration (gravity in free
// fall), z the still air's (ω × (ω × r) about a turning body, in free fall).
struct ParticleFrameMotion {
    float3 gravity;
    float3 frame;
    float3 air;
};

inline ParticleFrameMotion particle_frameMotion(device const ParticleAnchor &an) {
    ParticleFrameMotion f;
    f.gravity = an.gravity.xyz;
    bool falls = an.toWorld0.w > 0.5;
    f.frame = falls ? an.gravity.xyz : float3(0.0);
    float3 r = an.up.xyz * an.north.w;
    f.air = falls ? cross(an.rotation.xyz, cross(an.rotation.xyz, r)) : float3(0.0);
    return f;
}

// ParticlePhysics.airMotion: the air's velocity at time t from the frame's
// epoch, and its acceleration (its own less the frame's), zero in vacuum.
inline void particle_airMotion(ParticleAir a, ParticleFrameMotion f, float t, thread float3 &u, thread float3 &c) {
    if (a.density <= 0.0) {
        u = float3(0.0);
        c = float3(0.0);
        return;
    }
    c = f.air - f.frame;
    u = a.velocity + c * t;
}

// ParticlePhysics.slipGravity: the turning air's effective gravity less
// buoyancy in air; gravity less the frame's fall in vacuum.
inline float3 particle_slipGravity(device const ParticleMaterial &m, float t, ParticleAir a, ParticleFrameMotion f) {
    return a.density <= 0.0 ? f.gravity - f.frame : particle_effectiveGravity(m, t, a, f.gravity - f.air);
}

inline float particle_shortest(ParticleState s, device const ParticleMaterial &m, ParticleFrameMotion f,
                               ParticleAir a, float t) {
    float3 u, c;
    particle_airMotion(a, f, t, u, c);
    float gs = length(particle_slipGravity(m, s.temperature, a, f));
    float tau = particle_tau(m, s.radius, s.temperature, a, length(s.velocity - u));
    return min(tau, particle_terminalTime(m, s.radius, s.temperature, a, gs));
}

// ParticlePhysics.schedule: x = first piece, y = ratio, z = count.
inline float3 particle_schedule(float dt, float shortest, int most) {
    if (!(shortest < PARTICLE_NO_DRAG * 0.5) || shortest <= 0.0 || dt <= 2.0 * shortest) { return float3(dt, 1.0, 1.0); }
    float x = dt / shortest, n = float(most);
    if (x <= 2.0 * n) {
        float count = ceil(x / 2.0);
        return float3(dt / count, 1.0, count);
    }
    float s2 = pow(2.0, n) - 1.0;
    if (s2 <= x) { return float3(dt / s2, 2.0, n); }
    float lo = 1.0, hi = 2.0;
    for (int k = 0; k < 40; k++) {
        float mid = 0.5 * (lo + hi);
        if ((pow(mid, n) - 1.0) / (mid - 1.0) < x) { lo = mid; } else { hi = mid; }
    }
    float q = 0.5 * (lo + hi);
    return float3(dt / ((pow(q, n) - 1.0) / (q - 1.0)), q, n);
}

// ParticlePhysics.slipStep: the exact linear step of the slip through air
// moving at u0 and accelerating at c.
inline void particle_slipStep(thread float3 &x, thread float3 &v, thread float3 &slip, thread float3 &slipVelocity,
                              float3 u0, float3 c, float3 g, float tau, float h) {
    float3 wx = float3(0.0), wv = v - u0;
    particle_step(wx, wv, float3(0.0), g, tau, h);
    x = x + u0 * h + c * (0.5 * h * h) + wx;
    v = u0 + c * h + wv;
    slip = wx;
    slipVelocity = wv;
}

// ParticlePhysics.substep, starting at time t from the frame's epoch.
inline ParticleState particle_substep(ParticleState s, device const ParticleMaterial &m, ParticleFrameMotion f,
                                      float iceVacuum, ParticleAir a, float h, float t) {
    float3 u0, c;
    particle_airMotion(a, f, t, u0, c);
    float start = length(s.velocity - u0);
    float3 g0 = particle_slipGravity(m, s.temperature, a, f);
    float tau0 = particle_tau(m, s.radius, s.temperature, a, start);
    float3 px = s.position, pv = s.velocity, pSlip, pSlipV;
    particle_slipStep(px, pv, pSlip, pSlipV, u0, c, g0, tau0, h);
    float2 guess = particle_grown(s, m, a, h, length(pSlip));
    float radius = 0.5 * (s.radius + guess.x), temperature = 0.5 * (s.temperature + guess.y);
    float3 g = particle_slipGravity(m, temperature, a, f);
    float tau = particle_tau(m, radius, temperature, a, 0.5 * (start + length(pSlipV)));
    float3 x = s.position, v = s.velocity, slip, slipV;
    particle_slipStep(x, v, slip, slipV, u0, c, g, tau, h);
    float2 after = particle_grown(s, m, a, h, length(slip));
    ParticleState next;
    next.position = x;
    next.velocity = v;
    next.radius = after.x;
    next.temperature = after.y;
    if (m.thermal.z > 0.0) {
        next.radius = particle_sublimatedRadius(next.radius, h, a.density <= 0.0 ? iceVacuum : a.temperature, a);
    }
    return next;
}

// ------------------------------------------------------------ anchors ---

// A particle's altitude (AnchorFrame.altitude(of:)).
inline float particle_altitude(device const ParticleAnchor &an, float3 p) {
    float along = dot(p, an.up.xyz);
    float3 across = p - an.up.xyz * along;
    return an.up.w + along + dot(across, across) / (2.0 * max(an.north.w, 1.0));
}

inline float particle_logLinear(float a, float b, float w) {
    return a > 1e-30 && b > 1e-30 ? exp(mix(log(a), log(b), w)) : mix(a, b, w);
}

// Where a free-fall anchor was at time t (s from the frame's epoch,
// negative before it), from where it is then: v t + ½ g t², its velocity
// v = ω × r − air (AnchorFrame.environment's frameVelocity); zero for the others.
inline float3 particle_frameDisplacement(device const ParticleAnchor &an, float t) {
    if (an.toWorld0.w < 0.5) { return float3(0.0); }
    float3 v = cross(an.rotation.xyz, an.up.xyz * an.north.w) - an.air.xyz;
    return v * t + 0.5 * an.gravity.xyz * t * t;
}

// The air a particle at p met at time t (s from the frame's epoch):
// AnchorFrame.air(at:) where the particle then was, p plus the anchor's
// displacement since, so a parcel in a climbing or falling anchor reads the
// profile at its own altitude. The velocity is the epoch's; airMotion
// carries it back to t.
inline ParticleAir particle_air(device const ParticleAnchor &an, device const float4 *profiles, float3 p0, float t) {
    ParticleAir o = particle_vacuum();
    int profile = int(an.gravity.w);
    if (profile < 0) { return o; }
    float3 p = p0 + particle_frameDisplacement(an, t);
    float h = max(particle_altitude(an, p), 0.0);
    if (h >= PARTICLE_AIR_TOP) { return o; }
    float u = sqrt(h / PARTICLE_AIR_TOP) * float(PARTICLE_AIR_LEVELS - 1);
    int i = min(int(u), PARTICLE_AIR_LEVELS - 2);
    float x0 = float(i) / float(PARTICLE_AIR_LEVELS - 1), x1 = float(i + 1) / float(PARTICLE_AIR_LEVELS - 1);
    float h0 = PARTICLE_AIR_TOP * x0 * x0, h1 = PARTICLE_AIR_TOP * x1 * x1;
    float w = clamp((h - h0) / (h1 - h0), 0.0, 1.0);
    device const float4 *levels = profiles + profile * PARTICLE_AIR_LEVELS * 2;
    float4 a0 = levels[i * 2], a1 = levels[i * 2 + 2], w0 = levels[i * 2 + 1], w1 = levels[i * 2 + 3];
    o.density = particle_logLinear(a0.x, a1.x, w);
    o.temperature = mix(a0.y, a1.y, w);
    o.pressure = particle_logLinear(a0.z, a1.z, w);
    if (o.density <= 0.0) { return particle_vacuum(); }
    float2 wind = mix(w0.xy, w1.xy, w);
    o.velocity = an.air.xyz + cross(an.rotation.xyz, p) + an.east.xyz * wind.x + an.north.xyz * wind.y;
    return o;
}

// ParticlePhysics.advance, the air looked up in the anchor's profile at each
// piece's start, and a gas parcel cooled or warmed adiabatically with the
// air's pressure between pieces.
inline ParticleState particle_advance(ParticleState s, device const ParticleMaterial &m, device const ParticleAnchor &an,
                                      device const float4 *profiles, float dt, int most) {
    if (dt <= 0.0) { return s; }
    ParticleFrameMotion f = particle_frameMotion(an);
    ParticleAir a = particle_air(an, profiles, s.position, -dt);
    float3 plan = particle_schedule(dt, particle_shortest(s, m, f, a, -dt), most);
    int count = int(plan.z);
    float elapsed = 0.0, h = plan.x;
    for (int k = 0; k < count; k++) {
        if (s.radius <= 0.0) { break; }
        float step = k == count - 1 ? dt - elapsed : h;
        s = particle_substep(s, m, f, an.rotation.w, a, step, elapsed - dt);
        elapsed += step;
        h *= plan.y;
        ParticleAir next = particle_air(an, profiles, s.position, elapsed - dt);
        if (m.motion.x <= 0.0 && a.density > 0.0 && next.density > 0.0 && a.pressure > 0.0 && next.pressure > 0.0) {
            s.temperature *= pow(next.pressure / a.pressure, PARTICLE_ADIABATIC);
        }
        a = next;
    }
    return s;
}

// FlashHold.isAlive.
inline bool particle_isAlive(float age, float lifetime, uint shown, bool flash, bool holds) {
    return age < lifetime || (flash && holds && shown < PARTICLE_FLASH_HOLD_FRAMES);
}

// ----------------------------------------------------------- sampling ---
// EmitSampler and ParticleRandom.

inline uint particle_pcg(uint v) {
    uint state = v * 747796405u + 2891336453u;
    uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return (word >> 22u) ^ word;
}

inline float particle_uniform(thread uint &state) {
    state = particle_pcg(state);
    return float(state >> 8) / 16777216.0;
}

inline void particle_basis(float3 axis, thread float3 &u, thread float3 &v) {
    float3 helper = abs(axis.z) < 0.9 ? float3(0, 0, 1) : float3(1, 0, 0);
    u = normalize(cross(helper, axis));
    v = cross(axis, u);
}

inline float3 particle_cone(float3 axis, float spread, float u1, float u2) {
    float3 u, v;
    particle_basis(axis, u, v);
    float c = 1.0 - u1 * (1.0 - cos(clamp(spread, 0.0, M_PI_F)));
    float s = sqrt(max(0.0, 1.0 - c * c)), phi = 2.0 * M_PI_F * u2;
    return (u * cos(phi) + v * sin(phi)) * s + axis * c;
}

struct ParticleSpawn {
    float3 position;
    float3 velocity;
    float radius;
    float lifetime;
    float age;
    uint seed;
};

inline ParticleSpawn particle_sample(device const ParticleRequest &r, uint i) {
    uint state = particle_pcg(r.ids.z ^ particle_pcg(i + 0x9E3779B9u));
    uint own = state;
    float x[10];
    for (int k = 0; k < 10; k++) { x[k] = particle_uniform(state); }
    float3 axis = length(r.axis.xyz) > 0.0 ? normalize(r.axis.xyz) : float3(0, 0, 1);
    float3 u, v;
    particle_basis(axis, u, v);
    int kind = int(r.origin.w);
    float a = r.axis.w, b = r.shape.x;
    float phi = 2.0 * M_PI_F * x[1];
    float3 around = u * cos(phi) + v * sin(phi);
    float3 offset = float3(0.0), outward = axis;
    if (kind == 1 || kind == 2) {
        float z = 2.0 * x[0] - 1.0, s = sqrt(max(0.0, 1.0 - z * z)), psi = 2.0 * M_PI_F * x[2];
        float3 d = (u * cos(psi) + v * sin(psi)) * s + axis * z;
        offset = d * (kind == 1 ? a * pow(x[3], 1.0 / 3.0) : a);
        outward = d;
    } else if (kind == 3) {
        offset = around * (a * sqrt(x[0]));
        outward = around;
    } else if (kind == 4) {
        float inner = max(0.0, a - 0.5 * b), outer = a + 0.5 * b;
        offset = around * sqrt(inner * inner + x[0] * (outer * outer - inner * inner));
        outward = around;
    } else if (kind == 5) {
        offset = around * a + axis * ((x[0] - 0.5) * b);
        outward = around;
    } else if (kind == 6) {
        offset = axis * (a * x[0]);
        outward = around;
    } else {
        float z = 2.0 * x[0] - 1.0, s = sqrt(max(0.0, 1.0 - z * z)), psi = 2.0 * M_PI_F * x[2];
        outward = (u * cos(psi) + v * sin(psi)) * s + axis * z;
    }
    float3 heading = particle_cone(r.shape.y > 0.5 ? outward : axis, r.shape.z, x[4], x[5]);
    float speed = r.speed.x + x[6] * (r.speed.y - r.speed.x);
    float n = max(r.ages.y, 1.0);
    ParticleSpawn o;
    o.age = r.sourceAcceleration.w + (float(i) + x[7]) / n * (r.ages.x - r.sourceAcceleration.w);
    o.radius = r.speed.z + x[8] * (r.speed.w - r.speed.z);
    o.lifetime = r.velocity.w + x[9] * (r.sourceVelocity.w - r.velocity.w);
    float3 source = r.origin.xyz - r.sourceVelocity.xyz * o.age + r.sourceAcceleration.xyz * (0.5 * o.age * o.age);
    float3 sourceVelocity = r.sourceVelocity.xyz - r.sourceAcceleration.xyz * o.age;
    o.position = source + offset;
    o.velocity = sourceVelocity + r.velocity.xyz + heading * speed;
    o.seed = own;
    return o;
}

// ------------------------------------------------------------ kernels ---

kernel void particle_reset(device uint *freeList [[buffer(5)]],
                           device atomic_uint *counters [[buffer(1)]],
                           constant ParticleFrame &pf [[buffer(2)]],
                           uint id [[thread_position_in_grid]]) {
    uint capacity = pf.counts.x;
    if (id < capacity) { freeList[id] = capacity - 1u - id; }
    if (id == 0) {
        for (uint k = 0; k < PARTICLE_COUNTERS; k++) {
            atomic_store_explicit(&counters[k], k == PARTICLE_COUNTER_FREE ? capacity : 0u, memory_order_relaxed);
        }
    }
}

kernel void particle_begin(device atomic_uint *counters [[buffer(1)]],
                           constant ParticleFrame &pf [[buffer(2)]],
                           uint id [[thread_position_in_grid]]) {
    if (id != 0) { return; }
    uint next = 1u - pf.counts.w;
    atomic_store_explicit(&counters[PARTICLE_COUNTER_ALIVE + next], 0u, memory_order_relaxed);
    for (uint c = 0; c < 3; c++) { atomic_store_explicit(&counters[PARTICLE_COUNTER_DRAW + c], 0u, memory_order_relaxed); }
    atomic_store_explicit(&counters[PARTICLE_COUNTER_EMITTED], 0u, memory_order_relaxed);
    atomic_store_explicit(&counters[PARTICLE_COUNTER_DROPPED], 0u, memory_order_relaxed);
}

inline float particle_phase(float cosTheta, float g);
inline float3 particle_emission(device const ParticleMaterial &m, float temperature);
inline float particle_fade(device const ParticleMaterial &m, float age, float lifetime);

// Whether a live particle is drawn this frame (it is simulated either way):
// the bound of what its class draws in the view, and a streak bright enough
// to see at this exposure (its glint taken with the Sun above any air, an
// upper bound). The bound: a streak's capsule (its trail, and its width,
// at least PARTICLE_STREAK_MIN_PIXELS, about the head and the tail); a
// plate chunk's corners, r √(2 + aspect²); a puff's or a tetrahedron's r.
inline bool particle_drawn(float3 p, float3 v, float radius, float temperature, float age, float lifetime,
                           device const ParticleMaterial &m, device const ParticleAnchor &an,
                           constant ParticleFrame &pf, constant FrameUniforms &frame) {
    if (pf.view.x < 0.5) { return true; }
    float3x3 toWorld = float3x3(an.toWorld0.xyz, an.toWorld1.xyz, an.toWorld2.xyz);
    float3 world = an.origin.xyz + toWorld * p;
    uint c = min(uint(m.albedo.w), 2u);
    float3 q = (frame.view * float4(world, 0.0)).xyz;
    float depth = -q.z;
    float ty = frame.camera.y, tx = ty * frame.camera.z;
    float reach = radius;
    float width = 0.0, len = 0.0;
    if (c == PARTICLE_CLASS_STREAK) {
        float pixel = max(depth, frame.camera.x) * 2.0 * ty * frame.viewport.w;
        width = max(2.0 * radius, PARTICLE_STREAK_MIN_PIXELS * pixel);
        float3 ray = normalize(world), trail = (toWorld * v) * m.shape.x;
        len = length(trail - ray * dot(trail, ray));
        reach = length(trail) + width;
    } else if (c == PARTICLE_CLASS_CHUNK && m.shape.y < 0.5) {
        reach = radius * sqrt(2.0 + m.shape.z * m.shape.z);
    } else if (c == PARTICLE_CLASS_SMOKE && particle_isGaussian(m)) {
        reach = PARTICLE_GAUSSIAN_EXTENT * radius;
    }
    if (depth < -reach) { return false; }
    if (abs(q.x) - reach * sqrt(1.0 + tx * tx) > depth * tx) { return false; }
    if (abs(q.y) - reach * sqrt(1.0 + ty * ty) > depth * ty) { return false; }
    if (c == PARTICLE_CLASS_STREAK) {
        float h = 0.5 * width;
        float coverage = M_PI_F * radius * radius / (16.0 / 15.0 * h * len + M_PI_F / 3.0 * h * h);
        float shown = age < lifetime ? age : 0.5 * lifetime;
        float3 glint = m.albedo.rgb * frame.sunIlluminance.rgb
            * particle_phase(dot(frame.sunDirection.xyz, normalize(world)), m.look.y);
        float3 light = (particle_emission(m, temperature) + glint) * particle_fade(m, shown, lifetime);
        // Its brightest, pre-exposed (the profile's peak is 1), against the
        // faintest drawn.
        if (max(light.r, max(light.g, light.b)) * coverage * frame.exposure.x < pf.view.y) { return false; }
    }
    return true;
}

// Appends a live particle to the next alive list and, drawn, to its class's
// draw list.
inline void particle_append(uint index, uint renderClass, bool drawn, device uint *aliveOut,
                            device uint *drawLists, device atomic_uint *counters, constant ParticleFrame &pf) {
    uint next = 1u - pf.counts.w;
    uint k = atomic_fetch_add_explicit(&counters[PARTICLE_COUNTER_ALIVE + next], 1u, memory_order_relaxed);
    aliveOut[k] = index;
    if (!drawn) { return; }
    uint c = min(renderClass, 2u);
    uint d = atomic_fetch_add_explicit(&counters[PARTICLE_COUNTER_DRAW + c], 1u, memory_order_relaxed);
    uint most = c == PARTICLE_CLASS_CHUNK ? pf.limits.x : pf.counts.x;
    if (d < most) { drawLists[c * pf.counts.x + d] = index; }
}

inline bool particle_dead(ParticleState s, float age, float lifetime, uint shown, device const ParticleMaterial &m,
                          device const ParticleAnchor &an, constant ParticleFrame &pf) {
    uint flags = uint(m.thermal.w);
    if (an.origin.w < 0.5 || s.radius <= 0.0) { return true; }
    if (orbit_isNotFinite(s.position) || orbit_isNotFinite(s.velocity) || orbit_isNotFinite(s.radius)) { return true; }
    if (!particle_isAlive(age, lifetime, shown, (flags & PARTICLE_FLAG_FLASH) != 0u, pf.time.z > 0.5)) { return true; }
    return (flags & PARTICLE_FLAG_GROUND) != 0u && particle_altitude(an, s.position) < an.east.w;
}

kernel void particle_simulate(device Particle *particles [[buffer(0)]],
                              device const uint *aliveIn [[buffer(3)]],
                              device uint *aliveOut [[buffer(4)]],
                              device uint *freeList [[buffer(5)]],
                              device atomic_uint *counters [[buffer(1)]],
                              device uint *drawLists [[buffer(6)]],
                              constant ParticleFrame &pf [[buffer(2)]],
                              device const ParticleMaterial *materials [[buffer(7)]],
                              device const ParticleAnchor *anchors [[buffer(8)]],
                              device const float4 *profiles [[buffer(9)]],
                              constant FrameUniforms &frame [[buffer(ORBIT_BUFFER_FRAME)]],
                              uint id [[thread_position_in_grid]]) {
    uint count = atomic_load_explicit(&counters[PARTICLE_COUNTER_ALIVE + pf.counts.w], memory_order_relaxed);
    if (id >= count) { return; }
    uint index = aliveIn[id];
    Particle p = particles[index];
    // An anchor past this frame's table is gone: so is its particle.
    if (particle_anchorIndex(p.packed) >= pf.limits.z) {
        uint k = atomic_fetch_add_explicit(&counters[PARTICLE_COUNTER_FREE], 1u, memory_order_relaxed);
        freeList[k] = index;
        return;
    }
    uint mi = particle_materialIndex(p.packed), ai = particle_anchorIndex(p.packed);
    device const ParticleMaterial &m = materials[mi];
    device const ParticleAnchor &an = anchors[ai];
    ParticleState s;
    s.position = p.positionRadius.xyz;
    s.velocity = p.velocityAge.xyz;
    s.radius = p.positionRadius.w;
    s.temperature = p.state.y;
    float dt = pf.time.x, age = p.velocityAge.w, lifetime = p.state.x;
    uint shown = particle_shown(p.packed);
    if (an.origin.w > 0.5 && dt > 0.0) {
        s = particle_advance(s, m, an, profiles, dt, int(pf.limits.y));
        age += dt;
    }
    if (particle_dead(s, age, lifetime, shown, m, an, pf)) {
        uint k = atomic_fetch_add_explicit(&counters[PARTICLE_COUNTER_FREE], 1u, memory_order_relaxed);
        freeList[k] = index;
        return;
    }
    if (age >= lifetime && pf.time.w > 0.5) { shown += 1u; }
    p.positionRadius = float4(s.position, s.radius);
    p.velocityAge = float4(s.velocity, age);
    p.state.y = s.temperature;
    p.packed = particle_pack(mi, ai, shown, particle_lookSeed(p.packed));
    particles[index] = p;
    bool drawn = particle_drawn(s.position, s.velocity, s.radius, s.temperature, age, lifetime, m, an, pf, frame);
    particle_append(index, uint(m.albedo.w), drawn, aliveOut, drawLists, counters, pf);
}

kernel void particle_emit(device Particle *particles [[buffer(0)]],
                          device atomic_uint *counters [[buffer(1)]],
                          constant ParticleFrame &pf [[buffer(2)]],
                          device uint *aliveOut [[buffer(4)]],
                          device const uint *freeList [[buffer(5)]],
                          device uint *drawLists [[buffer(6)]],
                          device const ParticleMaterial *materials [[buffer(7)]],
                          device const ParticleAnchor *anchors [[buffer(8)]],
                          device const float4 *profiles [[buffer(9)]],
                          device const ParticleRequest *requests [[buffer(10)]],
                          constant FrameUniforms &frame [[buffer(ORBIT_BUFFER_FRAME)]],
                          uint id [[thread_position_in_grid]]) {
    if (id >= pf.counts.y || pf.counts.z == 0u) { return; }
    // The request this particle belongs to: the last whose first index is at most id.
    uint lo = 0, hi = pf.counts.z;
    while (hi - lo > 1u) {
        uint mid = (lo + hi) / 2u;
        if (requests[mid].ids.w <= id) { lo = mid; } else { hi = mid; }
    }
    device const ParticleRequest &r = requests[lo];
    uint i = id - r.ids.w;
    if (float(i) >= r.ages.y) { return; }
    if (r.ids.y >= pf.limits.z) { return; }
    uint mi = r.ids.x, ai = r.ids.y;
    device const ParticleMaterial &m = materials[mi];
    device const ParticleAnchor &an = anchors[ai];
    if (an.origin.w < 0.5) { return; }
    ParticleSpawn sp = particle_sample(r, i);
    uint flags = uint(m.thermal.w);
    bool flash = (flags & PARTICLE_FLAG_FLASH) != 0u, holds = pf.time.z > 0.5;
    // EffectTimeRules.spawns.
    if (!(sp.age < sp.lifetime || (flash && holds && sp.age < sp.lifetime + max(pf.time.x, 0.0)))) { return; }
    ParticleState s;
    s.position = sp.position;
    s.velocity = sp.velocity;
    s.radius = sp.radius;
    s.temperature = r.shape.w > 0.0 ? r.shape.w : particle_air(an, profiles, sp.position, -sp.age).temperature;
    s = particle_advance(s, m, an, profiles, sp.age, int(pf.limits.y));
    uint shown = sp.age >= sp.lifetime ? 1u : 0u;
    if (s.radius <= 0.0 || orbit_isNotFinite(s.position) || orbit_isNotFinite(s.velocity)) { return; }
    if ((flags & PARTICLE_FLAG_GROUND) != 0u && particle_altitude(an, s.position) < an.east.w) { return; }
    uint old = atomic_fetch_sub_explicit(&counters[PARTICLE_COUNTER_FREE], 1u, memory_order_relaxed);
    if (old == 0u || old > pf.counts.x) {
        atomic_fetch_add_explicit(&counters[PARTICLE_COUNTER_FREE], 1u, memory_order_relaxed);
        atomic_fetch_add_explicit(&counters[PARTICLE_COUNTER_DROPPED], 1u, memory_order_relaxed);
        return;
    }
    uint index = freeList[old - 1u];
    Particle p;
    p.positionRadius = float4(s.position, s.radius);
    p.velocityAge = float4(s.velocity, sp.age);
    // A Gaussian sprite keeps its extinction cross-section (GaussianSprite):
    // its request's, or its material's optical depth at its spawn radius,
    // tau 2 pi sigma^2 with sigma r / 3; and its droplets' share.
    float spawn = sp.radius;
    uint seed = sp.seed >> 16;
    if (particle_isGaussian(m)) {
        spawn = r.ages.z > 0.0 ? r.ages.z : m.look.x * 2.0 * M_PI_F * sp.radius * sp.radius / 9.0;
        seed = ((sp.seed >> 16) & 255u) | (uint(round(clamp(r.ages.w, 0.0, 1.0) * 255.0)) << 8);
    }
    p.state = packed_float3(sp.lifetime, s.temperature, spawn);
    p.packed = particle_pack(mi, ai, shown, seed);
    particles[index] = p;
    atomic_fetch_add_explicit(&counters[PARTICLE_COUNTER_EMITTED], 1u, memory_order_relaxed);
    bool drawn = particle_drawn(s.position, s.velocity, s.radius, s.temperature, sp.age, sp.lifetime, m, an, pf, frame);
    particle_append(index, uint(m.albedo.w), drawn, aliveOut, drawLists, counters, pf);
}

// The next frame's simulate dispatch and this frame's draws.
kernel void particle_compact(device atomic_uint *counters [[buffer(1)]],
                             constant ParticleFrame &pf [[buffer(2)]],
                             device uint *args [[buffer(11)]],
                             uint id [[thread_position_in_grid]]) {
    if (id != 0) { return; }
    uint next = 1u - pf.counts.w;
    uint alive = atomic_load_explicit(&counters[PARTICLE_COUNTER_ALIVE + next], memory_order_relaxed);
    args[0] = max((alive + 63u) / 64u, 1u);
    args[1] = 1u;
    args[2] = 1u;
    args[3] = 0u;
    // Streaks and smoke are 4-vertex triangle strips; chunks 36-vertex triangles.
    uint vertices[3] = {4u, 4u, 36u};
    for (uint c = 0; c < 3; c++) {
        uint drawn = atomic_load_explicit(&counters[PARTICLE_COUNTER_DRAW + c], memory_order_relaxed);
        uint most = c == PARTICLE_CLASS_CHUNK ? pf.limits.x : pf.counts.x;
        args[4 + 4 * c] = vertices[c];
        args[5 + 4 * c] = min(drawn, most);
        args[6 + 4 * c] = 0u;
        args[7 + 4 * c] = 0u;
    }
}

// --------------------------------------------------------------- looks ---

struct ParticleView {
    float3 world;            // camera-relative (m)
    float3 velocity;         // world axes, relative to the anchor (m/s)
    float radius;
    float age;               // its look's (FlashHold.displayAge)
    float lifetime;
    float temperature;
    float spawnRadius;
    uint material;
    uint anchor;
    uint seed;
};

inline ParticleView particle_view(device const Particle *particles, uint index, device const ParticleAnchor *anchors) {
    Particle p = particles[index];
    ParticleView o;
    o.material = particle_materialIndex(p.packed);
    o.anchor = particle_anchorIndex(p.packed);
    o.seed = particle_lookSeed(p.packed);
    device const ParticleAnchor &an = anchors[o.anchor];
    float3x3 toWorld = float3x3(an.toWorld0.xyz, an.toWorld1.xyz, an.toWorld2.xyz);
    o.world = an.origin.xyz + toWorld * p.positionRadius.xyz;
    o.velocity = toWorld * p.velocityAge.xyz;
    o.radius = p.positionRadius.w;
    o.lifetime = p.state.x;
    o.age = p.velocityAge.w < o.lifetime ? p.velocityAge.w : 0.5 * o.lifetime;
    o.temperature = p.state.y;
    o.spawnRadius = p.state.z;
    return o;
}

// Fading in and out over the material's fractions of the lifetime.
inline float particle_fade(device const ParticleMaterial &m, float age, float lifetime) {
    float t = clamp(age / max(lifetime, 1e-6), 0.0, 1.0);
    float in_ = m.look.z > 0.0 ? clamp(t / m.look.z, 0.0, 1.0) : 1.0;
    float out = m.look.w > 0.0 ? clamp((1.0 - t) / m.look.w, 0.0, 1.0) : 1.0;
    return in_ * out;
}

// Emission following (T / T0)^4.
inline float3 particle_emission(device const ParticleMaterial &m, float temperature) {
    float t = m.emission.w > 0.0 ? max(temperature, 0.0) / m.emission.w : 1.0, t2 = t * t;
    float k = t2 * t2;
    return m.emission.rgb * min(k, 64.0);
}

inline float particle_phase(float cosTheta, float g) {
    float d = 1.0 + g * g - 2.0 * g * cosTheta;
    return (1.0 - g * g) / (4.0 * M_PI_F * d * sqrt(max(d, 1e-6)));
}

// The Sun's lux per channel at an anchor's particles: through the air the
// camera is in (A2), or above any (and always in the studio); times the
// anchor's sunlit fraction.
inline float3 particle_sun(constant FrameUniforms &frame, constant AtmosphereUniforms &atmosphere,
                           device const ParticleAnchor &an) {
    bool above = an.origin.w > 1.5 || atmosphere.radii.w < 0.5;
    float3 sun = above ? frame.sunIlluminance.rgb : atmosphere.sunTransmitted.rgb * atmosphere.sunTransmitted.w;
    return sun * an.air.w;
}

// ------------------------------------------------------------- streaks ---
// Additive, full resolution, after the effect composite: a quad along the
// motion over the material's streak time, at least 3 pixels wide (its
// profile is shaded once a pixel: shaded at pixel centres, a dot 2.5 pixels
// wide keeps its integral only to 13 %, 3 pixels to 3 %), its
// light spread so the particle's flux is kept however thin it is drawn.

struct ParticleStreakOut {
    float4 position [[position]];
    float2 uv;               // x: across (-1...1), y: along (0 tail ... 1 head)
    float cap;               // each round cap's share of the length
    float3 color;            // pre-exposed radiance on the core
};

vertex ParticleStreakOut particle_streak_vertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                                                device const Particle *particles [[buffer(0)]],
                                                device const uint *lists [[buffer(1)]],
                                                device const ParticleAnchor *anchors [[buffer(2)]],
                                                device const ParticleMaterial *materials [[buffer(3)]],
                                                constant ParticleFrame &pf [[buffer(4)]],
                                                constant FrameUniforms &frame [[buffer(ORBIT_BUFFER_FRAME)]],
                                                constant AtmosphereUniforms &atmosphere [[buffer(ORBIT_BUFFER_ATMOSPHERE)]]) {
    float2 corners[4] = {float2(-1, 0), float2(1, 0), float2(-1, 1), float2(1, 1)};   // a triangle strip
    ParticleView p = particle_view(particles, lists[PARTICLE_CLASS_STREAK * pf.counts.x + iid], anchors);
    device const ParticleMaterial &m = materials[p.material];
    device const ParticleAnchor &an = anchors[p.anchor];
    ParticleStreakOut o;
    float3 c = (frame.view * float4(p.world, 0.0)).xyz;
    float depth = -c.z;
    if (depth <= frame.camera.x) {
        o.position = float4(2.0, 2.0, 2.0, 1.0);
        o.uv = float2(0.0);
        o.cap = 0.0;
        o.color = float3(0.0);
        return o;
    }
    float pixel = depth * 2.0 * frame.camera.y * frame.viewport.w;
    float width = max(2.0 * p.radius, PARTICLE_STREAK_MIN_PIXELS * pixel);
    // The trail across the line of sight: a streak seen end-on is a round
    // dot, and the flux below is spread over what is drawn, at any angle.
    float3 trail = (frame.view * float4(p.velocity, 0.0)).xyz * m.shape.x;
    float3 ray = normalize(c);
    trail -= ray * dot(trail, ray);
    float len = length(trail);
    // Across the line of sight, whatever the trail's length: along it when
    // it has one, else any direction across the ray (a dot).
    float3 along, side;
    if (len > 1e-4 * width) {
        along = trail / len;
    } else {
        float3 helper = abs(ray.y) < 0.9 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0);
        along = normalize(cross(helper, ray));
    }
    side = normalize(cross(along, ray));
    float total = len + width;
    float2 k = corners[vid];
    float3 tail = c - along * (len + 0.5 * width);
    float3 q = tail + along * (k.y * total) + side * (k.x * 0.5 * width);
    o.position = frame.projection * float4(q, 1.0);
    o.uv = k;
    o.cap = 0.5 * width / total;
    // The particle's flux spread over the capsule: its disc's area over the
    // profile's integral, (1 - d²)² about the core, d in half-widths:
    // (16/15) h L along the length and (π/3) h² for the two caps. The
    // profile falls smoothly to nothing, so shading it once a pixel keeps
    // its integral.
    float h = 0.5 * width;
    float coverage = M_PI_F * p.radius * p.radius / (16.0 / 15.0 * h * len + M_PI_F / 3.0 * h * h);
    float3 view = normalize(p.world);
    float3 glint = m.albedo.rgb * particle_sun(frame, atmosphere, an)
        * particle_phase(dot(frame.sunDirection.xyz, view), m.look.y);
    float3 light = (particle_emission(m, p.temperature) + glint) * particle_fade(m, p.age, p.lifetime);
    o.color = light * coverage * frame.exposure.x;
    return o;
}

fragment float4 particle_streak_fragment(ParticleStreakOut in [[stage_in]]) {
    // The distance from the core in half-widths: across, and into a cap.
    float c = max(in.cap, 1e-4);
    float along = in.uv.y < c ? (c - in.uv.y) / c : (in.uv.y > 1.0 - c ? (in.uv.y - 1.0 + c) / c : 0.0);
    float d2 = in.uv.x * in.uv.x + along * along, q = max(1.0 - d2, 0.0);
    return float4(orbit_effectRadiance(in.color * q * q), 0.0);
}

// --------------------------------------------------------------- smoke ---
// Lit soft billboards through R6's OIT pair at half resolution: optical
// depth falling as (r0/r)² as the puff grows, eroded by the volume noise
// drifting on the turbulence clock, a puffed normal for the Sun's wrap,
// Henyey-Greenstein single scattering, the sky's light, any glow; faded
// softly into the scene and at the near plane.

// The ambient light on a surface facing the unit n, E/π (cd/m²): R3's
// probe's SH9 when it is drawn (lighting.probe.w > 0), else A2's sky on a
// level surface (zero without air).
inline float3 particle_ambient(constant LightingUniforms &lighting, constant AtmosphereUniforms &atmosphere, float3 n) {
    return lighting.probe.w > 0.5 ? orbit_sh9Irradiance(lighting, n) : atmosphere.skyIrradiance.rgb / M_PI_F;
}

struct ParticleSmokeOut {
    float4 position [[position]];
    float2 corner;
    float viewDepth;
    float radius;
    float tau;               // optical depth through the centre
    float phase;             // Henyey-Greenstein, towards the camera (1/sr)
    float3 sunLight;         // albedo × the Sun (lux)
    float3 ambient;          // albedo × the ambient E/π (R3's probe, else the sky), plus the glow (cd/m²)
    float3 sunView;          // unit, camera -> Sun, view axes
    float3 noiseOrigin;      // the puff's place in the noise
};

vertex ParticleSmokeOut particle_smoke_vertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                                              device const Particle *particles [[buffer(0)]],
                                              device const uint *lists [[buffer(1)]],
                                              device const ParticleAnchor *anchors [[buffer(2)]],
                                              device const ParticleMaterial *materials [[buffer(3)]],
                                              constant ParticleFrame &pf [[buffer(4)]],
                                              constant FrameUniforms &frame [[buffer(ORBIT_BUFFER_FRAME)]],
                                              constant AtmosphereUniforms &atmosphere [[buffer(ORBIT_BUFFER_ATMOSPHERE)]],
                                              constant LightingUniforms &lighting [[buffer(ORBIT_BUFFER_LIGHTING)]]) {
    float2 corners[4] = {float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1)};  // a triangle strip
    ParticleView p = particle_view(particles, lists[PARTICLE_CLASS_SMOKE * pf.counts.x + iid], anchors);
    device const ParticleMaterial &m = materials[p.material];
    device const ParticleAnchor &an = anchors[p.anchor];
    float2 k = corners[vid];
    float3 centre = (frame.view * float4(p.world, 0.0)).xyz;
    float3 q = centre + float3(k * p.radius, 0.0);
    ParticleSmokeOut o;
    if (particle_isGaussian(m)) {
        // Drawn by particle_gaussian_*.
        o.position = float4(2.0, 2.0, 2.0, 1.0);
        o.corner = k;
        o.viewDepth = 0.0;
        o.radius = 0.0;
        o.tau = 0.0;
        o.phase = 0.0;
        o.sunLight = float3(0.0);
        o.ambient = float3(0.0);
        o.sunView = float3(0.0, 0.0, 1.0);
        o.noiseOrigin = float3(0.0);
        return o;
    }
    o.position = frame.projection * float4(q, 1.0);
    o.corner = k;
    o.viewDepth = -q.z;
    o.radius = p.radius;
    float grown = p.spawnRadius / max(p.radius, 1e-6);
    o.tau = m.look.x * grown * grown * particle_fade(m, p.age, p.lifetime);
    float3 view = normalize(p.world);
    float3 sun = particle_sun(frame, atmosphere, an);
    o.sunLight = m.albedo.rgb * sun;
    o.phase = particle_phase(dot(frame.sunDirection.xyz, view), m.look.y);
    // The ambient on the puff's side the camera sees, as the Sun's wrap
    // lights a thick puff: R3's SH9 where the probe is (the ground, the
    // Earth below in orbit), else A2's sky on a level surface.
    o.ambient = m.albedo.rgb * particle_ambient(lighting, atmosphere, -view) + particle_emission(m, p.temperature);
    o.sunView = (frame.view * float4(frame.sunDirection.xyz, 0.0)).xyz;
    float s = float(p.seed);
    o.noiseOrigin = float3(fract(s * 0.618034), fract(s * 0.414214), fract(s * 0.732051)) * 4.0;
    return o;
}

fragment EffectOITOut particle_smoke_fragment(ParticleSmokeOut in [[stage_in]],
                                              constant FrameUniforms &frame [[buffer(ORBIT_BUFFER_FRAME)]],
                                              constant EffectSlotUniforms &e [[buffer(ORBIT_EFFECT_BUFFER_SLOTS)]],
                                              constant ParticleFrame &pf [[buffer(4)]],
                                              texture2d<float> halfResDepth [[texture(ORBIT_EFFECT_TEXTURE_HALFRES_DEPTH)]],
                                              texture3d<float> noise [[texture(0)]],
                                              sampler noiseSampler [[sampler(0)]]) {
    float r2 = dot(in.corner, in.corner);
    if (r2 > 1.0) { discard_fragment(); }
    float scene = orbit_effectSceneDistance(uint2(in.position.xy), halfResDepth, frame);
    // The soft fade into the scene starts half a radius in front of the
    // puff: from there on no scene cuts it (its clip code, LR0). A puff the
    // texel's scene fades out entirely still writes its cut code, for the
    // pixels around whose scene lies behind it.
    float endsAt = in.viewDepth + 0.5 * in.radius;
    float fade = clamp((scene - in.viewDepth) / (0.5 * in.radius), 0.0, 1.0)
        * clamp((in.viewDepth - frame.camera.x) / max(in.radius, 1e-3), 0.0, 1.0);
    float3 at = in.noiseOrigin + float3(in.corner * 0.45, 0.0) + pf.noise.xyz;
    float2 n = noise.sample(noiseSampler, at).rg;
    float profile = (1.0 - r2) * (1.0 - r2);
    float tau = in.tau * profile * (0.35 + 1.3 * n.x);
    float unfaded = 1.0 - exp(-tau);
    if (unfaded <= 1e-4) { discard_fragment(); }
    float alpha = unfaded * fade;
    float clip = orbit_clipCode(endsAt, scene);
    if (alpha <= 1e-4) {
        if (clip > 0.0) { discard_fragment(); }
        return orbit_oitOutput(float4(0.0), in.viewDepth, 0.0, e);
    }
    float3 normal = float3(in.corner + 0.4 * (n - 0.5), sqrt(max(1.0 - r2, 0.0)));
    normal = normalize(normal);
    float wrap = 0.35 + 0.65 * clamp(dot(normal, in.sunView) * 0.5 + 0.5, 0.0, 1.0);
    // Single scattering where the puff is thin, its forward peak and all; a
    // diffuse wrap where it is thick, as many scatterings make it.
    float thin = exp(-tau);
    float3 c = (in.sunLight * (in.phase * thin + wrap / M_PI_F * (1.0 - thin)) + in.ambient) * frame.exposure.x;
    return orbit_oitOutput(float4(c * alpha, alpha), in.viewDepth, clip, e);
}

// ---------------------------------------------------- Gaussian sprites ---
// Sprite v2 (look round 2, LR4's A0; OrbitScene's GaussianSprite mirrors
// it): an isotropic Gaussian medium of the particle's extinction
// cross-section, sigma a third of its radius. Its column is the closed-form
// line integral along the pixel's ray, with no sphere normal, softened to
// nothing over its quad's last 15 %, and cut exactly where the scene and the
// near plane cut the ray (the error function of GaussianMediumCommon). It
// is shaded at one point, where light falling as e^-tau from the visible
// entry is centred: the Sun's single scattering through the puff's own
// closed-form column to it, its many scatterings by the two-stream of the
// puff's chord to the Sun (three depths taken per puff, interpolated by the
// point's), the sky's SH9 and the plume lights through the puff's centre,
// and any glow; its depth modulated by the volume noise sampled in 3-D
// there, in the world's axes about the puff (it turns with neither the
// camera nor the view). Through R6's OIT pair at half resolution, as P3's
// billboards.

struct ParticleGaussianOut {
    float4 position [[position]];
    float3 world;                // camera-relative, the quad's point (m)
    float3 centre [[flat]];      // camera-relative (m)
    float4 medium [[flat]];      // x: sigma (m), y: the column through its centre, z: its extent (m), w: the centre's view depth (m)
    float3 direct [[flat]];      // albedo x the Sun (lux) x the phase: the Sun's single scattering before its column
    float3 diffuse0 [[flat]];    // the Sun's many scatterings at the depths 0, half and all of its chord to the Sun
    float3 diffuse1 [[flat]];
    float3 diffuse2 [[flat]];
    float3 steady [[flat]];      // the sky's and the plume lights' light through its centre, and its glow (cd/m2)
    float4 noise [[flat]];       // xyz: its place in the noise (tiles), w: the noise's depth (the material's)
};

// A plume light's light scattered at the puff's centre c towards the eye
// along d (cd/m2 per unit extinction, before the albedo): its fluence as a
// line of isotropic elements, (I/L)/d (atan(u1/d) - atan(u0/d)) with d the
// distance from its axis (its column's radius added in quadrature), I/d^2
// for a short one; through the puff's half column tau / 2, singly scattered
// by the phase and many times by the two-stream, as the Sun.
inline float3 particle_plumeLight(float3 c, float3 d, float tau, float3 w, float g, LocalLight light) {
    float3 toLight = light.positionRadius.xyz - c;
    float range = light.intensity.w, dc = length(toLight);
    if ((range > 0.0 && dc > range) || dc <= 1e-3) { return float3(0.0); }
    float fall = range > 0.0 ? saturate(1.0 - pow(dc / range, 4.0)) : 1.0;
    float radius = max(light.positionRadius.w, 1e-3), len = light.axisLength.w;
    float fluence;
    if (len > 1e-3) {
        float3 axis = light.axisLength.xyz;
        float foot = -dot(toLight, axis);
        float3 across = toLight + axis * foot;
        float dp = sqrt(dot(across, across) + radius * radius);
        fluence = (atan((0.5 * len - foot) / dp) - atan((-0.5 * len - foot) / dp)) / (len * dp);
    } else {
        fluence = 1.0 / (dc * dc + radius * radius);
    }
    float cosView = dot(d, toLight / dc);
    float3 scattered = orbit_smokePhase(cosView, g) * exp(-0.5 * tau)
        + orbit_smokeSunDiffuse(0.5 * tau, tau, cosView, w, g);
    return light.intensity.rgb * (fluence * fall) * scattered;
}

vertex ParticleGaussianOut particle_gaussian_vertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                                                    device const Particle *particles [[buffer(0)]],
                                                    device const uint *lists [[buffer(1)]],
                                                    device const ParticleAnchor *anchors [[buffer(2)]],
                                                    device const ParticleMaterial *materials [[buffer(3)]],
                                                    constant ParticleFrame &pf [[buffer(4)]],
                                                    constant FrameUniforms &frame [[buffer(ORBIT_BUFFER_FRAME)]],
                                                    constant AtmosphereUniforms &atmosphere [[buffer(ORBIT_BUFFER_ATMOSPHERE)]],
                                                    constant LightingUniforms &lighting [[buffer(ORBIT_BUFFER_LIGHTING)]]) {
    float2 corners[4] = {float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1)};  // a triangle strip
    ParticleView p = particle_view(particles, lists[PARTICLE_CLASS_SMOKE * pf.counts.x + iid], anchors);
    device const ParticleMaterial &m = materials[p.material];
    device const ParticleAnchor &an = anchors[p.anchor];
    ParticleGaussianOut o;
    o.world = float3(0.0);
    o.centre = p.world;
    o.medium = float4(1.0, 0.0, 0.0, 0.0);
    o.direct = float3(0.0);
    o.diffuse0 = float3(0.0);
    o.diffuse1 = float3(0.0);
    o.diffuse2 = float3(0.0);
    o.steady = float3(0.0);
    o.noise = float4(0.0);
    if (!particle_isGaussian(m)) {
        // Drawn by particle_smoke_*.
        o.position = float4(2.0, 2.0, 2.0, 1.0);
        return o;
    }
    // Its cross-section, faded in and out over the material's fractions of
    // its lifetime (P3's fade on its optical depth); the column through its
    // centre K / (2 pi sigma^2); its quad out to where that falls to 0.01,
    // at least its 3-sigma radius, at most twice its radius.
    float radius = max(p.radius, 1e-4), sigma = PARTICLE_GAUSSIAN_SIGMA * radius;
    float k = p.spawnRadius * particle_fade(m, p.age, p.lifetime);
    float tau = k / (2.0 * M_PI_F * sigma * sigma);
    float reach = tau > PARTICLE_GAUSSIAN_EDGE ? sigma * sqrt(2.0 * log(tau / PARTICLE_GAUSSIAN_EDGE)) : 0.0;
    float extent = min(max(reach, 3.0 * sigma), PARTICLE_GAUSSIAN_EXTENT * radius);
    // The quad in the centre's plane, wide enough for the sphere of that
    // extent as the camera sees it (at most 3.2 times, near it).
    float3 c = (frame.view * float4(p.world, 0.0)).xyz;
    float dc = length(c);
    float grow = dc > 1.05 * extent ? dc / sqrt(dc * dc - extent * extent) : 3.2;
    float h = extent * min(grow, 3.2);
    float3 q = c + float3(corners[vid] * h, 0.0);
    o.position = frame.projection * float4(q, 1.0);
    float3x3 rotation = float3x3(frame.view[0].xyz, frame.view[1].xyz, frame.view[2].xyz);
    o.world = transpose(rotation) * q;
    o.medium = float4(sigma, tau, extent, -c.z);
    // Its albedo and asymmetry: its droplets' share of its extinction
    // between the material's (its soot's) and its droplets' (GaussianSprite.optics).
    float f = float((p.seed >> 8) & 255u) / 255.0;
    float3 dry = m.albedo.rgb;
    float wet = f * m.shape.y, rest = (1.0 - f) * (dry.r + dry.g + dry.b) / 3.0;
    float g = wet + rest > 0.0 ? (wet * m.shape.z + rest * m.look.y) / (wet + rest) : m.look.y;
    float3 albedo = dry * (1.0 - f) + m.shape.y * f;
    // The light, taken once for the puff along the ray to its centre: the
    // Sun's single scattering (its column applied per pixel), its many
    // scatterings at three depths of the puff's chord to the Sun, the sky's
    // SH9 through its centre along its dominant axis, the plume lights.
    float3 v = p.world / max(length(p.world), 1e-6);
    float3 sun = particle_sun(frame, atmosphere, an);
    float cosView = dot(v, frame.sunDirection.xyz);
    o.direct = albedo * sun * orbit_smokePhase(cosView, g);
    o.diffuse0 = albedo * sun * orbit_smokeSunDiffuse(0.0, tau, cosView, albedo, g);
    o.diffuse1 = albedo * sun * orbit_smokeSunDiffuse(0.5 * tau, tau, cosView, albedo, g);
    o.diffuse2 = albedo * sun * orbit_smokeSunDiffuse(tau, tau, cosView, albedo, g);
    SmokeAmbient a = orbit_smokeAmbient(lighting, v, g, atmosphere.skyIrradiance.rgb / M_PI_F);
    float3 steady = albedo * orbit_smokeAmbientDiffuse(0.5 * tau, tau, dot(v, a.axis), albedo, g, a.up, a.down,
                                                       a.inScatter);
    int lights = min(int(lighting.lightCount.x), ORBIT_MAX_LOCAL_LIGHTS);
    for (int i = 0; i < lights; i++) { steady += albedo * particle_plumeLight(p.world, v, tau, albedo, g, lighting.lights[i]); }
    o.steady = steady + particle_emission(m, p.temperature);
    float s = float(p.seed & 255u);
    o.noise = float4(float3(fract(s * 0.618034), fract(s * 0.414214), fract(s * 0.732051)) * 4.0, m.shape.x);
    return o;
}

fragment EffectOITOut particle_gaussian_fragment(ParticleGaussianOut in [[stage_in]],
                                                 constant FrameUniforms &frame [[buffer(ORBIT_BUFFER_FRAME)]],
                                                 constant EffectSlotUniforms &e [[buffer(ORBIT_EFFECT_BUFFER_SLOTS)]],
                                                 constant ParticleFrame &pf [[buffer(4)]],
                                                 texture2d<float> halfResDepth [[texture(ORBIT_EFFECT_TEXTURE_HALFRES_DEPTH)]],
                                                 texture3d<float> noise [[texture(0)]],
                                                 sampler noiseSampler [[sampler(0)]]) {
    float sigma = in.medium.x, tau0 = in.medium.y, extent = in.medium.z;
    // The pixel's ray from the camera, measured from its nearest approach
    // to the centre (t = 0 there, where the line's Gaussian peaks).
    float3 d = normalize(in.world);
    float tc = dot(in.centre, d);
    float3 miss = d * tc - in.centre;
    float b2 = dot(miss, miss);
    if (b2 >= extent * extent) { discard_fragment(); }
    // The whole line's column, softened to nothing over the last 15 % of
    // the extent (GaussianSprite.column).
    float line = tau0 * exp(-0.5 * b2 / (sigma * sigma)) * (1.0 - smoothstep(0.85 * extent, extent, sqrt(b2)));
    // Under a thousandth it would not show (and R6's OIT layer loses under
    // about 0.002 at 30 m to its half floats).
    if (line <= 1e-3) { discard_fragment(); }
    // The near plane and the scene (at the texel's footprint's farthest
    // depth, LR0) cut it exactly: its error function where they fall within it.
    float cosForward = max(-dot(d, float3(frame.view[0].z, frame.view[1].z, frame.view[2].z)), 1e-3);
    float scene = orbit_effectSceneDistance(uint2(in.position.xy), halfResDepth, frame);
    float tNear = frame.camera.x / cosForward - tc, tScene = scene / cosForward - tc;
    float k = 0.70710678 / sigma;
    float entry = tNear > -extent ? orbit_erf(tNear * k) : -1.0;
    float exit = tScene < extent ? orbit_erf(tScene * k) : 1.0;
    if (line * 0.5 * (1.0 - entry) <= 1e-3) { discard_fragment(); }
    // From its far side on no scene cuts it (its clip code, LR0); a puff
    // the texel's scene hides entirely still writes its cut code.
    float clip = orbit_clipCode(in.medium.w + extent, scene);
    float tau = line * 0.5 * max(exit - entry, 0.0);
    if (tau <= 1e-3) {
        if (clip > 0.0) { discard_fragment(); }
        return orbit_oitOutput(float4(0.0), in.medium.w, 0.0, e);
    }
    // The shading point: the depth from the visible entry where light
    // falling as e^-x from it is centred, -ln((1 + e^-tau)/2) (as tau/(2 +
    // tau/ln 2), exact as tau goes to 0 and to infinity, 0.29 against 0.38
    // at 1), its share of the line's column turned into t by the logistic
    // inverse of the Gaussian's (1.702 x).
    float x = tau / (2.0 + 1.44269504 * tau);
    float share = clamp(0.5 * (1.0 + entry) + x / max(line, 1e-6), 1e-4, 1.0 - 1e-4);
    float ts = sigma * log(share / (1.0 - share)) / 1.702;
    float3 p = (d * (tc + ts) - in.centre) / sigma;
    // The Sun's column from there: the line's through the point,
    // tau0 e^(-across^2/2), its share past the point (the Gaussian's
    // distribution, logistic: 1/(1 + e^(1.702 along)), within 0.01).
    float3 toSun = frame.sunDirection.xyz;
    float along = dot(p, toSun), across2 = max(dot(p, p) - along * along, 0.0);
    float sunDepth = tau0 * exp(-0.5 * across2) / (1.0 + exp(1.702 * along));
    float u = clamp(sunDepth / max(tau0, 1e-6), 0.0, 1.0);
    float n0 = noise.sample(noiseSampler, in.noise.xyz + p * 0.15 + pf.noise.xyz).r;
    float3 diffuse = in.diffuse0 * ((1.0 - u) * (1.0 - 2.0 * u)) + in.diffuse1 * (4.0 * u * (1.0 - u))
        + in.diffuse2 * (u * (2.0 * u - 1.0));
    // Short of High's full shading (LR4's fallback on the pad fading in or
    // out, pf.view.z), the noise and the shading point cross-fade to the
    // Medium tier's: no noise, shaded at the centre.
    float high = pf.view.z;
    float depthNoise = high >= 1.0 ? in.noise.w : max(high, 0.0) * in.noise.w;
    float covered = 1.0 - exp(-tau * max(1.0 + depthNoise * 1.3 * (n0 - 0.5), 0.0));
    float3 source = in.direct * exp(-sunDepth) + max(diffuse, float3(0.0)) + in.steady;
    if (high < 1.0) {
        float3 centre = in.direct * exp(-0.5 * tau0) + max(in.diffuse1, float3(0.0)) + in.steady;
        source = mix(centre, source, max(high, 0.0));
    }
    return orbit_oitOutput(float4(source * (covered * frame.exposure.x), covered), in.medium.w, clip, e);
}

// The Medium tier's (LR4 at Medium on the pad, decision 2): the same puff,
// its column and its cut by the near plane and the scene exactly as High's,
// but shaded at its centre, the Sun through half its central column and its
// many scatterings there, with no noise: High's shading point, self-shadow
// and 3-D noise sample cost about as much again as the column.
fragment EffectOITOut particle_gaussian_fragment_medium(ParticleGaussianOut in [[stage_in]],
                                                        constant FrameUniforms &frame [[buffer(ORBIT_BUFFER_FRAME)]],
                                                        constant EffectSlotUniforms &e [[buffer(ORBIT_EFFECT_BUFFER_SLOTS)]],
                                                        texture2d<float> halfResDepth [[texture(ORBIT_EFFECT_TEXTURE_HALFRES_DEPTH)]]) {
    float sigma = in.medium.x, tau0 = in.medium.y, extent = in.medium.z;
    float3 d = normalize(in.world);
    float tc = dot(in.centre, d);
    float3 miss = d * tc - in.centre;
    float b2 = dot(miss, miss);
    if (b2 >= extent * extent) { discard_fragment(); }
    float line = tau0 * exp(-0.5 * b2 / (sigma * sigma)) * (1.0 - smoothstep(0.85 * extent, extent, sqrt(b2)));
    if (line <= 1e-3) { discard_fragment(); }
    float cosForward = max(-dot(d, float3(frame.view[0].z, frame.view[1].z, frame.view[2].z)), 1e-3);
    float scene = orbit_effectSceneDistance(uint2(in.position.xy), halfResDepth, frame);
    float tNear = frame.camera.x / cosForward - tc, tScene = scene / cosForward - tc;
    float k = 0.70710678 / sigma;
    float entry = tNear > -extent ? orbit_erf(tNear * k) : -1.0;
    float exit = tScene < extent ? orbit_erf(tScene * k) : 1.0;
    if (line * 0.5 * (1.0 - entry) <= 1e-3) { discard_fragment(); }
    float clip = orbit_clipCode(in.medium.w + extent, scene);
    float tau = line * 0.5 * max(exit - entry, 0.0);
    if (tau <= 1e-3) {
        if (clip > 0.0) { discard_fragment(); }
        return orbit_oitOutput(float4(0.0), in.medium.w, 0.0, e);
    }
    float covered = 1.0 - exp(-tau);
    float3 source = in.direct * exp(-0.5 * tau0) + max(in.diffuse1, float3(0.0)) + in.steady;
    return orbit_oitOutput(float4(source * (covered * frame.exposure.x), covered), in.medium.w, clip, e);
}

// -------------------------------------------------------------- chunks ---
// Opaque in P1: a plate (a thin box) or a tetrahedron, tumbling about its
// own axis at its own rate, lit by the Sun (Lambert) and the sky, plus any glow.

struct ParticleChunkOut {
    float4 position [[position]];
    float3 normal [[flat]];
    float3 color [[flat]];   // albedo, pre-exposed sunlight is applied per pixel
    float3 sun [[flat]];     // the Sun's lux at the chunk, pre-exposed / π
    float3 base [[flat]];    // sky and glow, pre-exposed
};

constant float3 particle_boxCorners[8] = {
    float3(-1, -1, -1), float3(1, -1, -1), float3(1, 1, -1), float3(-1, 1, -1),
    float3(-1, -1, 1), float3(1, -1, 1), float3(1, 1, 1), float3(-1, 1, 1)};
constant uint particle_boxIndices[36] = {
    0, 2, 1, 0, 3, 2,  4, 5, 6, 4, 6, 7,  0, 1, 5, 0, 5, 4,  2, 3, 7, 2, 7, 6,  1, 2, 6, 1, 6, 5,  3, 0, 4, 3, 4, 7};
constant float3 particle_tetraCorners[4] = {
    float3(1, 1, 1), float3(1, -1, -1), float3(-1, 1, -1), float3(-1, -1, 1)};
constant uint particle_tetraIndices[12] = {0, 1, 2, 0, 3, 1, 0, 2, 3, 1, 3, 2};

inline float3 particle_rotate(float3 v, float3 axis, float angle) {
    float c = cos(angle), s = sin(angle);
    return v * c + cross(axis, v) * s + axis * dot(axis, v) * (1.0 - c);
}

vertex ParticleChunkOut particle_chunk_vertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                                              device const Particle *particles [[buffer(0)]],
                                              device const uint *lists [[buffer(1)]],
                                              device const ParticleAnchor *anchors [[buffer(2)]],
                                              device const ParticleMaterial *materials [[buffer(3)]],
                                              constant ParticleFrame &pf [[buffer(4)]],
                                              constant FrameUniforms &frame [[buffer(ORBIT_BUFFER_FRAME)]],
                                              constant AtmosphereUniforms &atmosphere [[buffer(ORBIT_BUFFER_ATMOSPHERE)]],
                                              constant LightingUniforms &lighting [[buffer(ORBIT_BUFFER_LIGHTING)]]) {
    ParticleView p = particle_view(particles, lists[PARTICLE_CLASS_CHUNK * pf.counts.x + iid], anchors);
    device const ParticleMaterial &m = materials[p.material];
    device const ParticleAnchor &an = anchors[p.anchor];
    ParticleChunkOut o;
    bool tetra = m.shape.y > 0.5;
    float3 a, b, c;
    if (tetra) {
        if (vid >= 12u) {
            o.position = float4(2.0, 2.0, 2.0, 1.0);
            o.normal = float3(0.0);
            o.color = o.sun = o.base = float3(0.0);
            return o;
        }
        uint t = vid / 3u * 3u;
        a = particle_tetraCorners[particle_tetraIndices[t]];
        b = particle_tetraCorners[particle_tetraIndices[t + 1]];
        c = particle_tetraCorners[particle_tetraIndices[t + 2]];
    } else {
        uint t = vid / 3u * 3u;
        a = particle_boxCorners[particle_boxIndices[t]];
        b = particle_boxCorners[particle_boxIndices[t + 1]];
        c = particle_boxCorners[particle_boxIndices[t + 2]];
    }
    float3 scale = tetra ? float3(p.radius * 0.577) : float3(p.radius, p.radius, p.radius * max(m.shape.z, 0.01));
    float3 corner = (tetra ? particle_tetraCorners[particle_tetraIndices[vid]]
                           : particle_boxCorners[particle_boxIndices[vid]]) * scale;
    uint state = particle_pcg(p.seed + 0x5bd1e995u);
    float u1 = particle_uniform(state), u2 = particle_uniform(state), u3 = particle_uniform(state),
          u4 = particle_uniform(state);
    float z = 2.0 * u1 - 1.0, sz = sqrt(max(0.0, 1.0 - z * z)), phi = 2.0 * M_PI_F * u2;
    float3 axis = float3(sz * cos(phi), sz * sin(phi), z);
    float angle = 2.0 * M_PI_F * u3 + m.shape.w * (0.3 + 0.7 * u4) * p.age;
    float3 n = normalize(cross((b - a) * scale, (c - a) * scale));
    o.normal = particle_rotate(n, axis, angle);
    float3 world = p.world + particle_rotate(corner, axis, angle);
    o.position = frame.viewProjection * float4(world, 1.0);
    o.color = m.albedo.rgb;
    o.sun = particle_sun(frame, atmosphere, an) / M_PI_F * frame.exposure.x;
    o.base = (m.albedo.rgb * particle_ambient(lighting, atmosphere, o.normal) + particle_emission(m, p.temperature))
        * frame.exposure.x + m.albedo.rgb * 0.01;
    return o;
}

fragment float4 particle_chunk_fragment(ParticleChunkOut in [[stage_in]],
                                        constant FrameUniforms &frame [[buffer(ORBIT_BUFFER_FRAME)]]) {
    // One-sided, as the vessels and R6's column: a face turned from the Sun
    // gets only the sky and any glow.
    float lambert = max(dot(normalize(in.normal), frame.sunDirection.xyz), 0.0);
    return float4(orbit_effectRadiance(in.color * in.sun * lambert + in.base), 1.0);
}

// --------------------------------------------------------------- noise ---
// VolumeNoise: a tileable 128³ field of gradient noise, three octaves (16,
// 8 and 4 texels a cell), two decorrelated channels, made at load with a
// fixed seed. OrbitScene's VolumeNoiseField computes the same texels.

constant float3 particle_gradients[12] = {
    float3(1, 1, 0), float3(-1, 1, 0), float3(1, -1, 0), float3(-1, -1, 0),
    float3(1, 0, 1), float3(-1, 0, 1), float3(1, 0, -1), float3(-1, 0, -1),
    float3(0, 1, 1), float3(0, -1, 1), float3(0, 1, -1), float3(0, -1, -1)};

inline float particle_gradientNoise(float3 p, int period, uint seed) {
    int3 i = int3(floor(p));
    float3 f = p - float3(i);
    float3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    float v[8];
    for (int k = 0; k < 8; k++) {
        int3 o = int3(k & 1, (k >> 1) & 1, (k >> 2) & 1);
        int3 c = ((i + o) % period + period) % period;
        uint h = particle_pcg(uint(c.x + period * (c.y + period * c.z)) ^ seed);
        v[k] = dot(particle_gradients[h % 12u], f - float3(o));
    }
    float x00 = mix(v[0], v[1], u.x), x10 = mix(v[2], v[3], u.x), x01 = mix(v[4], v[5], u.x), x11 = mix(v[6], v[7], u.x);
    return mix(mix(x00, x10, u.y), mix(x01, x11, u.y), u.z);
}

inline float particle_noiseValue(uint3 t, uint channel) {
    float3 p = float3(t) + 0.5;
    uint seed = 0x2545F491u + channel * 0x9E3779B9u;
    float n = 0.6 * particle_gradientNoise(p / 16.0, 8, seed) + 0.3 * particle_gradientNoise(p / 8.0, 16, seed + 1u)
        + 0.1 * particle_gradientNoise(p / 4.0, 32, seed + 2u);
    return clamp(0.5 + 0.8 * n, 0.0, 1.0);
}

kernel void particle_noise(texture3d<float, access::write> out [[texture(0)]],
                           uint3 id [[thread_position_in_grid]]) {
    if (id.x >= out.get_width() || id.y >= out.get_height() || id.z >= out.get_depth()) { return; }
    out.write(float4(particle_noiseValue(id, 0u), particle_noiseValue(id, 1u), 0.0, 1.0), id);
}

// ---------------------------------------------------------- self-test ---

struct ParticleGoldenStep {
    float4 position;         // xyz
    float4 velocity;         // xyz
    float4 air;              // xyz: the air's velocity
    float4 gravity;          // xyz
    float4 params;           // x: relaxation time (PARTICLE_NO_DRAG: none), y: dt
};

kernel void particle_golden_step(device const ParticleGoldenStep *cases [[buffer(0)]],
                                 device float4 *out [[buffer(1)]],
                                 constant uint &count [[buffer(2)]],
                                 uint id [[thread_position_in_grid]]) {
    if (id >= count) { return; }
    ParticleGoldenStep c = cases[id];
    float3 x = c.position.xyz, v = c.velocity.xyz;
    particle_step(x, v, c.air.xyz, c.gravity.xyz, c.params.x, c.params.y);
    out[2 * id] = float4(x, 0.0);
    out[2 * id + 1] = float4(v, 0.0);
}

struct ParticleGoldenAdvance {
    float4 positionRadius;   // xyz, w: radius
    float4 velocityTemperature; // xyz, w: temperature
    float4 air;              // x: density, y: temperature, z: pressure
    float4 airVelocity;      // xyz: at the end of the advance
    float4 gravity;          // xyz, w: ice's temperature in vacuum
    float4 frameAcceleration; // xyz
    float4 airAcceleration;  // xyz
    float4 params;           // x: dt, y: substeps at most
};

kernel void particle_golden_advance(device const ParticleGoldenAdvance *cases [[buffer(0)]],
                                    device const ParticleMaterial *materials [[buffer(1)]],
                                    device float4 *out [[buffer(2)]],
                                    constant uint &count [[buffer(3)]],
                                    uint id [[thread_position_in_grid]]) {
    if (id >= count) { return; }
    ParticleGoldenAdvance c = cases[id];
    device const ParticleMaterial &m = materials[id];
    ParticleAir a;
    a.density = c.air.x;
    a.temperature = c.air.y;
    a.pressure = c.air.z;
    a.velocity = c.airVelocity.xyz;
    if (a.density <= 0.0) { a = particle_vacuum(); }
    ParticleState s;
    s.position = c.positionRadius.xyz;
    s.radius = c.positionRadius.w;
    s.velocity = c.velocityTemperature.xyz;
    s.temperature = c.velocityTemperature.w;
    float dt = c.params.x;
    ParticleFrameMotion f;
    f.gravity = c.gravity.xyz;
    f.frame = c.frameAcceleration.xyz;
    f.air = c.airAcceleration.xyz;
    float3 plan = particle_schedule(dt, particle_shortest(s, m, f, a, -dt), int(c.params.y));
    int pieces = int(plan.z);
    float elapsed = 0.0, h = plan.x;
    for (int k = 0; k < pieces; k++) {
        if (s.radius <= 0.0) { break; }
        float step = k == pieces - 1 ? dt - elapsed : h;
        s = particle_substep(s, m, f, c.gravity.w, a, step, elapsed - dt);
        elapsed += step;
        h *= plan.y;
    }
    out[2 * id] = float4(s.position, s.radius);
    out[2 * id + 1] = float4(s.velocity, s.temperature);
}

// The struct sizes, for the Swift mirrors' test.
kernel void particle_sizes(device uint *out [[buffer(0)]], uint id [[thread_position_in_grid]]) {
    if (id != 0) { return; }
    out[0] = sizeof(Particle);
    out[1] = sizeof(ParticleMaterial);
    out[2] = sizeof(ParticleAnchor);
    out[3] = sizeof(ParticleRequest);
    out[4] = sizeof(ParticleFrame);
    out[5] = sizeof(ParticleGoldenStep);
    out[6] = sizeof(ParticleGoldenAdvance);
}
"""#

extension ShaderModule {
    public static let particle = ShaderModule(name: "Particle", headers: [.effectSlots, .sphericalHarmonics, .gaussianMedium],
                                              source: particleShaderSource)
}
