import Foundation
import OrbitCore

/// LR5's two-stream (`SmokeScattering.streams`) tabulated for the plumes'
/// march (look round 2, LR3 PR1b): the mixing jets' smoke is lit by the
/// smoke scattering function the trail and the launch cloud share, and the
/// streams, evaluated per step (three float3 calls of a dozen exponentials
/// each), cost 1.5 ms at max-Q. The table holds them for one asymmetry g
/// (the kerosene smoke's), as the GPU reads it, a 3-D texture sampled
/// trilinearly:
/// - x: the depth t into a column lit face-on at its top, mapped
///   t/(t + `scale`) on `depthPoints` points from 0 to 1 (∞);
/// - y: the depth u still below it to the column's far side, likewise;
/// - z: the streams' k = √(γ1² − γ2²) (`k(albedo:asymmetry:)`), from 5/3
///   at albedo 0 to 0 at 1, on `albedoPoints` even points.
///
/// Each entry is the diffuse downward flux (the streams' down less the
/// direct beam e^(−t), as `SmokeScattering.sunDiffuse` and
/// `ambientDiffuse` take it) and the upward flux, per unit flux into the
/// top, over `decay(depth:k:)`, about e^(−min(1, k) t): the slower of the
/// direct beam's decay and the diffuse field's. What is left varies slowly
/// with depth (deep in
/// a column the fluxes fall by e^(−10) over one of the deep cells, which no
/// linear interpolation follows), and between the k slices the decay is
/// taken at the query's own k, so it is interpolated in its exponent. The
/// sun's streams read it at (sunDepth, sunChord − sunDepth), the ambient's
/// two sides at (t, u) and (u, t) along its axis.
///
/// Between its points it holds the streams within 2.6 % (the relative
/// error floored at a thousandth of the flux in, albedos 0.2-0.95; 0.006
/// of the flux in at any albedo to 0.95) and the source within 1.7 % (its
/// relative error floored at a thousandth of the brightest light), the
/// shaded side too, the Sun 4-14 deep (`SmokeStreamsTableTests`). With the
/// fluxes themselves tabulated, deep columns were off by 30 % to ×2.
public struct SmokeStreamsTable {
    /// Points along each depth, and along k.
    public static let depthPoints = 32, albedoPoints = 16
    /// The depths' map, t/(t + scale): half its points within 2 of the
    /// lit side, where the diffuse light changes fastest.
    public static let scale = 2.0
    /// k at albedo 0, the table's first slice: the absorption's
    /// diffusivity.
    public static let kMax = SmokeScattering.diffusivity

    public let asymmetry: Double
    /// (diffuse down, up) pairs times e^(m t), t fastest, then u, then k:
    /// the texture's order (width, height, depth).
    public let values: [Float]

    public init(asymmetry g: Double) {
        asymmetry = g
        let n = Self.depthPoints, m = Self.albedoPoints
        var v = [Float](repeating: 0, count: 2 * n * n * m)
        // The last points (∞) are taken twice as deep as the ones before:
        // what is left no longer changes there.
        let last = 2 * Self.depth(point: n - 2)
        for k in 0..<m {
            let kk = Self.kMax * (1 - Double(k) / Double(m - 1))
            let w = Self.albedo(k: kk, asymmetry: g)
            for j in 0..<n {
                let u = min(Self.depth(point: j), last)
                for i in 0..<n {
                    let t = min(Self.depth(point: i), last)
                    let e = 2 * (i + n * (j + n * k))
                    let s = SmokeScattering.streams(depth: t, column: t + u, albedo: w, asymmetry: g)
                    let scale = 1 / Self.decay(depth: t, k: kk)
                    v[e] = Float(max(s.down - exp(-t), 0) * scale)
                    v[e + 1] = Float(max(s.up, 0) * scale)
                }
            }
        }
        values = v
    }

    /// How the fluxes fall with depth: e^(−m t), m the lesser of the direct
    /// beam's decay (1) and the diffuse field's (k), smoothed over 0.2 about
    /// k = 1, so that it does not kink between the k slices there (the
    /// streams' resonance, where the beam's share goes as t e^(−t)).
    public static func decay(depth t: Double, k: Double) -> Double {
        let m = 0.5 * (1 + k - ((1 - k) * (1 - k) + 0.04).squareRoot())
        return exp(-m * t)
    }

    /// The streams' k at albedo w (`SmokeScattering.streams`): √(a (a +
    /// 2 w b)), a = D (1 − w), b = (1 − g)/2.
    public static func k(albedo w: Double, asymmetry g: Double) -> Double {
        let w = min(max(w, 0), 1), a = SmokeScattering.diffusivity * (1 - w)
        return (a * (a + 2 * w * SmokeScattering.backscatter(asymmetry: g))).squareRoot()
    }

    /// The albedo whose k is `k`: with x = 1 − w, (D² − 2Db) x² + 2Db x = k².
    public static func albedo(k: Double, asymmetry g: Double) -> Double {
        let d = SmokeScattering.diffusivity, b = SmokeScattering.backscatter(asymmetry: g)
        let a2 = d * d - 2 * d * b, b2 = 2 * d * b
        let x = (-b2 + (b2 * b2 + 4 * a2 * k * k).squareRoot()) / (2 * a2)
        return min(max(1 - x, 0), 1)
    }

    /// The depth at grid point `i` of `depthPoints` (the last ∞).
    public static func depth(point i: Int) -> Double {
        let p = Double(i) / Double(depthPoints - 1)
        return p < 1 ? scale * p / (1 - p) : .infinity
    }

    /// The streams as the GPU samples the table (`plume_smokeStreams`):
    /// trilinear between its points in the mapped coordinates.
    public func sample(depth t: Double, below u: Double, albedo w: Double) -> (down: Double, up: Double) {
        let n = Self.depthPoints, m = Self.albedoPoints
        func coordinate(_ x: Double, _ count: Int) -> (Int, Double) {
            let f = min(max(x, 0), 1) * Double(count - 1)
            let i = min(Int(f), count - 2)
            return (i, f - Double(i))
        }
        let (i, fi) = coordinate(max(t, 0) / (max(t, 0) + Self.scale), n)
        let (j, fj) = coordinate(max(u, 0) / (max(u, 0) + Self.scale), n)
        let kq = Self.k(albedo: w, asymmetry: asymmetry)
        let (k, fk) = coordinate(1 - kq / Self.kMax, m)
        var down = 0.0, up = 0.0
        for c in 0..<8 {
            let di = c & 1, dj = (c >> 1) & 1, dk = (c >> 2) & 1
            let weight = (di == 1 ? fi : 1 - fi) * (dj == 1 ? fj : 1 - fj) * (dk == 1 ? fk : 1 - fk)
            let e = 2 * ((i + di) + n * ((j + dj) + n * (k + dk)))
            down += weight * Double(values[e])
            up += weight * Double(values[e + 1])
        }
        let decay = Self.decay(depth: max(t, 0), k: kq)
        return (down * decay, up * decay)
    }

    /// J (cd/m² per unit extinction) as the plumes' march takes it:
    /// `SmokeScattering.source` with the streams from the table, a grey
    /// albedo (the kerosene smoke's soot and condensate are grey).
    public func source(albedo w: Double, light l: SmokeScattering.Light) -> Spectrum3 {
        let g = asymmetry
        let phase = CloudPhase.henyeyGreenstein(l.cosView, g: g), direct = exp(-l.sunDepth)
        let s = sample(depth: l.sunDepth, below: max(l.sunChord - l.sunDepth, 0), albedo: w)
        let diffuse = SmokeScattering.streamRadiance(down: s.down, up: s.up, muUp: -l.cosView)
        let column = max(l.ambientChord, 0), t = min(max(l.ambientDepth, 0), column), c = min(max(l.cosAxis, -1), 1)
        let a = sample(depth: t, below: column - t, albedo: w), b = sample(depth: column - t, below: t, albedo: w)
        let sideUp = Double.pi * SmokeScattering.streamRadiance(down: a.down, up: a.up, muUp: -c)
        let sideDown = Double.pi * SmokeScattering.streamRadiance(down: b.down, up: b.up, muUp: c)
        let fromUp = exp(-t), fromDown = exp(-(column - t))
        func channel(_ sun: Double, _ inScatter: Double, _ upE: Double, _ downE: Double) -> Double {
            let wu = upE * 0.5 * (1 + c), wd = downE * 0.5 * (1 - c)
            let unscattered = wu + wd > 1e-30 ? (wu * fromUp + wd * fromDown) / (wu + wd)
                : 0.5 * (1 + c) * fromUp + 0.5 * (1 - c) * fromDown
            return w * (sun * (phase * direct + diffuse) + upE * sideUp + downE * sideDown + inScatter * unscattered)
        }
        return Spectrum3(channel(l.sun.r, l.ambient.r, l.ambientUp.r, l.ambientDown.r),
                         channel(l.sun.g, l.ambient.g, l.ambientUp.g, l.ambientDown.g),
                         channel(l.sun.b, l.ambient.b, l.ambientUp.b, l.ambientDown.b))
    }
}
