import Foundation
import OrbitCore

/// Sprite v2 (look round 2, LR4's A0; `ParticleSprite.gaussian`): a smoke
/// particle drawn as an isotropic Gaussian medium (`GaussianMedium`). The
/// shader (ParticleShaders' particle_gaussian_*) mirrors it, in Float:
/// - its extinction cross-section K, m², is what it carries (the
///   request's `crossSection`) or the material's optical depth at its spawn
///   radius, and is kept as it grows;
/// - its σ is a third of its radius, which holds 97 % of its mass;
/// - its column at impact b is the closed-form line integral K/(2πσ²)
///   e^(−b²/2σ²) (no sphere normal), softened to nothing over the last 15 %
///   of its extent (`drawnColumn`), cut where the scene and the near plane
///   cut the ray (the error function), drawn out to where it falls to
///   0.01, at most twice the radius;
/// - it is shaded at one point, where light falling as e^(−x) from the
///   visible entry is centred, −ln((1 + e^(−τ))/2) deep: the Sun's single
///   scattering through its own closed-form column to that point, its many
///   scatterings by `SmokeScattering`'s two-stream of the chord to the Sun
///   through the centre (three depths per puff, interpolated by the
///   point's), the sky and the plume lights through the centre (L: one
///   point, and the centre's chord, for the cost of a sprite against a
///   march).
public enum GaussianSprite {
    /// σ over the particle's radius.
    public static let sigmaPerRadius = 1.0 / 3
    /// The column its quad reaches out to (a coverage of 1 %, softened to
    /// nothing over the last `edgeSoftening`: L, the overdraw), and its
    /// largest half-size over the radius (6 σ).
    public static let edgeDepth = 0.01, maximumExtent = 2.0
    /// The share of its extent its column is softened to nothing over.
    public static let edgeSoftening = 0.15

    public static func sigma(radius r: Double) -> Double { r * sigmaPerRadius }

    /// The cross-section of a puff whose optical depth through its centre
    /// is `tau` at radius `r`: τ 2πσ².
    public static func crossSection(opticalDepth tau: Double, radius r: Double) -> Double {
        let s = sigma(radius: r)
        return tau * 2 * Double.pi * s * s
    }

    /// The optical depth through the centre of a puff of cross-section `k`
    /// at radius `r`: K / (2πσ²), falling as (r0/r)² as it grows.
    public static func centreDepth(crossSection k: Double, radius r: Double) -> Double {
        let s = sigma(radius: r)
        return s > 0 ? k / (2 * Double.pi * s * s) : 0
    }

    /// The quad's half-size: where the column falls to `edgeDepth`,
    /// σ √(2 ln(τ0/edge)), at most `maximumExtent` radii; its 3σ for a puff
    /// thinner than that.
    public static func extent(centreDepth tau: Double, radius r: Double) -> Double {
        let s = sigma(radius: r)
        let reach = tau > edgeDepth ? s * (2 * log(tau / edgeDepth)).squareRoot() : 0
        return min(max(reach, 3 * s), maximumExtent * r)
    }

    /// The puff as a medium: centred on `centre`, of cross-section `k`.
    public static func medium(centre: Vec3, radius r: Double, crossSection k: Double, albedo: Spectrum3,
                              asymmetry: Double) -> GaussianMedium {
        let s = sigma(radius: r)
        let peak = s > 0 ? k / (pow(2 * Double.pi, 1.5) * s * s * s) : 0
        return GaussianMedium(centre: centre, axisU: .unitX, axisV: .unitY, sigma: Vec3(s, s, s), peakExtinction: peak,
                              albedo: albedo, asymmetry: asymmetry)
    }

    /// Its column along a line at impact `b` from its centre, whole.
    public static func column(crossSection k: Double, radius r: Double, impact b: Double) -> Double {
        let s = sigma(radius: r)
        return centreDepth(crossSection: k, radius: r) * exp(-b * b / (2 * s * s))
    }

    /// The column it draws: softened to nothing over the last
    /// `edgeSoftening` of its extent, none beyond.
    public static func drawnColumn(crossSection k: Double, radius r: Double, impact b: Double) -> Double {
        let e = extent(centreDepth: centreDepth(crossSection: k, radius: r), radius: r)
        guard b < e else { return 0 }
        return column(crossSection: k, radius: r, impact: b) * (1 - PlumeMember.smoothstep((1 - edgeSoftening) * e, e, b))
    }

    /// Its single-scattering albedo and asymmetry with `share` of its
    /// extinction its droplets': the extinction-weighted albedo, the
    /// scattering-weighted asymmetry (`LaunchCloudOptics.optics`' rule, the
    /// albedo's mean over the channels its weight).
    public static func optics(_ m: ParticleMaterial, dropletShare share: Double)
        -> (albedo: Spectrum3, asymmetry: Double) {
        let f = min(max(share, 0), 1)
        let dry = Spectrum3(m.albedo.r, m.albedo.g, m.albedo.b)
        let albedo = dry * (1 - f) + Spectrum3(m.dropletAlbedo, m.dropletAlbedo, m.dropletAlbedo) * f
        let wet = f * m.dropletAlbedo, rest = (1 - f) * (dry.r + dry.g + dry.b) / 3
        let g = wet + rest > 0 ? (wet * m.dropletPhaseG + rest * m.phaseG) / (wet + rest) : m.phaseG
        return (albedo, g)
    }

    /// A droplet share as the particle stores it: a byte.
    public static func shareCode(_ share: Double) -> UInt32 { UInt32((min(max(share, 0), 1) * 255).rounded()) }
}
