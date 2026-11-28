import Foundation
import OrbitCore

/// LR5's two-stream (`SmokeScattering.streams`) tabulated for the plumes'
/// march (look round 2, LR3 PR1b): the mixing jets' smoke is lit by the
/// smoke scattering function the trail and the launch cloud share, and the
/// streams, evaluated per step (three float3 calls of a dozen exponentials
/// each), cost 1 ms at max-Q. The table holds them for one asymmetry g
/// (the kerosene smoke's), as the GPU reads it, a 3-D texture sampled
/// trilinearly:
/// - x: the depth t into a column lit face-on at its top, mapped
///   t/(t + `scale`) on `depthPoints` points from 0 to 1 (∞);
/// - y: the depth u still below it to the column's far side, likewise;
/// - z: the single-scattering albedo w on `albedoPoints` points, laid out
///   on 1 − √(1 − w), 0 to 1 (near a conservative smoke the streams change
///   as √(1 − w)).
///
/// Between its points it holds the streams within 0.006 of the flux in
/// and the source within 1.4 % (`SmokeStreamsTableTests`); twice the
/// depth points would gain a tenth of that.
///
/// Each entry is the diffuse downward flux (the streams' down less the
/// direct beam e^(−t), as `SmokeScattering.sunDiffuse` and
/// `ambientDiffuse` take it) and the upward flux, per unit flux into the
/// top. The sun's streams read it at (sunDepth, sunChord − sunDepth), the
/// ambient's two sides at (t, u) and (u, t) along its axis.
public struct SmokeStreamsTable {
    /// Points along each depth, and along the albedo.
    public static let depthPoints = 32, albedoPoints = 16
    /// The depths' map, t/(t + scale): half its points within 2 of the
    /// lit side, where the diffuse light changes fastest.
    public static let scale = 2.0
    /// The depth the table's last points (∞) are taken at: the streams no
    /// longer feel it.
    public static let deepest = 1e4

    public let asymmetry: Double
    /// (diffuse down, up) pairs, t fastest, then u, then w: the texture's
    /// order (width, height, depth).
    public let values: [Float]

    public init(asymmetry g: Double) {
        asymmetry = g
        let n = Self.depthPoints, m = Self.albedoPoints
        var v = [Float](repeating: 0, count: 2 * n * n * m)
        for k in 0..<m {
            let w = Self.albedo(point: k)
            for j in 0..<n {
                let u = Self.depth(point: j)
                for i in 0..<n {
                    let t = min(Self.depth(point: i), Self.deepest)
                    let e = 2 * (i + n * (j + n * k))
                    let s = SmokeScattering.streams(depth: t, column: t + min(u, Self.deepest), albedo: w, asymmetry: g)
                    v[e] = Float(max(s.down - exp(-t), 0))
                    v[e + 1] = Float(max(s.up, 0))
                }
            }
        }
        values = v
    }

    /// The albedo at grid point `k` of `albedoPoints`: laid out on
    /// 1 − √(1 − w), as the streams' k goes near a conservative smoke.
    public static func albedo(point k: Int) -> Double {
        let c = Double(k) / Double(albedoPoints - 1)
        return 1 - (1 - c) * (1 - c)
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
        let (k, fk) = coordinate(1 - (1 - min(max(w, 0), 1)).squareRoot(), m)
        var down = 0.0, up = 0.0
        for c in 0..<8 {
            let di = c & 1, dj = (c >> 1) & 1, dk = (c >> 2) & 1
            let weight = (di == 1 ? fi : 1 - fi) * (dj == 1 ? fj : 1 - fj) * (dk == 1 ? fk : 1 - fk)
            let e = 2 * ((i + di) + n * ((j + dj) + n * (k + dk)))
            down += weight * Double(values[e])
            up += weight * Double(values[e + 1])
        }
        return (down, up)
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
