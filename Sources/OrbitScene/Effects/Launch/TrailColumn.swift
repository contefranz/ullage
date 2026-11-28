import Foundation
import OrbitCore

/// The exhaust trail as a column of Gaussian smoke (look round 2, LR5 PR2),
/// closed form in each node's age, so that a frame, a rebuild and any warp
/// agree. This file holds the column's physics; `TrailChain` lays its nodes
/// and `TrailPass` draws them.
public enum TrailColumn {
    // MARK: Coflow growth

    /// A slice of the jet past P2's hand-over, still faster than the air it
    /// runs with: the top-hat jet of `JetPath` in a pure coflow of speed U,
    /// in closed form in the slice's age.
    ///
    /// With y = b² u (the volume flux over π: half-width b, the jet fluid's
    /// speed u = U + Δ) and m = b² u Δ (its excess momentum flux over π, kept
    /// in a coflow: the air taken in brings the stream's momentum), shear
    /// entrainment dy/ds = 2 α1 b Δ (`JetPath.shearEntrainment`) along the
    /// path, the slice's age t = ∫ ds / u, gives
    ///   dy/dt = 2 α1 m √(U y + m) / y,
    /// so with z = √(U y + m) and a = √m,
    ///   z³ − 3 a² z + 2 a³ = (z − a)²(z + 2a) = that at the start + 3 U² α1 m t.
    /// Writing z = a + U η keeps U out of the denominators:
    ///   η² (U η + 3a) = (y0 / (z0 + a))² (z0 + 2a) + 3 α1 m t,
    /// one cubic in η, then y = η (U η + 2a), z = a + U η, b = y / z,
    /// Δ = m / y; and the slice's drift through the air, ∫ Δ dt =
    /// (η − y0 / (z0 + a)) / α1. In still air (U = 0) b² = (y0² + 4 α1 m^(3/2) t)
    /// / m, the momentum jet's b ∝ √t; in a strong coflow b³ grows as t, the
    /// weak jet's b ∝ s^(1/3) (Tennekes and Lumley 1972), which `JetPath`
    /// is checked against.
    public struct Coflow: Equatable {
        /// The coflow's speed (the airspeed), m/s.
        public var stream: Double
        /// y0 and m at the start, m³/s and m⁴/s².
        public var flux: Double
        public var excessMomentum: Double

        /// The slice of half-width `halfWidth` (m) whose fluid runs `excess`
        /// m/s faster than a coflow of `stream` m/s.
        public init(halfWidth b: Double, excess: Double, stream: Double) {
            self.stream = max(stream, 0)
            let u = self.stream + max(excess, 0)
            flux = b * b * u
            excessMomentum = b * b * u * max(excess, 0)
        }

        /// The state at age `t` (s): half-width (m), excess speed (m/s) and
        /// the drift through the air since the start (m).
        public func state(age t: Double) -> (halfWidth: Double, excess: Double, drift: Double) {
            let m = excessMomentum, u = stream, y0 = flux
            guard m > 0, y0 > 0 else { return ((y0 / max(u, 1e-12)).squareRoot(), 0, 0) }
            let a = m.squareRoot(), z0 = (u * y0 + m).squareRoot(), eta0 = y0 / (z0 + a)
            let e = eta0 * eta0 * (z0 + 2 * a) + 3 * JetPath.shearEntrainment * m * max(t, 0)
            let eta = Self.root(u: u, a: a, e: e)
            let y = eta * (u * eta + 2 * a), z = a + u * eta
            return (y / z, m / y, (eta - eta0) / JetPath.shearEntrainment)
        }

        /// The root η ≥ 0 of η² (u η + 3a) = e: Newton from above (the cubic
        /// is increasing and convex there, so it converges from either
        /// over-estimate, √(e / 3a) or ∛(e / u), monotonically).
        static func root(u: Double, a: Double, e: Double) -> Double {
            guard e > 0 else { return 0 }
            var x = (e / (3 * a)).squareRoot()
            if u > 0 { x = min(x, cbrt(e / u)) }
            for _ in 0..<40 {
                let f = x * x * (u * x + 3 * a) - e, df = x * (3 * u * x + 6 * a)
                guard df > 0 else { break }
                let next = x - f / df
                if next >= x || x - next <= 1e-15 * x { return max(next, 0) }
                x = next
            }
            return x
        }
    }

    // MARK: The line thermal

    /// The trail's heat lifting it: a bent-over line thermal (the plume of a
    /// moving source seen in the air's frame, each slice a 2-D thermal) in
    /// air of buoyancy frequency N. Its buoyancy per metre B = g Q′ / (ρ c_p T)
    /// (Q′ the heat left in a metre, J/m) drives its momentum per metre,
    /// d(π r² w)/dt = B, and stratification takes it back, dB/dt = −N² π r² w;
    /// it entrains as r = β z. So π β² z³ / 3 = (B / N²)(1 − cos N t): in
    /// neutral air z = (3 B t² / (2 π β²))^(1/3), Briggs's bent-over rise
    /// 1.6 F^(1/3) x^(2/3) / U with F = B U / π (1.587 at β = 0.6); in stable
    /// air it peaks at N t = π, z = (6 B / (π β² N²))^(1/3), Briggs's
    /// 2.6 (F / (U s))^(1/3) (2.554), and holds there (Briggs 1975, "Plume
    /// rise predictions").
    public struct LineThermal: Equatable {
        /// β, the line thermal's entrainment (Briggs's 0.6 for bent-over
        /// plumes).
        public static let entrainment = 0.6
        /// B, m³/s², and N, 1/s.
        public var buoyancy: Double
        public var frequency: Double
        /// The virtual origin, R0/β (m): the column it lifts is already R0
        /// in radius at age 0, so it rises as a finite source (Briggs), its
        /// radius R0 + β z.
        public var origin: Double

        public init(buoyancy: Double, frequency: Double, origin: Double = 0) {
            self.buoyancy = max(buoyancy, 0)
            self.frequency = max(frequency, 0)
            self.origin = max(origin, 0)
        }

        /// The buoyancy per metre of `heat` J/m in air of `density`
        /// (kg/m³) and `temperature` (K), c_p 1,004.7 J/(kg K): g Q′ / (ρ c_p T).
        public static func buoyancy(heat: Double, density: Double, temperature: Double) -> Double {
            guard density > 0, temperature > 0 else { return 0 }
            return 9.806_65 * heat / (density * 1_004.7 * temperature)
        }

        /// The rise at age `t` (s), m, from the virtual origin z0 = `origin`:
        /// (z + z0)³ − z0³ = 3 B (1 − cos N t) / (π β² N²), held at its peak
        /// past N t = π; 3 B t² / (2 π β²) where N t is small (the same, to
        /// its series). With z0 = 0, the point source.
        public func rise(age t: Double) -> Double {
            let beta2 = Self.entrainment * Self.entrainment, t = max(t, 0)
            let nt = min(frequency * t, Double.pi)
            // (1 − cos x) / x² = 2 sin²(x/2) / x², ½ at x = 0.
            let half = nt < 1e-4 ? 0.5 - nt * nt / 24 : 2 * pow(sin(0.5 * nt), 2) / (nt * nt)
            let tEff = frequency > 0 ? min(t, Double.pi / frequency) : t
            let rhs = 3 * buoyancy * 2 * half * tEff * tEff / (2 * Double.pi * beta2)
            return cbrt(rhs + origin * origin * origin) - origin
        }

        /// The rise's speed at age `t`, m/s.
        public func speed(age t: Double) -> Double {
            let z = rise(age: t) + origin
            guard z > 0, frequency * t < Double.pi else { return 0 }
            // π β² (z + z0)² ż = (B / N) sin N t, or B t.
            let p = frequency > 0 ? buoyancy / frequency * sin(frequency * t) : buoyancy * t
            return p / (Double.pi * Self.entrainment * Self.entrainment * z * z)
        }
    }

    // MARK: Turbulent diffusion

    /// The cross-section of a smoke line in turbulent air, as a covariance
    /// in the plane across it (y horizontal, z up), in closed form in age.
    ///
    /// - **Below the mixed layer's top** z_i the convective layer's eddy
    ///   diffusivity K = κ w* z (1 − z/z_i)² (Troen and Mahrt 1986, the
    ///   profile's exponent 2; κ 0.4), the same across and up, at the line's
    ///   height: each variance grows by 2 K t.
    /// - **Above it** the free troposphere's and stratosphere's weak
    ///   turbulence in the wind's shear s = ∂u/∂z across the line, with
    ///   diffusivities D_h, D_v and D_s: dΣ/dt = A Σ + Σ Aᵀ + 2D, A = [[0, s],
    ///   [0, 0]], whose solution (Konopka 1995, as Schumann 2012's contrail
    ///   model has it) is
    ///   σzz = σzz0 + 2 D_v t,
    ///   σyz = σyz0 + s σzz0 t + 2 D_s t + s D_v t²,
    ///   σyy = σyy0 + 2 D_h t + 2 s σyz0 t + s² σzz0 t² + 2 s D_s t² + (2/3) s² D_v t³.
    public struct Spread: Equatable {
        public var yy: Double
        public var yz: Double
        public var zz: Double

        public init(yy: Double, yz: Double, zz: Double) {
            self.yy = yy
            self.yz = yz
            self.zz = zz
        }

        /// A round cross-section of standard deviation `sigma`.
        public init(sigma: Double) { self.init(yy: sigma * sigma, yz: 0, zz: sigma * sigma) }

        /// Konopka's covariance after `t` s in shear `shear` (1/s) with
        /// diffusivities `horizontal`, `vertical` and `cross` (m²/s).
        public func sheared(after t: Double, shear s: Double, horizontal dh: Double, vertical dv: Double,
                            cross ds: Double = 0) -> Spread {
            let t = max(t, 0)
            return Spread(yy: yy + 2 * dh * t + 2 * s * yz * t + s * s * zz * t * t + 2 * s * ds * t * t
                              + 2.0 / 3.0 * s * s * dv * t * t * t,
                          yz: yz + s * zz * t + 2 * ds * t + s * dv * t * t,
                          zz: zz + 2 * dv * t)
        }

        /// Above the mixed layer, Schumann's (2012, GMD 5, 543) contrail
        /// plume: Konopka's covariance with D_V = c_V w′² / N (his Eq. 35,
        /// c_V 0.2, w′ 0.1 m/s, N at least 0.001 1/s; sedimentation left out,
        /// the trail's droplets falling at under a cm/s), D_S = 0 and
        /// D_H = c_H D² S_T (Eq. 36, c_H 0.1) on the plume's depth D² = 8 σzz,
        /// which grows linearly, so that the whole stays closed form:
        /// σzz = σzz0 + 2 D_V t, σyz = σyz0 + S σzz0 t + S D_V t²,
        /// σyy = σyy0 + 16 c_H S_T (σzz0 t + D_V t²) + 2 S σyz0 t + S² σzz0 t² + (2/3) S² D_V t³,
        /// S the shear across the line, S_T the wind's whole shear.
        public func schumann(after t: Double, normalShear s: Double, totalShear st: Double, frequency n: Double,
                             turbulence w: Double = 0.1) -> Spread {
            let t = max(t, 0), dv = 0.2 * w * w / max(n, 0.001), ch = 0.1
            return Spread(yy: yy + 16 * ch * abs(st) * (zz * t + dv * t * t) + 2 * s * yz * t + s * s * zz * t * t
                              + 2.0 / 3.0 * s * s * dv * t * t * t,
                          yz: yz + s * zz * t + s * dv * t * t,
                          zz: zz + 2 * dv * t)
        }

        /// The covariance after `t` s at diffusivity `k` (m²/s) every way.
        public func diffused(after t: Double, diffusivity k: Double) -> Spread {
            Spread(yy: yy + 2 * k * max(t, 0), yz: yz, zz: zz + 2 * k * max(t, 0))
        }

        /// Its principal standard deviations (m) and the angle of the
        /// larger from y towards z (rad).
        public var principal: (major: Double, minor: Double, angle: Double) {
            let mean = 0.5 * (yy + zz), d = (0.25 * (yy - zz) * (yy - zz) + yz * yz).squareRoot()
            return ((mean + d).squareRoot(), max(mean - d, 0).squareRoot(), 0.5 * atan2(2 * yz, yy - zz))
        }
    }

    /// Troen and Mahrt's (1986) eddy diffusivity at height `z` (m) in a
    /// convective mixed layer of depth `top` (z_i) and velocity scale
    /// `convective` (w*): κ w* z (1 − z/z_i)², κ 0.4; none above it.
    public static func mixedLayerDiffusivity(height z: Double, top zi: Double, convective w: Double) -> Double {
        guard zi > 0, z > 0, z < zi else { return 0 }
        let f = 1 - z / zi
        return 0.4 * w * z * f * f
    }

    // MARK: The node

    /// The turbulence a node's height has: the convective mixed layer's
    /// (below z_i) or the stratified air's above it (Schumann's).
    public struct Air: Equatable {
        /// The node's height above the ground, m.
        public var height: Double
        /// The mixed layer's top z_i (m) and its velocity scale w* (m/s):
        /// the launch morning's at the Cape (L, plan §6).
        public var mixedLayerTop: Double
        public var convective: Double
        /// The buoyancy frequency N (1/s), the wind's shear across the line
        /// S and its whole shear S_T (1/s), the air's density (kg/m³) and
        /// temperature (K).
        public var frequency: Double
        public var normalShear: Double
        public var totalShear: Double
        public var density: Double
        public var temperature: Double
        /// The wind's shear, ∂w/∂z (the anchor's axes, 1/s): nodes at
        /// different heights drift on different winds, so the chain and each
        /// node deform by F = I + (∂w/∂z ⊗ up) t (`Node.sectionCovariance`).
        public var shear: Vec3

        public init(height: Double, mixedLayerTop: Double, convective: Double, frequency: Double, normalShear: Double,
                    totalShear: Double, density: Double, temperature: Double, shear: Vec3 = .zero) {
            self.height = height
            self.mixedLayerTop = mixedLayerTop
            self.convective = convective
            self.frequency = frequency
            self.normalShear = normalShear
            self.totalShear = totalShear
            self.density = density
            self.temperature = temperature
            self.shear = shear
        }
    }

    /// D_V above the mixed layer (m²/s): Schumann's (2012) c_V w′² / N, c_V
    /// 0.2, w′ 0.1 m/s, N at least 0.001 1/s.
    public static func verticalDiffusivity(frequency n: Double, turbulence w: Double = 0.1) -> Double {
        0.2 * w * w / max(n, 0.001)
    }

    /// A node's cross-section at an age, in 3-D: the line through it and
    /// the covariance across it (`Node.section`).
    public struct Section: Equatable {
        /// The line from the node to its next one, as their centres stand
        /// (m, the anchor's axes): its direction is the line's there, its
        /// length the local spacing.
        public var line: Vec3
        /// The node's covariance Σ(a) (m², the anchor's axes) with the
        /// line's own length left out: across `line` it is the line's.
        public var covariance: Mat3
        /// Σ across the line: the slice of the line's density by the plane
        /// across it (y its horizontal across, z the rest; `Spread`), its
        /// principal axes (unit) and their σ (m), the major first.
        public var spread: Spread
        public var major: Vec3
        public var minor: Vec3
        public var majorSigma: Double
        public var minorSigma: Double

        public var direction: Vec3 { line.length > 1e-12 ? line.normalized : line }
        public var spacing: Double { line.length }
    }

    /// Six-point Gauss–Legendre on [−1, 1]: the positive abscissae and
    /// their weights.
    static let gauss6: [(x: Double, w: Double)] = [(0.238_619_186_083_196_9, 0.467_913_934_572_691_0),
                                                   (0.661_209_386_466_264_5, 0.360_761_573_048_138_6),
                                                   (0.932_469_514_203_152_1, 0.171_324_492_379_170_4)]

    /// Four-point Gauss–Legendre on [−1, 1]: the positive abscissae and
    /// their weights.
    static let gauss4: [(x: Double, w: Double)] = [(0.339_981_043_584_856_3, 0.652_145_154_862_546_1),
                                                   (0.861_136_311_594_052_6, 0.347_854_845_137_453_9)]

    static func outer(_ a: Vec3, _ b: Vec3) -> Mat3 { Mat3(rows: b * a.x, b * a.y, b * a.z) }

    /// A node's own growth's moments, I0 = ∫₀ᵍ W dτ and I1 = ∫₀ᵍ τ W dτ, and
    /// W, at ages g from 0 to `ageLimit` (s): halving back from the
    /// window's end to a sixteenth of it, and from it on each 1.3 times the
    /// last, with the thermal's peak among them (W's kinks fall on them),
    /// each step by four-point Gauss–Legendre. Between them I0 and I1 are
    /// cubic Hermite in the age, their derivatives W and τ W (to 1e-4 of
    /// them, or of σ0² a and σ0² a² where they are small); so J0 = I0 and
    /// J1 = a I0 − I1 at any age are a lookup, the node's own as the rest
    /// is.
    struct Moments {
        static let ageLimit = 1.1 * TrailChain.lifetime
        var ages: [Double] = []
        var w: [Double] = []
        var i0: [Double] = []
        var i1: [Double] = []

        /// J0 and J1 at age `a`, or nil past the table.
        func moments(age a: Double) -> (Double, Double)? {
            guard let last = ages.last, a <= last, ages.count > 1 else { return nil }
            var lo = 0, hi = ages.count - 1
            while hi - lo > 1 {
                let mid = (lo + hi) / 2
                if ages[mid] <= a { lo = mid } else { hi = mid }
            }
            let x0 = ages[lo], x1 = ages[hi], h = x1 - x0, t = h > 0 ? (a - x0) / h : 0
            let t2 = t * t, t3 = t2 * t
            let h00 = 2 * t3 - 3 * t2 + 1, h10 = t3 - 2 * t2 + t, h01 = -2 * t3 + 3 * t2, h11 = t3 - t2
            let i0a = h00 * i0[lo] + h10 * h * w[lo] + h01 * i0[hi] + h11 * h * w[hi]
            let i1a = h00 * i1[lo] + h10 * h * x0 * w[lo] + h01 * i1[hi] + h11 * h * x1 * w[hi]
            return (i0a, a * i0a - i1a)
        }
    }

    /// A node of the trail: the exhaust of `spacing` metres of the jet at
    /// the joint (a lattice step), left in the air at `laid` where P2's
    /// plume handed it over, as one Gaussian whose every parameter is
    /// closed form in its age:
    /// - its cross-section (`section`): P2's column's Gaussian width σ0, grown
    ///   as the jet goes on spreading in the coflow (`Coflow`, from the
    ///   hand-over's top-hat jet: σ0 b(a)/b0) and as the line thermal
    ///   entrains (`LineThermal`, its radius R0 + β z, σ half of it), spread
    ///   by the turbulence below or above the mixed layer's top, and turned
    ///   and stretched by the wind's shear with the line it lies on;
    /// - its place: where laid, carried on the wind, risen by the thermal,
    ///   and drifted back along the path by the jet's excess speed;
    /// - its extinction: P2's column per metre times its local spacing while
    ///   it crosses the window (so the line there is P2's column however
    ///   the jet closes the nodes up), then times that spacing as it
    ///   crossed, conserved as it spreads (κ λ for the smoke's mass;
    ///   `carried`), and its `share` of the exhaust; faded in linearly in
    ///   how far it has gone from the window's start, U a + ½ A a² plus the
    ///   jet's drift (P2 fading out as the complement of that ramp seen
    ///   through σ along, `PlumeAirflow.trailFade`).
    public struct Node: Equatable {
        public var laid: Epoch
        /// Where laid, the anchor's axes (m); the path's direction there
        /// (unit, the vehicle's motion through the air) and the local
        /// vertical.
        public var position: Vec3
        public var tangent: Vec3
        public var up: Vec3
        /// The wind at its height, the anchor's axes (m/s).
        public var wind: Vec3
        /// The metres of the jet at the joint it stands for, the lattice's
        /// step (25 m): nodes are laid `spacing` / (V + u0) s apart, and its
        /// local spacing laid (`Section.spacing`) is this.
        public var spacing: Double
        /// P2's column at the hand-over, the jet there, its heat per metre
        /// (J/m) and the air.
        public var column: PlumeAirflow.Column
        public var coflow: Coflow
        public var heat: Double
        public var air: Air
        /// The hand-over's window, 2w (m), it fades in over.
        public var window: Double
        /// The airspeed's rate where it was laid (m/s², at least 0): the
        /// vehicle drawing away from it faster as it climbs.
        public var acceleration: Double
        /// P2's column at the window's start and end: as it crosses the
        /// window the node takes P2's where it is (its width and
        /// cross-section), and then goes on from P2's at the window's end,
        /// growing by the coflow (`ownWidth`, `crossSection`); nil to carry
        /// `column` throughout.
        public var windowColumns: (start: PlumeAirflow.Column, end: PlumeAirflow.Column)?
        /// The soot's burn across the window (`PlumeAirflow.SootBurn`): its
        /// soot taken as P2 burns it where it is; nil to take it linearly.
        public var windowBurn: PlumeAirflow.SootBurn?
        /// The share of the exhaust laid with it that the trail holds, 0...1:
        /// what the fountain does not bring back to the pad
        /// (`PadExhaust.reaching`, LR4's ground cloud holding the rest). Its
        /// extinction is P2's column times it (its `heat` is its own already).
        public var share: Double
        /// The age at which it has crossed the window (s), `fadeIn`, kept.
        public private(set) var crossed = 0.0
        /// The jet's half-width (m) and excess (m/s) laid, and its
        /// half-width as it crossed the window, kept.
        private var laidHalfWidth = 1e-9
        private var laidExcess = 0.0
        private var crossedHalfWidth = 1e-9
        /// Its local spacing as it crossed the window (m), kept: what it
        /// carries P2's column over from then on (`carried`).
        public private(set) var crossedSpacing = 25.0
        /// Its own growth's moments, tabulated when laid (`Moments`).
        private var table = Moments()

        public init(laid: Epoch, position: Vec3, tangent: Vec3, up: Vec3, wind: Vec3, spacing: Double,
                    column: PlumeAirflow.Column, coflow: Coflow, heat: Double, air: Air, window: Double,
                    acceleration: Double = 0, share: Double = 1,
                    windowColumns: (start: PlumeAirflow.Column, end: PlumeAirflow.Column)? = nil,
                    windowBurn: PlumeAirflow.SootBurn? = nil) {
            self.laid = laid
            self.position = position
            self.tangent = tangent
            self.up = up
            self.wind = wind
            self.spacing = spacing
            self.column = column
            self.coflow = coflow
            self.heat = heat
            self.air = air
            self.window = window
            self.acceleration = acceleration
            self.share = min(max(share, 0), 1)
            self.windowColumns = windowColumns
            self.windowBurn = windowBurn
            let start = coflow.state(age: 0)
            laidHalfWidth = max(start.halfWidth, 1e-9)
            laidExcess = start.excess
            crossed = fadeIn
            let jet = coflow.state(age: crossed)
            crossedHalfWidth = max(jet.halfWidth, 1e-9)
            crossedSpacing = max(line(age: crossed, jet: jet, thermal: thermal).length, 1e-3)
            table = tabulated()
        }

        /// Its `Moments`.
        func tabulated() -> Moments {
            let th = thermal
            let first = max(crossed, 0.02)
            var ages = [0.0, first / 16, first / 8, first / 4, first / 2], g = first
            while g < Moments.ageLimit {
                ages.append(g)
                g *= 1.3
            }
            ages.append(Moments.ageLimit)
            if th.frequency > 0, case let peak = Double.pi / th.frequency, peak < Moments.ageLimit, !ages.contains(peak) {
                ages.append(peak)
                ages.sort()
            }
            var m = Moments()
            m.ages = ages
            var i0 = 0.0, i1 = 0.0
            for (k, a) in ages.enumerated() {
                if k > 0 {
                    let lo = ages[k - 1], half = 0.5 * (a - lo), mid = 0.5 * (a + lo)
                    for q in TrailColumn.gauss4 {
                        for tau in [mid - half * q.x, mid + half * q.x] {
                            let w = q.w * half * growth(age: tau, jet: coflow.state(age: tau), thermal: th)
                            i0 += w
                            i1 += w * tau
                        }
                    }
                }
                m.w.append(growth(age: a, jet: coflow.state(age: a), thermal: th))
                m.i0.append(i0)
                m.i1.append(i1)
            }
            return m
        }

        public static func == (a: Node, b: Node) -> Bool {
            a.laid == b.laid && a.position == b.position && a.tangent == b.tangent && a.up == b.up && a.wind == b.wind
                && a.spacing == b.spacing && a.column == b.column && a.coflow == b.coflow && a.heat == b.heat
                && a.air == b.air && a.window == b.window && a.acceleration == b.acceleration && a.share == b.share
                && a.windowColumns?.start == b.windowColumns?.start && a.windowColumns?.end == b.windowColumns?.end
                && a.windowBurn == b.windowBurn
        }

        typealias JetState = (halfWidth: Double, excess: Double, drift: Double)

        /// Its cross-section's own width at age `a` (m), before the thermal's
        /// entrainment and the air's turbulence: P2's where it is in the
        /// window while it crosses it, then the coflow's growth from P2's at
        /// the window's end (without the window's widths, the coflow's from
        /// `startWidth`).
        public func ownWidth(age a: Double) -> Double {
            let a = max(a, 0)
            return ownWidth(age: a, jet: coflow.state(age: a))
        }

        func ownWidth(age a: Double, jet: JetState) -> Double {
            guard let c = windowColumns, window > 0 else { return startWidth * jet.halfWidth / laidHalfWidth }
            if a <= crossed {
                return c.start.sigma + (c.end.sigma - c.start.sigma) * share(travelled(age: a, drift: jet.drift))
            }
            return c.end.sigma * jet.halfWidth / crossedHalfWidth
        }

        /// Its own width laid (m), σ0: P2's at the window's start (without
        /// the window's widths, `startWidth`).
        public var laidWidth: Double { (window > 0 ? windowColumns?.start.sigma : nil) ?? startWidth }

        /// How far through the window it is at age `a`, 0...1.
        public func windowShare(age a: Double) -> Double { share(travelled(age: a)) }

        func share(_ travelled: Double) -> Double { window > 0 ? min(max(travelled / window, 0), 1) : 1 }

        /// Its extinction cross-section per metre at age `a` (m): P2's where
        /// it is in the window, then P2's at its end (without the window's
        /// columns, `column`'s).
        public func crossSection(age a: Double) -> Double { crossSection(share: windowShare(age: a)) }

        func crossSection(share f: Double) -> Double {
            guard let c = windowColumns else { return column.crossSection }
            guard let b = windowBurn else { return c.start.crossSection + (c.end.crossSection - c.start.crossSection) * f }
            // The soot as P2 burns it there; the rest between the ends.
            let rest0 = c.start.crossSection - c.start.sootCrossSection, rest1 = c.end.crossSection - c.end.sootCrossSection
            return rest0 + (rest1 - rest0) * f + b.soot(share: f, start: c.start.sootCrossSection, end: c.end.sootCrossSection)
        }

        /// The Gaussian width of P2's column at the hand-over, m.
        public var startWidth: Double {
            column.depth > 0 ? column.crossSection / (column.depth * (2 * Double.pi).squareRoot()) : 0
        }

        /// Which way it rises: the vertical's part across the line (unit;
        /// along the vertical for a level line), and that part's length,
        /// cos θ for a line climbing at θ. Only the buoyancy across a line
        /// bends it; along it, it drives a flow along a uniform column that
        /// shows nowhere.
        public var rising: (direction: Vec3, share: Double) {
            let across = up - tangent * up.dot(tangent), share = across.length
            return share > 1e-9 ? (across * (1 / share), share) : (up, 0)
        }

        /// Its line thermal, across it: the buoyancy's part across the line,
        /// B cos θ, and the stratification's for a rise that climbs cos θ of
        /// it, N cos θ (level, Briggs's; standing upright, none), from the
        /// virtual origin of a column already R0 = 2 σ0 in radius
        /// (`LineThermal.origin`, R0 / β).
        public var thermal: LineThermal {
            let c = rising.share
            return LineThermal(buoyancy: c * LineThermal.buoyancy(heat: heat, density: air.density,
                                                                  temperature: air.temperature),
                               frequency: c * air.frequency, origin: 2 * laidWidth / LineThermal.entrainment)
        }

        /// W(a), its own variance's growth since laid (m²): the coflow's,
        /// ownWidth² − σ0², and the thermal's, its σ ½ β (z + z0) (σ0 at
        /// z = 0) squared less σ0². Each grows the section every way across
        /// the line it then lies on.
        func growth(age a: Double, jet: JetState, thermal th: LineThermal) -> Double {
            let s0 = laidWidth, grown = ownWidth(age: a, jet: jet)
            let entrained = 0.5 * LineThermal.entrainment * (th.rise(age: a) + th.origin)
            return grown * grown + entrained * entrained - 2 * s0 * s0
        }

        /// J0 and J1, ∫₀ᵃ (a − τ)ᵏ W(τ) dτ: from its table (`Moments`), and
        /// past it (or untabulated) by six-point Gauss–Legendre over the
        /// pieces between W's kinks (the window's end, the thermal's peak).
        func growthMoments(age a: Double, thermal th: LineThermal) -> (Double, Double) {
            guard a > 0 else { return (0, 0) }
            if let m = table.moments(age: a) { return m }
            return integratedMoments(age: a, thermal: th)
        }

        func integratedMoments(age a: Double, thermal th: LineThermal) -> (Double, Double) {
            guard a > 0 else { return (0, 0) }
            let peak = th.frequency > 0 ? Double.pi / th.frequency : a
            let c1 = min(max(crossed, 0), a), c2 = min(max(peak, c1), a)
            var j0 = 0.0, j1 = 0.0
            func piece(_ lo: Double, _ hi: Double) {
                guard hi > lo else { return }
                let half = 0.5 * (hi - lo), mid = 0.5 * (hi + lo)
                func add(_ tau: Double, _ weight: Double) {
                    let w = weight * half * growth(age: tau, jet: coflow.state(age: tau), thermal: th)
                    j0 += w
                    j1 += w * (a - tau)
                }
                for q in TrailColumn.gauss6 {
                    add(mid - half * q.x, q.w)
                    add(mid + half * q.x, q.w)
                }
            }
            piece(0, c1)
            piece(c1, c2)
            piece(c2, a)
            return (j0, j1)
        }

        /// Its cross-section at age `a` (s), in 3-D.
        ///
        /// The wind at a height z + δz is w + s δz, s = ∂w/∂z (`Air.shear`,
        /// horizontal), so the air about the node deforms by F(a) = I + a G,
        /// G = s ⊗ up, as the chain of centres does (each carried on the wind
        /// at its own height). G² = 0, so the covariance, dΣ/dτ = G Σ + Σ Gᵀ
        /// + Q(τ), is closed form:
        ///   Σ(a) = F Σ0 Fᵀ + ∫₀ᵃ F(a − τ) Q(τ) F(a − τ)ᵀ dτ,
        ///   F X Fᵀ = X + x (s ⊗ X up + X up ⊗ s) + x² (upᵀ X up) s ⊗ s,
        /// with Σ0 = σ0² (I − t ⊗ t) across the laid tangent t (the line's own
        /// length, along F t, drops out across it) and the sources
        /// Q = 2 D + W′ I: the own growth (`growth`) every way, and the
        /// turbulence: below the mixed layer's top K I (Troen and Mahrt);
        /// above it Schumann's D_V up ⊗ up and D_H across it, D_H = c_H D²
        /// S_T on the plume's depth D² = 8 σzz, σzz = c σ0² + 2 D_V τ + c W
        /// (c = 1 − (t · up)², the section's vertical share). So with
        /// M_k = ∫ (a − τ)ᵏ Q dτ, whose W′ parts integrate by parts to W(a),
        /// J0 and 2 J1 (`growthMoments`), the integral is M0 + s ⊗ M1 up +
        /// M1 up ⊗ s + (upᵀ M2 up) s ⊗ s. For a level line with the shear
        /// across it this is Konopka's (`Spread.sheared`); climbing at θ, the
        /// shear across the section is S cos θ, and along the heading it
        /// tilts the line itself (F t).
        ///
        /// The line through the node runs to its next one, laid Δt = spacing
        /// / (V + u0) later: V Δt of the air's path, now F t long, the
        /// difference of their drifts, u(a) Δt along t, and of their rises,
        /// ż Δt (the younger lower while it rises). Across that line Σ is
        /// the line's own cross-section (a line of Gaussians whose length
        /// along it goes to infinity has, in any plane across it, the
        /// covariance P Σ P, P = I − d ⊗ d).
        public func section(age a: Double) -> Section {
            let a = max(a, 0)
            return section(age: a, jet: coflow.state(age: a), thermal: thermal)
        }

        func section(age a: Double, jet: JetState, thermal th: LineThermal) -> Section {
            let u = up, t = tangent, ut = u.dot(t), c = max(1 - ut * ut, 0)
            let s = air.shear - u * air.shear.dot(u), sheared = s.lengthSquared > 1e-30
            let s0 = laidWidth, v0 = s0 * s0
            let w = growth(age: a, jet: jet, thermal: th)
            let above = air.height >= air.mixedLayerTop, st = abs(air.totalShear)
            let (j0, j1) = sheared || (above && st > 0) ? growthMoments(age: a, thermal: th) : (0, 0)
            // The turbulence's M0 (horizontal and vertical) and the parts of
            // M1 and M2 along up.
            let horizontal, vertical, m1, m2: Double
            if above {
                let dv = TrailColumn.verticalDiffusivity(frequency: air.frequency)
                horizontal = 16 * 0.1 * st * (c * v0 * a + dv * a * a + c * j0)
                vertical = 2 * dv * a
                m1 = dv * a * a + j0
                m2 = 2.0 / 3.0 * dv * a * a * a + 2 * j1
            } else {
                let k = mixedLayerDiffusivity(height: air.height, top: air.mixedLayerTop, convective: air.convective)
                horizontal = 2 * k * a
                vertical = horizontal
                m1 = k * a * a + j0
                m2 = 2.0 / 3.0 * k * a * a * a + 2 * j1
            }
            var sigma = Mat3.identity * (v0 + horizontal + w) + TrailColumn.outer(t, t) * -v0
                + TrailColumn.outer(u, u) * (vertical - horizontal)
            if sheared {
                let b = (u - t * ut) * (v0 * a) + u * m1
                sigma = sigma + TrailColumn.outer(s, b) + TrailColumn.outer(b, s) + TrailColumn.outer(s, s) * (v0 * a * a * c + m2)
            }
            let line = self.line(age: a, jet: jet, thermal: th)
            let d = line.length > 1e-9 ? line.normalized : t
            let side = d.cross(u)
            let e1 = side.length > 1e-6 ? side.normalized : PlumeLook.perpendicular(d), e2 = e1.cross(d)
            let spread = Spread(yy: e1.dot(sigma * e1), yz: e1.dot(sigma * e2), zz: e2.dot(sigma * e2))
            let p = spread.principal
            let major = e1 * cos(p.angle) + e2 * sin(p.angle)
            return Section(line: line, covariance: sigma, spread: spread, major: major, minor: d.cross(major),
                           majorSigma: p.major, minorSigma: p.minor)
        }

        /// The line from it to its next node at age `a` (`Section.line`).
        func line(age a: Double, jet: JetState, thermal th: LineThermal) -> Vec3 {
            let t = tangent, u = up, ut = u.dot(t), s = air.shear - u * air.shear.dot(u)
            let v = coflow.stream, dt = spacing / max(v + laidExcess, 1e-6)
            return (t + s * (a * ut)) * (v * dt) + t * (jet.excess * dt) - rising.direction * (th.speed(age: a) * dt)
        }

        /// The metres of its line it carries P2's column over at age `a`:
        /// its local spacing while it crosses the window, so that the line
        /// there is P2's column per metre however the jet closes the nodes up
        /// (`spacing`, 25 m, as laid), then that as it crossed, kept (its
        /// extinction conserved as the line closes up and stretches on).
        public func carried(age a: Double) -> Double {
            let a = max(a, 0)
            guard a < crossed else { return crossedSpacing }
            return line(age: a, jet: coflow.state(age: a), thermal: thermal).length
        }

        /// Its extinction at age `a` unfaded, m²: P2's column per metre over
        /// what it carries (`carried`), times its `share`.
        public func extinction(age a: Double) -> Double { crossSection(age: a) * carried(age: a) * share }

        /// Its cross-section's covariance at age `a` (s), in the plane across
        /// its line (y horizontal, z the rest), m² (`section`).
        public func spread(age a: Double) -> Spread { section(age: a).spread }

        /// Where its centre is at age `a`, the anchor's axes.
        public func centre(age a: Double) -> Vec3 {
            let a = max(a, 0)
            return centre(age: a, drift: coflow.state(age: a).drift, rise: thermal.rise(age: a))
        }

        func centre(age a: Double, drift: Double, rise: Double) -> Vec3 {
            position + wind * a + rising.direction * rise - tangent * drift
        }

        /// How far it is behind the window's start at age `a` (m), which
        /// draws away with the vehicle: the path the vehicle has flown
        /// through the air since, U a + ½ A a², and the jet's drift through
        /// the air.
        public func travelled(age a: Double) -> Double {
            let a = max(a, 0)
            return travelled(age: a, drift: coflow.state(age: a).drift)
        }

        func travelled(age a: Double, drift: Double) -> Double {
            coflow.stream * a + 0.5 * acceleration * a * a + drift
        }

        /// Its fade-in at age `a`, 0...1: linear in how far it is behind
        /// the window's start, U a + ½ A a² + its drift (`travelled`), so
        /// that a line of them, laid as the vehicle climbs, ramps linearly
        /// over the window behind it; P2 fades as the complement of that
        /// ramp seen through σ along (`TrailChain.jointAlong`,
        /// `PlumeAirflow.trailFade`).
        public func fade(age a: Double) -> Double { window > 0 ? min(max(travelled(age: a) / window, 0), 1) : 1 }

        /// The age at which it has crossed the window (its fade complete), s.
        public var fadeIn: Double {
            guard window > 0 else { return 0 }
            var lo = 0.0, hi = window / max(coflow.stream, 1e-3) + 1
            while travelled(age: hi) < window { hi *= 2 }
            for _ in 0..<60 {
                let mid = 0.5 * (lo + hi)
                if travelled(age: mid) < window { lo = mid } else { hi = mid }
            }
            return hi
        }

        /// The node at age `a` as a Gaussian medium, centred at the anchor's
        /// `origin` subtracted (camera-relative, say): along its line σ
        /// `TrailChain.jointAlong` while it crosses the window (where P2's
        /// fade is the complement of that σ, however close the jet has
        /// brought the nodes), then growing with its local spacing from there
        /// (at least 0.6 of it, so a line of them is smooth to 0.2 %);
        /// across, its section's principal axes (`section`); its peak from its
        /// extinction cross-section, C × `carried`.
        public func medium(age a: Double, origin: Vec3 = .zero, faded: Bool = true) -> GaussianMedium {
            drawn(age: a, origin: origin, faded: faded).medium
        }

        /// The medium (`medium`) and its local spacing, m.
        func drawn(age a: Double, origin: Vec3 = .zero, faded: Bool = true) -> (medium: GaussianMedium, spacing: Double) {
            let a = max(a, 0), jet = coflow.state(age: a), th = thermal
            let x = section(age: a, jet: jet, thermal: th)
            let along = a < crossed ? TrailChain.jointAlong : TrailChain.jointAlong * x.spacing / crossedSpacing
            let sigma = Vec3(max(along, 1e-3), max(x.majorSigma, 1e-3), max(x.minorSigma, 1e-3))
            let through = share(travelled(age: a, drift: jet.drift))
            let cross = crossSection(share: through) * (a < crossed ? x.spacing : crossedSpacing) * share
                * (faded ? through : 1)
            let g = GaussianMedium(centre: centre(age: a, drift: jet.drift, rise: th.rise(age: a)) - origin,
                                   axisU: x.direction, axisV: x.major, sigma: sigma,
                                   peakExtinction: cross / (pow(2 * Double.pi, 1.5) * sigma.x * sigma.y * sigma.z),
                                   albedo: Spectrum3(repeating: column.albedo), asymmetry: column.asymmetry)
            return (g, x.spacing)
        }
    }
}
