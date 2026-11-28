import Foundation
import XCTest
import OrbitCore
@testable import OrbitScene

/// LR5 PR2's trail column on the CPU: its closed forms against the models
/// they are derived from.
final class TrailColumnTests: XCTestCase {
    /// The coflow's closed form against `JetPath.path` (read-only, its
    /// second-order Runge-Kutta within 0.1 %) in a pure coflow: an F-1's
    /// momentum-equivalent jet into still air and coflows of 50, 265 and
    /// 1,200 m/s, from the source and from a station part way (a hand-over):
    /// the half-width and the distance travelled at each station's age
    /// (∫ ds / u along the stations) within 0.5 %.
    func testCoflowIsJetPaths() {
        let d = 1.0, uj = 2_600.0
        for stream in [0.0, 50, 265, 1_200] {
            let path = JetPath.path(diameter: d, speed: uj, direction: .unitX, stream: Vec3(stream, 0, 0),
                                    length: 600 * d)
            XCTAssertGreaterThan(path.count, 100)
            var ages = [0.0]
            for k in 1..<path.count {
                let a = path[k - 1], b = path[k]
                ages.append(ages[k - 1] + (b.distance - a.distance) * 0.5 * (1 / a.velocity.length + 1 / b.velocity.length))
            }
            for start in [0, path.count / 3] {
                let s0 = path[start]
                let c = TrailColumn.Coflow(halfWidth: s0.halfWidth, excess: s0.velocity.length - stream, stream: stream)
                var worst = (width: 0.0, distance: 0.0)
                for k in stride(from: start + 1, to: path.count, by: 7) {
                    let t = ages[k] - ages[start], s = c.state(age: t)
                    let travelled = s.drift + stream * t, want = path[k].distance - s0.distance
                    worst.width = max(worst.width, abs(s.halfWidth / path[k].halfWidth - 1))
                    worst.distance = max(worst.distance, abs(travelled / want - 1))
                    XCTAssertEqual(s.excess, path[k].velocity.length - stream, accuracy: 0.005 * (path[k].velocity.length - stream))
                }
                print(String(format: "TrailColumnTests: coflow %4.0f m/s from station %d: width within %.4f %%, distance within %.4f %%",
                             stream, start, 100 * worst.width, 100 * worst.distance))
                XCTAssertLessThan(worst.width, 0.005, "\(stream) m/s from \(start)")
                XCTAssertLessThan(worst.distance, 0.005, "\(stream) m/s from \(start)")
            }
        }
    }

    /// The closed form's limits: still air's b² = (y0² + 4 α1 m^(3/2) t) / m,
    /// and in a strong coflow b³ growing linearly in t at 3 α1 m / U
    /// (b³ ≈ b0³ + 3 α1 (m / U) t once Δ ≪ U).
    func testCoflowLimits() {
        let still = TrailColumn.Coflow(halfWidth: 2, excess: 100, stream: 0)
        let m = still.excessMomentum, y0 = still.flux
        for t in [0.0, 0.1, 1, 10, 100] {
            let b2 = (y0 * y0 + 4 * JetPath.shearEntrainment * pow(m, 1.5) * t) / m
            XCTAssertEqual(still.state(age: t).halfWidth, b2.squareRoot(), accuracy: 1e-9 * b2.squareRoot())
        }
        let weak = TrailColumn.Coflow(halfWidth: 20, excess: 1, stream: 400)
        let s1 = weak.state(age: 100), s2 = weak.state(age: 200)
        let rate = 3 * JetPath.shearEntrainment * weak.excessMomentum / 400
        let slope = (pow(s2.halfWidth, 3) - pow(s1.halfWidth, 3)) / 100
        XCTAssertEqual(slope, rate, accuracy: 0.01 * rate)
        XCTAssertEqual(weak.state(age: 0).halfWidth, 20, accuracy: 1e-12)
        XCTAssertEqual(weak.state(age: 0).drift, 0, accuracy: 1e-12)
    }

    /// The line thermal against Briggs (1975): in neutral air the bent-over
    /// rise 1.6 F^(1/3) x^(2/3) / U, F = B U / π, within 1 %; in stable air
    /// the final rise 2.6 (F / (U s))^(1/3), s = N², within 2 %, reached at
    /// N t = π and held; and against its own equations, d(π β² z² ż)/dt = B,
    /// dB/dt = −N² π β² z² ż, in 100,000 small steps, within 1e-4.
    func testLineThermalIsBriggs() {
        let b = 2_000.0, u = 300.0, f = b * u / Double.pi
        let neutral = TrailColumn.LineThermal(buoyancy: b, frequency: 0)
        for t in [1.0, 10, 100] {
            let briggs = 1.6 * cbrt(f) * pow(u * t, 2.0 / 3) / u
            XCTAssertEqual(neutral.rise(age: t), briggs, accuracy: 0.01 * briggs, "\(t) s")
        }
        let n = 0.012
        let stable = TrailColumn.LineThermal(buoyancy: b, frequency: n)
        let final = 2.6 * cbrt(f / (u * n * n))
        XCTAssertEqual(stable.rise(age: Double.pi / n), final, accuracy: 0.02 * final)
        XCTAssertEqual(stable.rise(age: 3 * Double.pi / n), stable.rise(age: Double.pi / n), "held at its peak")
        // The equations, stepped.
        let beta2 = TrailColumn.LineThermal.entrainment * TrailColumn.LineThermal.entrainment
        var p = 0.0, buoy = b, t = 0.0
        let end = 0.9 * Double.pi / n, steps = 100_000, dt = end / Double(steps)
        for _ in 0..<steps {
            // Midpoint.
            let pm = p + 0.5 * dt * buoy, bm = buoy - 0.5 * dt * n * n * p
            p += dt * bm
            buoy -= dt * n * n * pm
            t += dt
        }
        // π β² z³ / 3 = ∫ p dt = (B / N²)(1 − cos N t), here the stepped p's integral.
        let z = cbrt(3 * (b - buoy) / (n * n) / (Double.pi * beta2))
        XCTAssertEqual(stable.rise(age: t), z, accuracy: 1e-4 * z)
        XCTAssertEqual(stable.speed(age: t), p / (Double.pi * beta2 * z * z), accuracy: 1e-4 * stable.speed(age: t))
    }

    /// Konopka's covariance against its equations, dΣ/dt = A Σ + Σ Aᵀ + 2D,
    /// stepped 1,000 times (fourth-order Runge-Kutta), to 1e-6 relative,
    /// for a sheared, tilted start over ten minutes.
    func testKonopkaAgainstSmallSteps() {
        let start = TrailColumn.Spread(yy: 400, yz: 120, zz: 250)
        let s = 0.004, dh = 15.0, dv = 0.15, ds = 0.4, t = 600.0
        let closed = start.sheared(after: t, shear: s, horizontal: dh, vertical: dv, cross: ds)
        func rate(_ x: TrailColumn.Spread) -> TrailColumn.Spread {
            TrailColumn.Spread(yy: 2 * s * x.yz + 2 * dh, yz: s * x.zz + 2 * ds, zz: 2 * dv)
        }
        func add(_ a: TrailColumn.Spread, _ b: TrailColumn.Spread, _ h: Double) -> TrailColumn.Spread {
            TrailColumn.Spread(yy: a.yy + h * b.yy, yz: a.yz + h * b.yz, zz: a.zz + h * b.zz)
        }
        var x = start
        let h = t / 1_000
        for _ in 0..<1_000 {
            let k1 = rate(x), k2 = rate(add(x, k1, h / 2)), k3 = rate(add(x, k2, h / 2)), k4 = rate(add(x, k3, h))
            x = TrailColumn.Spread(yy: x.yy + h / 6 * (k1.yy + 2 * k2.yy + 2 * k3.yy + k4.yy),
                                   yz: x.yz + h / 6 * (k1.yz + 2 * k2.yz + 2 * k3.yz + k4.yz),
                                   zz: x.zz + h / 6 * (k1.zz + 2 * k2.zz + 2 * k3.zz + k4.zz))
        }
        XCTAssertEqual(closed.yy, x.yy, accuracy: 1e-6 * x.yy)
        XCTAssertEqual(closed.yz, x.yz, accuracy: 1e-6 * abs(x.yz))
        XCTAssertEqual(closed.zz, x.zz, accuracy: 1e-6 * x.zz)
        // A round start in no shear grows by 2 D t each way.
        let round = TrailColumn.Spread(sigma: 20).sheared(after: 100, shear: 0, horizontal: 5, vertical: 5)
        XCTAssertEqual(round.principal.major, (400.0 + 1_000).squareRoot(), accuracy: 1e-9)
    }

    /// Troen and Mahrt's profile: zero at the ground and at z_i, its
    /// largest κ w* z_i (4/27) at z_i/3.
    func testMixedLayerDiffusivity() {
        let zi = 1_200.0, w = 1.8
        XCTAssertEqual(TrailColumn.mixedLayerDiffusivity(height: 0, top: zi, convective: w), 0)
        XCTAssertEqual(TrailColumn.mixedLayerDiffusivity(height: zi, top: zi, convective: w), 0)
        XCTAssertEqual(TrailColumn.mixedLayerDiffusivity(height: zi / 3, top: zi, convective: w), 0.4 * w * zi * 4 / 27,
                       accuracy: 1e-9)
        XCTAssertEqual(TrailColumn.mixedLayerDiffusivity(height: 2 * zi, top: zi, convective: w), 0)
    }

    /// Schumann's (2012) plume above the mixed layer against his equations
    /// stepped 1,000 times, D_H following the plume's depth (D² = 8 σzz) as
    /// it grows: to 1e-6 over twenty minutes.
    func testSchumannAgainstSmallSteps() {
        let start = TrailColumn.Spread(yy: 900, yz: -50, zz: 300)
        let s = 0.006, st = 0.008, n = 0.012, w = 0.1, t = 1_200.0
        let closed = start.schumann(after: t, normalShear: s, totalShear: st, frequency: n, turbulence: w)
        let dv = 0.2 * w * w / n
        func rate(_ x: TrailColumn.Spread) -> TrailColumn.Spread {
            let dh = 0.1 * 8 * x.zz * st
            return TrailColumn.Spread(yy: 2 * s * x.yz + 2 * dh, yz: s * x.zz, zz: 2 * dv)
        }
        func add(_ a: TrailColumn.Spread, _ b: TrailColumn.Spread, _ h: Double) -> TrailColumn.Spread {
            TrailColumn.Spread(yy: a.yy + h * b.yy, yz: a.yz + h * b.yz, zz: a.zz + h * b.zz)
        }
        var x = start
        let h = t / 1_000
        for _ in 0..<1_000 {
            let k1 = rate(x), k2 = rate(add(x, k1, h / 2)), k3 = rate(add(x, k2, h / 2)), k4 = rate(add(x, k3, h))
            x = TrailColumn.Spread(yy: x.yy + h / 6 * (k1.yy + 2 * k2.yy + 2 * k3.yy + k4.yy),
                                   yz: x.yz + h / 6 * (k1.yz + 2 * k2.yz + 2 * k3.yz + k4.yz),
                                   zz: x.zz + h / 6 * (k1.zz + 2 * k2.zz + 2 * k3.zz + k4.zz))
        }
        XCTAssertEqual(closed.yy, x.yy, accuracy: 1e-6 * x.yy)
        XCTAssertEqual(closed.yz, x.yz, accuracy: 1e-6 * abs(x.yz))
        XCTAssertEqual(closed.zz, x.zz, accuracy: 1e-6 * x.zz)
        // Schumann's typical values (his §2.10): N 0.01-0.03 1/s give D_V
        // 0.07-0.2 m²/s; D_H 1-10 m²/s for S 1e-3-1e-2 1/s at D 100 m.
        XCTAssertEqual(0.2 * 0.01 / 0.01, 0.2, accuracy: 1e-12)
        let d2 = 100.0 * 100.0
        XCTAssertEqual(0.1 * d2 * 0.001, 1, accuracy: 1e-12)
        XCTAssertEqual(0.1 * d2 * 0.01, 10, accuracy: 1e-12)
    }

    /// A node like AS-506's at T+60 s (P2's column: depth 1.24, cross-section
    /// 74 m, albedo 0.58; the jet 15 m in half-width, 47 m/s over a 265 m/s
    /// airspeed; 13 t/s of exhaust at 11.7 MJ/kg less a quarter radiated),
    /// in air at 7 km, above the mixed layer.
    func node(laidAt t: Double = 0, position: Vec3 = .zero, tangent: Vec3 = Vec3(0.6, 0, 0.8), excess: Double = 47,
              heat: Double = 49.8 * 11.7e6 * 0.75, height: Double = 7_000, shear: Vec3 = .zero) -> TrailColumn.Node {
        let column = PlumeAirflow.Column(depth: 1.24, crossSection: 74, sootCrossSection: 30, scatteringCrossSection: 42.9,
                                         asymmetry: 0.35, lineDensity: 49.8)
        let air = TrailColumn.Air(height: height, mixedLayerTop: 1_000, convective: 1.5, frequency: 0.011, normalShear: 0.004,
                                  totalShear: shear == .zero ? 0.006 : shear.length, density: 0.59, temperature: 242,
                                  shear: shear)
        return TrailColumn.Node(laid: Epoch(tdbSecondsPastJ2000: t), position: position, tangent: tangent,
                                up: .unitZ, wind: Vec3(0, 12, 0), spacing: 25, column: column,
                                coflow: TrailColumn.Coflow(halfWidth: 15, excess: excess, stream: 265),
                                heat: heat, air: air, window: 2 * 42)
    }

    /// The section under the wind's shear (`Node.section`) against its
    /// equations stepped: dΣ/dτ = G Σ + Σ Gᵀ + Q(τ), G = s ⊗ up, Q = 2D +
    /// W′ I (W′ by differences), from σ0² (I − t ⊗ t), in 30,000 fourth-order
    /// Runge-Kutta steps, within 2e-4 of Σ's largest element at 60 and 300
    /// s: a line climbing at 53° with the shear (8e-3 1/s) along its
    /// heading, against it and across it, above the mixed layer
    /// (Schumann's D_V, and D_H on the section's depth) and in it (Troen and
    /// Mahrt's K). The shear along the heading turns the line (F t) and the
    /// drawn node is the section across the turned line, its σ along the
    /// line's spacing there.
    func testSectionFollowsTheShear() {
        let cases: [(String, Vec3, Double)] = [("along", Vec3(0.008, 0, 0), 7_000), ("against", Vec3(-0.008, 0, 0), 7_000),
                                               ("across", Vec3(0, 0.008, 0), 7_000),
                                               ("along, in the mixed layer", Vec3(0.008, 0, 0), 500)]
        for (label, shear, height) in cases {
            let n = node(height: height, shear: shear)
            let u = n.up, t = n.tangent, th = n.thermal, s0 = n.laidWidth, c = 1 - pow(u.dot(t), 2)
            let g = TrailColumn.outer(shear, u), uu = TrailColumn.outer(u, u), horizontal = Mat3.identity + uu * -1
            func w(_ tau: Double) -> Double { n.growth(age: tau, jet: n.coflow.state(age: tau), thermal: th) }
            func q(_ tau: Double) -> Mat3 {
                let h = 1e-5 * (1 + tau), lo = max(tau - h, 0)
                let rate = (w(tau + h) - w(lo)) / (tau + h - lo)
                if height >= n.air.mixedLayerTop {
                    let dv = TrailColumn.verticalDiffusivity(frequency: n.air.frequency)
                    let dh = 0.8 * n.air.totalShear * (c * s0 * s0 + 2 * dv * tau + c * w(tau))
                    return horizontal * (2 * dh) + uu * (2 * dv) + Mat3.identity * rate
                }
                let k = TrailColumn.mixedLayerDiffusivity(height: height, top: n.air.mixedLayerTop, convective: n.air.convective)
                return Mat3.identity * (2 * k + rate)
            }
            func rate(_ x: Mat3, _ tau: Double) -> Mat3 { g * x + x * g.transposed + q(tau) }
            var x = (Mat3.identity + TrailColumn.outer(t, t) * -1) * (s0 * s0), tau = 0.0
            let steps = 30_000, end = 300.0, dt = end / Double(steps)
            for k in 1...steps {
                let k1 = rate(x, tau), k2 = rate(x + k1 * (0.5 * dt), tau + 0.5 * dt)
                let k3 = rate(x + k2 * (0.5 * dt), tau + 0.5 * dt), k4 = rate(x + k3 * dt, tau + dt)
                x = x + (k1 + k2 * 2 + k3 * 2 + k4) * (dt / 6)
                tau += dt
                guard k == steps / 5 || k == steps else { continue }
                let closed = n.section(age: tau).covariance
                let rows = [(closed.r0, x.r0), (closed.r1, x.r1), (closed.r2, x.r2)]
                let scale = rows.map { max(abs($0.1.x), abs($0.1.y), abs($0.1.z)) }.max()!
                let error = rows.map { ($0.0 - $0.1).length }.max()!
                XCTAssertLessThan(error, 2e-4 * scale, "\(label), \(tau) s")
            }
            let sec = n.section(age: 300), m = n.medium(age: 300)
            XCTAssertEqual(m.axisU.dot(sec.direction), 1, accuracy: 1e-12)
            XCTAssertEqual(m.sigma.y, sec.majorSigma, accuracy: 1e-9 * sec.majorSigma)
            XCTAssertEqual(m.sigma.z, sec.minorSigma, accuracy: 1e-9 * sec.minorSigma)
            print(String(format: "TrailColumnTests: shear %@: at 300 s the section %.0f × %.0f m (unsheared %.0f × %.0f m), the line %.1f m long turned %.1f° from the tangent",
                         label, sec.majorSigma, sec.minorSigma, node(height: height).section(age: 300).majorSigma,
                         node(height: height).section(age: 300).minorSigma, sec.spacing,
                         acos(min(sec.direction.dot(t), 1)) * 180 / .pi))
        }
    }

    /// The own growth's moments J0 and J1 from the node's table (`Moments`,
    /// cubic Hermite between ages 1.3 apart) are the quadratures' over the
    /// pieces between W's kinks within 1e-4 of them (or of σ0² a and σ0² a²,
    /// where they are small: in the window), from the window to its
    /// retirement, in stable air (about the thermal's peak) and in the
    /// mixed layer.
    func testMomentsTableIsTheQuadratures() {
        for height in [7_000.0, 500] {
            let n = node(height: height, shear: Vec3(0.004, 0.006, 0)), th = n.thermal
            for a in [0.5 * n.fadeIn, n.fadeIn, 1, 7.3, 60, Double.pi / th.frequency - 1, Double.pi / th.frequency + 3, 299, 600] {
                let table = n.growthMoments(age: a, thermal: th), direct = n.integratedMoments(age: a, thermal: th)
                let v0 = n.laidWidth * n.laidWidth
                XCTAssertEqual(table.0, direct.0, accuracy: 1e-4 * max(abs(direct.0), v0 * a), "J0 at \(a) s, \(height) m")
                XCTAssertEqual(table.1, direct.1, accuracy: 1e-4 * max(abs(direct.1), v0 * a * a), "J1 at \(a) s, \(height) m")
            }
        }
    }

    /// A level line with no growth of its own (no heat, the jet at the
    /// air's speed) has Schumann's covariance from σ0 with the shear across
    /// it (to 1e-9), whatever the shear along it (Konopka's 2-D form is the
    /// level line's case); and a node's line runs to its next one's centre
    /// (laid a lattice step later, V Δt on through the air and carried by
    /// the wind at its own height) within 2e-3 of its length.
    func testLevelLineIsKonopkasAndTheLineIsTheChains() {
        for shear in [Vec3(0, 0.006, 0), Vec3(0.004, -0.006, 0)] {
            let n = node(tangent: .unitX, excess: 0, heat: 0, shear: shear)
            let across = n.tangent.cross(n.up).normalized
            for a in [30.0, 300] {
                let want = TrailColumn.Spread(sigma: n.laidWidth).schumann(after: a, normalShear: shear.dot(across),
                                                                           totalShear: shear.length, frequency: n.air.frequency)
                let got = n.spread(age: a)
                XCTAssertEqual(got.yy, want.yy, accuracy: 1e-9 * want.yy, "\(shear), \(a) s")
                XCTAssertEqual(got.yz, want.yz, accuracy: 1e-9 * want.yy, "\(shear), \(a) s")
                XCTAssertEqual(got.zz, want.zz, accuracy: 1e-9 * want.zz, "\(shear), \(a) s")
            }
        }
        for shear in [Vec3(-0.008, 0.003, 0), Vec3(0.008, 0, 0)] {
            let a = node(shear: shear)
            let dt = a.spacing / (a.coflow.stream + a.coflow.state(age: 0).excess)
            var b = node(laidAt: dt, position: a.position + a.tangent * (a.coflow.stream * dt) + a.wind * dt, shear: shear)
            b.wind = a.wind + shear * (b.position - a.position).dot(a.up)
            for age in [5.0, 60, 300] {
                let chord = b.centre(age: age - dt) - a.centre(age: age), line = a.section(age: age).line
                XCTAssertEqual((chord - line).length, 0, accuracy: 2e-3 * line.length, "\(shear), \(age) s")
            }
        }
    }

    /// The line thermal from its virtual origin (a column already R0 = 2σ0
    /// in radius, z0 = R0/β): against its equations stepped with the
    /// radius β (z + z0), d(π β² (z + z0)² ż)/dt = B, dB/dt = −N² π β² (z +
    /// z0)² ż, within 1e-4; it starts at rest (no point source's infinite
    /// speed), and far up it rises as the point source does less z0.
    func testLineThermalRisesFromItsVirtualOrigin() {
        let b = 2_000.0, n = 0.012, z0 = 2 * 24 / TrailColumn.LineThermal.entrainment
        let th = TrailColumn.LineThermal(buoyancy: b, frequency: n, origin: z0)
        let point = TrailColumn.LineThermal(buoyancy: b, frequency: n)
        let beta2 = TrailColumn.LineThermal.entrainment * TrailColumn.LineThermal.entrainment
        XCTAssertEqual(th.rise(age: 0), 0, accuracy: 1e-9)
        XCTAssertEqual(th.speed(age: 1e-6), 0, accuracy: 1e-6)
        // The equations, stepped (midpoint): p = π β² (z + z0)² ż.
        var p = 0.0, buoy = b, z = 0.0, t = 0.0
        let end = 0.9 * Double.pi / n, steps = 200_000, dt = end / Double(steps)
        for _ in 0..<steps {
            let pm = p + 0.5 * dt * buoy, bm = buoy - 0.5 * dt * n * n * p
            let zm = z + 0.5 * dt * p / (Double.pi * beta2 * (z + z0) * (z + z0))
            z += dt * pm / (Double.pi * beta2 * (zm + z0) * (zm + z0))
            p += dt * bm
            buoy -= dt * n * n * pm
            t += dt
        }
        XCTAssertEqual(th.rise(age: t), z, accuracy: 1e-4 * z)
        XCTAssertEqual(th.speed(age: t), p / (Double.pi * beta2 * (z + z0) * (z + z0)), accuracy: 1e-4 * th.speed(age: t))
        let far = TrailColumn.LineThermal(buoyancy: 1e6, frequency: 0, origin: z0)
        let farPoint = TrailColumn.LineThermal(buoyancy: 1e6, frequency: 0)
        XCTAssertEqual(far.rise(age: 600), farPoint.rise(age: 600) - z0, accuracy: 0.01 * farPoint.rise(age: 600))
        XCTAssertLessThan(th.rise(age: 5), point.rise(age: 5), "slower at first than a point source")
    }

    /// The trail's heat per kilogram (`TrailChain.exhaustHeat`): the pad's
    /// at rest, less V (v_e − V/2) laid at airspeed V, v_e the F-1's exit
    /// velocity as P2's jet has it (`PlumeModel`'s: M_e √(γ R T_e / M) at
    /// CEA's exit state, 3,016 m/s). That is the ideal nozzle's: the F-1's
    /// vacuum effective velocity, 2,981 m/s (I_sp 304 s), holds the exit
    /// pressure's thrust too, so its real exit velocity is some 9 % lower,
    /// which would move the heat at max-Q (V 500 m/s) by under 2 %.
    func testTrailHeatLessTheWorkOnTheVehicle() {
        let ve = TrailChain.exitVelocity, pad = GroundCloud.exhaustHeat(ambient: 260)
        let spec = ApolloExhaust.f1.spec, g = spec.exitGamma
        let mach = NozzleFlow.supersonicMach(areaRatio: spec.areaRatio, gamma: g)
        XCTAssertEqual(ve, mach * (g * 8.314462618 * spec.exitTemperature / spec.molarMass).squareRoot(), accuracy: 0.01 * ve)
        XCTAssertEqual(ve, 2_981, accuracy: 0.03 * 2_981)
        XCTAssertEqual(TrailChain.exhaustHeat(ambient: 260, airspeed: 0), pad, accuracy: 1e-9 * pad)
        XCTAssertEqual(TrailChain.exhaustHeat(ambient: 260, airspeed: 500), pad - 500 * (ve - 250), accuracy: 1e-9 * pad)
        print(String(format: "TrailColumnTests: F-1 exit velocity %.0f m/s; heat %.2f MJ/kg at rest, %.2f at 500 m/s, %.2f at 2 km/s",
                     ve, pad / 1e6, TrailChain.exhaustHeat(ambient: 260, airspeed: 500) / 1e6,
                     TrailChain.exhaustHeat(ambient: 260, airspeed: 2_000) / 1e6))
    }

    /// A line of nodes carries P2's column on, each its local spacing from
    /// the next (`carried`): just laid (a twentieth of the way through its
    /// fade, divided by the fade), its depth side-on within 1 % of the
    /// column's and its extinction per metre the column's; by the fade's
    /// end, a quarter of a second on, the jet's coflow growth (its excess
    /// still 18 % of the airspeed) and the thermal have widened it some 7 %,
    /// and it is as deep as that width gives; while it crosses the window a
    /// node carries the column over its local spacing (as the jet closes the
    /// nodes up), then its extinction is conserved as it spreads; it fades
    /// in linearly.
    func testNodesCarryTheColumn() {
        let n0 = node()
        func line(age: Double) -> [GaussianMedium] {
            let spacing = n0.section(age: age).spacing
            return (-20...20).map { k -> GaussianMedium in
                var n = node()
                n.position = n0.tangent * (spacing * Double(k))
                return n.medium(age: age)
            }
        }
        // Side-on through the middle node's centre (risen and drifted with
        // the rest), across the line (horizontal), over its fade.
        let across = n0.tangent.cross(n0.up).normalized
        func depth(age: Double) -> Double {
            let l = line(age: age), middle = l[20].centre
            return l.reduce(0.0) { $0 + $1.ray(origin: middle - across * 2_000, direction: across).total } / n0.fade(age: age)
        }
        XCTAssertEqual(depth(age: 0.05 * n0.fadeIn), 1.24, accuracy: 0.01 * 1.24)
        // Once faded in, the column's 74 m² a metre over its grown width
        // (horizontal, side-on), about 7 % less deep.
        let grown = 74 / ((2 * Double.pi).squareRoot() * n0.spread(age: n0.fadeIn).yy.squareRoot())
        XCTAssertEqual(depth(age: n0.fadeIn), grown, accuracy: 0.01 * grown)
        XCTAssertLessThan(grown, 0.95 * 1.24)
        let held = 74 * n0.crossedSpacing
        XCTAssertLessThan(n0.crossedSpacing, 25, "closed up as it crossed")
        XCTAssertEqual(line(age: n0.fadeIn)[20].extinctionCrossSection, held, accuracy: 1e-9 * held)
        for a in [0.0, 0.5 * n0.fadeIn] {
            let want = 74 * n0.section(age: a).spacing * n0.fade(age: a)
            XCTAssertEqual(n0.medium(age: a).extinctionCrossSection, want, accuracy: 1e-6 * 74 * 25, "\(a) s, in the window")
        }
        for a in [n0.fadeIn, 60, 600] {
            XCTAssertEqual(n0.medium(age: a).extinctionCrossSection, held * n0.fade(age: a), accuracy: 1e-6 * held,
                           "conserved at \(a) s")
            XCTAssertEqual(n0.extinction(age: a), held, accuracy: 1e-9 * held)
        }
        XCTAssertEqual(n0.fade(age: n0.fadeIn), 1, accuracy: 1e-9)
        XCTAssertLessThan(n0.fadeIn, 84 / 265.0, "the jet's drift carries it across sooner")
        XCTAssertEqual(n0.fade(age: 0.1), n0.travelled(age: 0.1) / 84, accuracy: 1e-12)
    }

    /// Over minutes a node spreads (the coflow first, then the thermal and
    /// the sheared turbulence), rises with its heat and drifts on the wind;
    /// its line stays smooth: nodes 0.6 of their spacing wide along it.
    func testNodesGrowRiseAndDrift() {
        let n = node()
        var previous = 0.0
        for a in [0.0, 1, 10, 60, 300] {
            let p = n.spread(age: a).principal
            XCTAssertGreaterThanOrEqual(p.major, previous)
            previous = p.major
        }
        let late = n.medium(age: 300)
        XCTAssertGreaterThan(late.sigma.y, 3 * n.startWidth)
        XCTAssertGreaterThan(n.thermal.rise(age: 300), 50)
        XCTAssertEqual((n.centre(age: 300) - n.centre(age: 0)).dot(Vec3(0, 1, 0)), 12 * 300, accuracy: 1e-6)
        XCTAssertEqual(n.medium(age: 0).sigma.x, 0.6 * 25, accuracy: 1e-9, "σ along 0.6 of the joint's spacing laid")
        XCTAssertLessThan(n.medium(age: 300).sigma.x, 0.6 * 25 * 0.9, "closed up as the jet slows to the air")
    }
}
