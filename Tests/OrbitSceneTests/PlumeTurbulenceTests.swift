import XCTest
import OrbitCore
@testable import OrbitScene

/// The plumes' turbulence (`PlumeTurbulence`), procedural and never
/// repeating: eddies growing with the jet's mixing layer (the Langley
/// curve, Brown and Roshko), carried at the local mean speed, decaying over
/// their turnover time, averaged over the shutter; deterministic in the
/// turbulence clock and the cluster's seed, and never matching itself after
/// any period (M1.6's first noise's loop, the tile's, the bands').
final class PlumeTurbulenceTests: XCTestCase {
    let us76 = USStandardAtmosphere1976()

    func member(_ engine: ApolloExhaust.Engine, altitude: Double? = nil, flow: Double = 1,
                stream: Double = 0) -> PlumeMember {
        let a = altitude.map { us76.state(altitude: $0) } ?? .vacuum
        let s = PlumeModel.state(engine.spec, flowFraction: flow, ambient: a, streamAlong: stream)
        var m = PlumeLook.member(engine.spec, state: s, exit: Vec3(0, 0, 0), axis: Vec3(1, 0, 0),
                                 exitRadius: engine.spec.exitRadius, ambient: a, streamAlong: stream)
        m.relativeWind = Vec3(stream, 0, 0)
        return m
    }

    func value(_ m: PlumeMember, _ p: Vec3, _ t: Double, seed: UInt32 = 7) -> Double {
        PlumeTurbulence.value([m], at: p, bands: PlumeTurbulence.bands(time: t), seed: seed,
                              noise: PlumeTurbulence.continuousNoise)
    }

    /// Points spread through the F-1's plume at the pad from 60 to 160 m
    /// (its far field: eddies 5-12 m, turnover 0.03-0.2 s), on and off the
    /// axis, at least a few eddies apart.
    func farField(_ m: PlumeMember, count: Int = 48) -> [Vec3] {
        (0..<count).map { i in
            let x = 60 + 100 * Double(i) / Double(count - 1)
            let r = 0.6 * m.radius(atX: x) * Double(i % 3) / 2
            let a = 2.4 * Double(i)
            return Vec3(x, r * cos(a), r * sin(a))
        }
    }

    /// Where the mean flow carries a parcel at x, r over dt (fine steps).
    func carried(_ m: PlumeMember, x: Double, r: Double, dt: Double) -> Double {
        let g = PlumeTurbulence.profile(m, atX: x, r: r)
        var y = x
        for _ in 0..<400 { y += dt / 400 * (m.coflow + PlumeTurbulence.excessSpeed(m, atX: y) * g) }
        return y
    }

    /// The ensemble correlation of n(p, t) and n(p', t') over pairs.
    func correlation(_ pairs: [(Double, Double)]) -> Double {
        var ab = 0.0, aa = 0.0, bb = 0.0
        for (a, b) in pairs {
            ab += a * b
            aa += a * a
            bb += b * b
        }
        return ab / max((aa * bb).squareRoot(), 1e-30)
    }

    // MARK: The mixing layer

    /// The eddies grow with the compressible mixing layer: Brown and
    /// Roshko's incompressible 0.181 in Brown's velocity and density ratio
    /// form, times Dimotakis's fit to the Langley curve (1 incompressible,
    /// 0.58 at Mc 0.5, 0.24 at Mc 1, 0.2 beyond).
    func testEddiesGrowWithTheMixingLayer() {
        XCTAssertEqual(PlumeTurbulence.compressibility(convectiveMach: 0), 1, accuracy: 1e-12)
        XCTAssertEqual(PlumeTurbulence.compressibility(convectiveMach: 0.5), 0.578, accuracy: 0.001)
        XCTAssertEqual(PlumeTurbulence.compressibility(convectiveMach: 1), 0.240, accuracy: 0.001)
        XCTAssertEqual(PlumeTurbulence.compressibility(convectiveMach: 3), 0.2, accuracy: 0.001)
        XCTAssertEqual(PlumeTurbulence.shearGrowth(velocityRatio: 0, densityRatio: 1, convectiveMach: 0), 0.181,
                       accuracy: 1e-12)
        // A coflow at half the jet's speed: (1 - r)/(1 + r) = 1/3.
        XCTAssertEqual(PlumeTurbulence.shearGrowth(velocityRatio: 0.5, densityRatio: 1, convectiveMach: 0), 0.181 / 3,
                       accuracy: 1e-12)
        // A light jet into dense air grows faster: (1 + √4)/2 = 1.5.
        XCTAssertEqual(PlumeTurbulence.shearGrowth(velocityRatio: 0, densityRatio: 4, convectiveMach: 0), 0.2715,
                       accuracy: 1e-12)

        // The F-1 at the pad: born at a quarter of its exit radius, growing
        // to the far field's size (about half the jet's radius) downstream.
        let m = member(ApolloExhaust.f1, altitude: 0)
        XCTAssertEqual(m.eddySize, 0.25 * m.exitRadius, accuracy: 1e-12)
        XCTAssertGreaterThan(m.eddyGrowth, 0.03)
        XCTAssertLessThan(m.eddyGrowth, 0.12)
        for x in [100.0, 150] {
            let ratio = PlumeTurbulence.eddySize(m, atX: x) / m.radius(atX: x)
            XCTAssertGreaterThan(ratio, 0.3, "x \(x)")
            XCTAssertLessThan(ratio, 1, "x \(x)")
        }
        // A coflow slows the layer's growth (the airspeed at max-Q).
        let still = member(ApolloExhaust.f1, altitude: 13_000), flying = member(ApolloExhaust.f1, altitude: 13_000,
                                                                                 stream: 480)
        XCTAssertLessThan(flying.eddyGrowth, still.eddyGrowth)
        // In vacuum, half the free expansion's cone.
        let j2 = member(ApolloExhaust.j2)
        let half = j2.simonsAngle(fraction: 0.5)
        XCTAssertEqual(j2.eddyGrowth, 0.5 * tan(half), accuracy: 1e-9)
    }

    /// The mean speed: the jet's on the axis through the potential core,
    /// falling as 1/x beyond it to the stream's, slower towards the edge
    /// (half at r = R/2 beyond the core); uniform in a free expansion.
    func testMeanSpeed() {
        let m = member(ApolloExhaust.f1, altitude: 0)
        let core = m.coreLength
        XCTAssertEqual(PlumeTurbulence.meanSpeed(m, atX: 0.5 * core, r: 0), m.exhaustSpeed, accuracy: 1e-9)
        XCTAssertEqual(PlumeTurbulence.meanSpeed(m, atX: 4 * core, r: 0), m.exhaustSpeed / 4, accuracy: 1e-6)
        let x = 4 * core, big = m.radius(atX: x)
        XCTAssertEqual(PlumeTurbulence.meanSpeed(m, atX: x, r: 0.5 * big) / PlumeTurbulence.meanSpeed(m, atX: x, r: 0),
                       0.5, accuracy: 1e-6)
        let flying = member(ApolloExhaust.f1, altitude: 13_000, stream: 480)
        XCTAssertEqual(PlumeTurbulence.meanSpeed(flying, atX: 1e5, r: 0), 480, accuracy: 15)
        let j2 = member(ApolloExhaust.j2)
        XCTAssertEqual(PlumeTurbulence.meanSpeed(j2, atX: 50, r: 0), PlumeTurbulence.meanSpeed(j2, atX: 50, r: 10),
                       accuracy: 1e-6)
    }

    // MARK: The field in time

    /// Deterministic in the clock and the seed; another seed, another
    /// field. At the clock's start every band's first layer is newborn
    /// (weight 0) and its second at full weight.
    func testDeterministicAndSeeded() {
        let m = member(ApolloExhaust.f1, altitude: 0)
        let p = Vec3(90, 3, -2)
        XCTAssertEqual(value(m, p, 12.345), value(m, p, 12.345))
        let pts = farField(m)
        let a = pts.map { value(m, $0, 3, seed: 1) }, b = pts.map { value(m, $0, 3, seed: 2) }
        XCTAssertLessThan(abs(correlation(Array(zip(a, b)))), 0.35)
        for band in PlumeTurbulence.bands(time: 0) {
            XCTAssertEqual(band.phase.0, 0)
            XCTAssertEqual(band.phase.1, 0.5)
        }
    }

    /// Carried at the local mean speed: the pattern a moment later matches
    /// itself best shifted downstream as far as the mean flow carries it,
    /// on the axis and, slower, half-way out, where a parcel keeps its
    /// share of the spreading jet's radius (over independent seeds, the
    /// peak refined by a parabola).
    func testCarriedAtTheLocalMeanSpeed() {
        let m = member(ApolloExhaust.f1, altitude: 0)
        let x0 = 110.0
        var shifts: [Double] = []
        for rFraction in [0.0, 0.5] {
            let r = rFraction * m.radius(atX: x0)
            func at(_ x: Double) -> Vec3 { Vec3(x, rFraction * m.radius(atX: x), 0) }
            let dt = 0.04 * PlumeTurbulence.turnover(m, atX: x0)
            let expected = carried(m, x: x0, r: r, dt: dt) - x0
            // 24 seeds: with 8 the peak's estimate spreads by ±20 % half-way out.
            let seeds = (1...24).map { UInt32($0) }
            let line = (0..<100).map { x0 - 10 + 0.2 * Double($0) }
            let before = seeds.map { seed in line.map { value(m, at($0), 40, seed: seed) } }
            let step = 0.1
            let rhos = (0...40).map { k -> Double in
                var pairs: [(Double, Double)] = []
                for (i, seed) in seeds.enumerated() {
                    for (j, x) in line.enumerated() {
                        pairs.append((before[i][j], value(m, at(x + step * Double(k)), 40 + dt, seed: seed)))
                    }
                }
                return correlation(pairs)
            }
            let k = rhos.indices.max { rhos[$0] < rhos[$1] }!
            var shift = step * Double(k)
            if k > 0 && k < rhos.count - 1 {
                let a = rhos[k - 1], b = rhos[k], c = rhos[k + 1]
                shift += step * 0.5 * (a - c) / (a - 2 * b + c)
            }
            print(String(format: "PlumeTurbulenceTests: r %.1f R at x %.0f m: carried %.2f m in %.4f s (the flow's %.2f m), "
                         + "correlation %.2f", rFraction, x0, shift, dt, expected, rhos[k]))
            XCTAssertEqual(shift, expected, accuracy: 0.15 * expected + 0.1, "r \(rFraction) R")
            XCTAssertGreaterThan(rhos[k], 0.6)
            shifts.append(shift)
        }
        XCTAssertLessThan(shifts[1], 0.75 * shifts[0], "the edge slower than the axis")
    }

    /// A ballooned plume's pattern moves where the flow would carry it past
    /// the carry's limit (`PlumeTurbulence.carryLimit`, half-way back to
    /// the exit by a layer's death): the S-IC's F-1 at 65 km, 80 m out,
    /// carried downstream between two moments late in its bands' lives, at
    /// least 0.4 of the limit's pace (half the distance a life, each band's
    /// weighed as the blend weighs it; 0.57 measured, the cross-fade's
    /// changing weights pulling the correlation's peak back) and far slower
    /// than the exhaust's flow. A limit fixed at half the distance held
    /// such layers still once they reached it, here from a fifth of their
    /// lives (0.13 of the pace measured).
    func testBallooningPatternMovesAtTheLimit() {
        let m = member(ApolloExhaust.f1, altitude: 65_000)
        XCTAssertGreaterThan(m.vacuumBlend, 0.95, "ballooned")
        let x0 = 80.0
        let f = PlumeTurbulence.flow(m, at: Vec3(x0, 0, 0))
        let j = Int(f.band), beta = f.band - Double(j)
        let life = PlumeTurbulence.life(band: j)
        // Past the limit: the flow would carry a layer further than
        // half-way back within a life.
        XCTAssertGreaterThan(x0 - f.carriedFrom(age: life), 0.5 * x0, "the limit holds here")
        let dt = 0.03 * life
        // The limit's pace by band, weighed as the blend weighs the bands.
        let w0 = 1 - PlumeTurbulence.blend(beta), pace = 0.5 * x0 * dt * (w0 / life + (1 - w0) / (2 * life))
        let seeds = (1...16).map { UInt32($0) }
        let line = (0..<120).map { x0 - 15 + 0.25 * Double($0) }
        let t0 = 40.0 + 0.6 * life
        let before = seeds.map { seed in line.map { value(m, Vec3($0, 0, 0), t0, seed: seed) } }
        let step = 0.1
        let rhos = (0...40).map { k -> Double in
            var pairs: [(Double, Double)] = []
            for (i, seed) in seeds.enumerated() {
                for (n, x) in line.enumerated() {
                    pairs.append((before[i][n], value(m, Vec3(x + step * Double(k), 0, 0), t0 + dt, seed: seed)))
                }
            }
            return correlation(pairs)
        }
        let k = rhos.indices.max { rhos[$0] < rhos[$1] }!
        var shift = step * Double(k)
        if k > 0 && k < rhos.count - 1 {
            let a = rhos[k - 1], b = rhos[k], c = rhos[k + 1]
            shift += step * 0.5 * (a - c) / (a - 2 * b + c)
        }
        let flowCarry = x0 - f.carriedFrom(age: dt)
        print(String(format: "PlumeTurbulenceTests: ballooned at %.0f m: moved %.2f m in %.4f s (the limit's %.2f m, "
                     + "the flow's %.1f m), correlation %.2f", x0, shift, dt, pace, flowCarry, rhos[k]))
        XCTAssertGreaterThan(rhos[k], 0.5)
        XCTAssertGreaterThan(shift, 0.4 * pace, "moves at the limit's pace")
        XCTAssertLessThan(shift, 0.3 * flowCarry, "far slower than the flow")
    }

    /// Decays as a jet's turbulence does: following the mean flow, its
    /// correlation's integral to its first zero, the Lagrangian integral
    /// time, is the cross-fade's of the point's two bands as the blend
    /// weighs them, within 35 % at each of three points on the axis (the
    /// blend's normalisation couples the bands, and the parcel moves to
    /// longer lives as it goes); and a layer lives so that this is
    /// Viggiano et al.'s (2021) L/u' there, L the noise's integral length,
    /// where its turnover falls on a band (the bands' lives are octaves).
    /// Two Lagrangian times on it has forgotten itself.
    func testDecaysAsAJetsTurbulence() {
        let m = member(ApolloExhaust.f1, altitude: 0)
        for x in [70.0, 110, 150] {
            let xi = x / m.coreLength
            XCTAssertEqual(PlumeTurbulence.lifeOverTurnover(coreLengths: xi) * PlumeTurbulence.fadeIntegral,
                           PlumeTurbulence.lagrangianTime(coreLengths: xi) * PlumeTurbulence.integralLength,
                           accuracy: 1e-12)
            let tau = PlumeTurbulence.turnover(m, atX: x)
            let b = PlumeTurbulence.band(m, atX: x), j = Int(b), beta = PlumeTurbulence.blend(b - Double(j))
            let w0 = (1 - beta) * (1 - beta), w1 = beta * beta
            let life = (w0 * PlumeTurbulence.life(band: j) + w1 * PlumeTurbulence.life(band: j + 1)) / (w0 + w1)
            let expected = PlumeTurbulence.fadeIntegral * life / tau
            func lagrangian(_ turnovers: Double) -> Double {
                let dt = turnovers * tau
                let q = Vec3(carried(m, x: x, r: 0, dt: dt), 0, 0)
                return correlation((0..<200).map { k in
                    let t0 = 3 + 0.37 * Double(k)
                    return (value(m, Vec3(x, 0, 0), t0, seed: UInt32(k)), value(m, q, t0 + dt, seed: UInt32(k)))
                })
            }
            let lives = PlumeTurbulence.lifeOverTurnover(coreLengths: xi)
            let step = 0.02 * lives
            var integral = 0.0, previous = 1.0
            for k in 1..<100 {
                let rho = lagrangian(Double(k) * step)
                if rho <= 0 {
                    integral += 0.5 * previous * step * previous / max(previous - rho, 1e-9)
                    break
                }
                integral += 0.5 * (previous + rho) * step
                previous = rho
            }
            let later = lagrangian(2 * lives)
            print(String(format: "PlumeTurbulenceTests: x %.0f m (%.1f cores): Lagrangian integral time %.3f ℓ/u' "
                         + "(its bands' %.3f, %.2f L/u' %.3f), correlation %.2f at two lives", x, xi, integral,
                         expected, PlumeTurbulence.lagrangianTime(coreLengths: xi),
                         PlumeTurbulence.lagrangianTime(coreLengths: xi) * PlumeTurbulence.integralLength, later))
            XCTAssertEqual(integral, expected, accuracy: 0.35 * expected, "x \(x)")
            XCTAssertLessThan(abs(later), 0.2)
        }
    }

    /// The time scales from where the eddies are: through the potential
    /// core the shear layer's intensity (u'/ΔU 0.18, Bell and Mehta), rising
    /// to the self-similar centreline's 0.28 (Hussein et al.) by 20 D; the
    /// Lagrangian time over L/u' Viggiano et al.'s 1/(T_E/T_L), 0.6, 1.6,
    /// 1.5, 1.8 at 15, 25, 35, 45 D, held before and beyond. So the F-1's
    /// near field renews more slowly than the far field's constants would
    /// have it.
    func testTimeScalesDownTheJet() {
        XCTAssertEqual(PlumeTurbulence.intensity(coreLengths: 0), 0.18, accuracy: 1e-12)
        XCTAssertEqual(PlumeTurbulence.intensity(coreLengths: 1), 0.18, accuracy: 1e-12)
        XCTAssertEqual(PlumeTurbulence.intensity(coreLengths: 2.5), 0.23, accuracy: 1e-12)
        XCTAssertEqual(PlumeTurbulence.intensity(coreLengths: 4), 0.28, accuracy: 1e-12)
        XCTAssertEqual(PlumeTurbulence.intensity(coreLengths: 50), 0.28, accuracy: 1e-12)
        for (xi, ratio) in [(0.0, 0.6), (3, 0.6), (5, 1.6), (7, 1.5), (9, 1.8), (40, 1.8)] {
            XCTAssertEqual(PlumeTurbulence.lagrangianTime(coreLengths: xi), 1 / ratio, accuracy: 1e-12, "\(xi)")
        }
        XCTAssertEqual(PlumeTurbulence.lagrangianTime(coreLengths: 4), 0.5 * (1 / 0.6 + 1 / 1.6), accuracy: 1e-12)
        let m = member(ApolloExhaust.f1, altitude: 0)
        let x = 10.0, tau = PlumeTurbulence.turnover(m, atX: x)
        let farTau = PlumeTurbulence.eddySize(m, atX: x) / (0.28 * PlumeTurbulence.excessSpeed(m, atX: x))
        XCTAssertEqual(tau / farTau, 0.28 / 0.18, accuracy: 1e-9)
        let life = PlumeTurbulence.lifeOverTurnover(coreLengths: x / m.coreLength) * tau
        let farLife = (1 / 1.8) * PlumeTurbulence.integralLength / PlumeTurbulence.fadeIntegral * farTau
        XCTAssertEqual(life / farLife, 1.8 / 0.6 * 0.28 / 0.18, accuracy: 1e-9)
    }

    /// A stream the air no longer bounds the jet with does not carry its
    /// eddies: the J-2 at 170 km (free-molecular, Kn ≫ 1) flying through
    /// the rarefied air at 4.8 km/s, about its exhaust's speed, turns over
    /// as in vacuum; at 13 km the F-1's airspeed is its coflow.
    func testFreeMolecularStreamCarriesNothing() {
        let vacuum = member(ApolloExhaust.j2), high = member(ApolloExhaust.j2, altitude: 170_000, stream: 4_800)
        XCTAssertEqual(high.coflow, 0, accuracy: 1e-9)
        for x in [2.0, 20, 60] {
            XCTAssertEqual(PlumeTurbulence.turnover(high, atX: x), PlumeTurbulence.turnover(vacuum, atX: x),
                           accuracy: 1e-9 * PlumeTurbulence.turnover(vacuum, atX: x), "x \(x)")
            XCTAssertEqual(PlumeTurbulence.band(high, atX: x), PlumeTurbulence.band(vacuum, atX: x), accuracy: 1e-9)
            XCTAssertEqual(PlumeTurbulence.meanSpeed(high, atX: x, r: 1), PlumeTurbulence.meanSpeed(vacuum, atX: x, r: 1),
                           accuracy: 1e-6)
        }
        let flying = member(ApolloExhaust.f1, altitude: 13_000, stream: 480)
        XCTAssertEqual(flying.coflow, 480, accuracy: 1e-9)
    }

    /// One flow through a cluster: the S-IC's five F-1s at the pad (the
    /// centre and four on the diagonals, 182 in out), the noise's flow
    /// (its speed, its band) and the field continuous across where an
    /// outboard jet's reach ends over the centre one and across the merged
    /// far field's window. 1 cm steps; the flow's speed never jumps by 1 %
    /// of the exhaust's, the field by more than its smooth change.
    func testContinuousThroughTheCluster() {
        let one = member(ApolloExhaust.f1, altitude: 0)
        let d = 182 * 0.0254 / 2.squareRoot()
        let exits = [Vec3(0, 0, 0)] + [(1.0, 1.0), (-1, 1), (-1, -1), (1, -1)].map { Vec3(0, d * $0.0, d * $0.1) }
        let members = exits.enumerated().map { i, e -> PlumeMember in
            var m = one
            m.exit = e
            m.name = "S-IC engine \(i == 0 ? 5 : i)"
            return m
        }
        let c = PlumeClusters.cluster(members)
        let merged = c.merged
        XCTAssertNotNil(merged)
        XCTAssertGreaterThan(c.mergeX, 10)
        let bands = PlumeTurbulence.bands(time: 41.3)
        func walk(_ a: Vec3, _ b: Vec3, _ label: String) {
            let n = Int(((b - a).length / 0.01).rounded())
            var last: (PlumeTurbulence.Flow, Double)?
            var worst = (speed: 0.0, band: 0.0, value: 0.0), typical = 0.0
            for i in 0...n {
                let p = a + (b - a) * (Double(i) / Double(n))
                guard let f = PlumeTurbulence.flow(members, merged: merged, mergeX: c.mergeX, origin: c.origin,
                                                   axis: c.axis, at: p) else { continue }
                let v = PlumeTurbulence.value(frame: members[0], flow: f, at: p, bands: bands, seed: 5,
                                              noise: PlumeTurbulence.continuousNoise)
                if let l = last {
                    worst.speed = max(worst.speed, abs(f.speed - l.0.speed))
                    worst.band = max(worst.band, abs(f.band - l.0.band))
                    worst.value = max(worst.value, abs(v - l.1))
                    typical += abs(v - l.1)
                }
                last = (f, v)
            }
            typical /= Double(n)
            print(String(format: "PlumeTurbulenceTests: %@: the flow's speed jumps at most %.1f m/s, its band %.4f, "
                         + "the field %.4f (%.4f a step on average)", label, worst.speed, worst.band, worst.value, typical))
            XCTAssertLessThan(worst.speed, 0.01 * one.exhaustSpeed, label)
            XCTAssertLessThan(worst.band, 0.02, label)
            XCTAssertLessThan(worst.value, 12 * typical + 1e-3, label)
        }
        // Across the cluster at 20 m: engine 1's reach (1.78 R) covers the
        // centre's axis.
        walk(Vec3(20, 1.5 * d, 1.5 * d), Vec3(20, -1.5 * d, -1.5 * d), "across at 20 m")
        // An engine tailing off among full ones (the centre one cut to 10
        // m): on its axis past its end, where the outboard jets reach it,
        // they carry the noise.
        var short = members
        short[0].length = 10
        let x = stride(from: 10.0, to: 200, by: 1).first { members[1].fieldExtent(atX: $0) > 1.05 * 2 * d } ?? 200
        XCTAssertNotNil(PlumeTurbulence.flow(short, at: Vec3(x, 0, 0)), "a neighbour reaches past its end at \(x) m")
        XCTAssertEqual(PlumeTurbulence.nearest(short, at: Vec3(x, 0, 0))?.index, 1)
        // Down the jet through the merge's window, off the axis.
        let m0 = c.mergeX
        walk(c.origin + c.axis * (0.8 * m0) + Vec3(0, 0.7 * d, 0.7 * d),
             c.origin + c.axis * (1.3 * m0) + Vec3(0, 0.7 * d, 0.7 * d), "through the merge")
    }

    /// The constants the life is built on: two triangles half a life
    /// apart, normalised, correlate for 0.389 of a life (the integral of
    /// their overlap), and the volume noise's integral length (to its
    /// correlation's first zero) is `integralLength` of its coarsest cell.
    func testFadeIntegralAndIntegralLength() {
        func w(_ p: Double) -> Double { 1 - abs(2 * p - 1) }
        let n = 400, dl = 0.005
        var fade = 0.0
        for k in 0..<Int(1.2 / dl) {
            let lag = Double(k) * dl
            var sum = 0.0
            for i in 0..<n {
                let t = (Double(i) + 0.5) / Double(n)
                var acc = 0.0, na = 0.0, nb = 0.0
                for off in [0.0, 0.5] {
                    let u0 = t + off, u1 = t + lag + off
                    let a = w(u0 - u0.rounded(.down)), b = w(u1 - u1.rounded(.down))
                    na += a * a
                    nb += b * b
                    if u0.rounded(.down) == u1.rounded(.down) { acc += a * b }
                }
                sum += acc / (na * nb).squareRoot()
            }
            fade += sum / Double(n) * dl
        }
        XCTAssertEqual(fade, PlumeTurbulence.fadeIntegral, accuracy: 0.01)

        // The noise's integral length, to its correlation's first zero, over
        // 3,000 random starts along the three axes and both channels.
        var state: UInt32 = 3
        let starts = (0..<3_000).map { _ in
            Vec3(ParticleRandom.uniform(&state), ParticleRandom.uniform(&state), ParticleRandom.uniform(&state))
        }
        let base = starts.enumerated().map { 2 * PlumeTurbulence.continuousNoise($0.element, channel: $0.offset % 2) - 1 }
        var length = 0.0, previous = 1.0
        let step = 0.05
        for k in 1..<40 {
            let d = Double(k) * step / PlumeTurbulence.eddiesPerTile
            var pairs: [(Double, Double)] = []
            for (i, c) in starts.enumerated() {
                let dir = [Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1)][i % 3]
                pairs.append((base[i], 2 * PlumeTurbulence.continuousNoise(c + dir * d, channel: i % 2) - 1))
            }
            let rho = correlation(pairs)
            if rho <= 0 {
                length += 0.5 * previous * step * previous / max(previous - rho, 1e-9)
                break
            }
            length += 0.5 * (previous + rho) * step
            previous = rho
        }
        print(String(format: "PlumeTurbulenceTests: fade integral %.3f of a life, integral length %.3f of a cell",
                     fade, length))
        XCTAssertEqual(length, PlumeTurbulence.integralLength, accuracy: 0.02)
    }

    /// Never matches itself: at points through the far field, the field's
    /// correlation with itself later stays near zero at every lag tried
    /// beyond a few turnovers, up to ten minutes: whole numbers of M1.6's
    /// first noise's loop (its tile over its eddy speed, 1.28 s for the
    /// F-1), of the tile carried at the flow's speed, of every band's
    /// life, and lags spread at random. A moment later it is still itself.
    func testNeverMatchesItself() {
        let m = member(ApolloExhaust.f1, altitude: 0)
        let pts = farField(m, count: 40)
        let starts = [3.0, 11.7, 29.1, 64.3, 101.9, 133.3]
        let seeds: [UInt32] = [7, 8, 9]
        let base = seeds.map { seed in starts.map { t in pts.map { value(m, $0, t, seed: seed) } } }
        func rho(_ lag: Double) -> Double {
            var pairs: [(Double, Double)] = []
            for (s, seed) in seeds.enumerated() {
                for (i, t) in starts.enumerated() {
                    for (k, p) in pts.enumerated() { pairs.append((base[s][i][k], value(m, p, t + lag, seed: seed))) }
                }
            }
            return correlation(pairs)
        }
        let longest = pts.map { PlumeTurbulence.turnover(m, atX: $0.x) }.max() ?? 1
        var lags: [Double] = []
        let oldLoop = 16 * 0.8 * m.exitRadius / min(max(10 * m.exitRadius, 2), 40)
        lags += (1...60).map { Double($0) * oldLoop }
        let tile = PlumeTurbulence.eddiesPerTile * PlumeTurbulence.eddySize(m, atX: 110)
            / PlumeTurbulence.meanSpeed(m, atX: 110, r: 0)
        lags += (1...40).map { Double($0) * tile }
        for j in 8..<PlumeTurbulence.bandCount {
            lags += [1, 2, 3, 5, 8].map { Double($0) * PlumeTurbulence.life(band: j) }
        }
        var state: UInt32 = 99
        lags += (0..<120).map { _ in 600 * ParticleRandom.uniform(&state) }
        lags = lags.filter { $0 > 4 * longest && $0 <= 600 }
        var worst = (lag: 0.0, rho: 0.0)
        for lag in lags {
            let r = rho(lag)
            if abs(r) > abs(worst.rho) { worst = (lag, r) }
        }
        print(String(format: "PlumeTurbulenceTests: %d lags to 10 min, worst correlation %.3f at %.2f s "
                     + "(longest turnover %.2f s)", lags.count, worst.rho, worst.lag, longest))
        XCTAssertGreaterThan(lags.count, 200)
        XCTAssertLessThan(abs(worst.rho), 0.2, "lag \(worst.lag) s")
        let shortest = pts.map { PlumeTurbulence.turnover(m, atX: $0.x) }.min() ?? 1
        XCTAssertGreaterThan(rho(0.01 * shortest), 0.95, "continuous in time")
    }

    /// No pulsing: the field's spread is the same through its layers'
    /// lives (the blend keeps the variance), within 10 % (over ten
    /// independent seeds).
    func testSpreadDoesNotPulse() {
        let m = member(ApolloExhaust.f1, altitude: 0)
        let pts = farField(m, count: 60)
        let b = PlumeTurbulence.band(m, atX: 110)
        let life = PlumeTurbulence.life(band: Int(b))
        let spreads = (0..<12).map { i -> Double in
            let t = 50 + life * Double(i) / 12
            let v = (1...10).flatMap { seed in pts.map { value(m, $0, t, seed: UInt32(seed)) } }
            return (v.reduce(0) { $0 + $1 * $1 } / Double(v.count)).squareRoot()
        }
        let mean = spreads.reduce(0, +) / Double(spreads.count)
        for s in spreads { XCTAssertEqual(s / mean, 1, accuracy: 0.1, "\(spreads)") }
    }

    /// The shutter: near the F-1's exit the field is swept past and renewed
    /// many times in a 180° shutter, and the camera sees the average,
    /// shallower as 1/√(1 + Δ/2T_E); the slow far field is smoothed less,
    /// and so is the slow edge of the jet.
    func testShutterAveragesTheFastNearField() {
        let m = member(ApolloExhaust.f1, altitude: 0)
        func spread(atX x: Double, eta: Double) -> Double {
            let v = (0..<400).map { i -> Double in
                let a = 2.4 * Double(i), r = eta * m.radius(atX: x)
                return value(m, Vec3(x + 0.005 * Double(i), r * cos(a), r * sin(a)), 7 + 0.013 * Double(i),
                             seed: UInt32(i))
            }
            return (v.reduce(0) { $0 + $1 * $1 } / Double(v.count)).squareRoot()
        }
        // The two bands' depths, as the blend weighs them (by their weights
        // squared, the layers' triangles alike).
        func expected(atX x: Double, eta: Double) -> Double {
            let b = PlumeTurbulence.band(m, atX: x)
            let j = Int(b), beta = PlumeTurbulence.blend(b - Double(j))
            let u = PlumeTurbulence.meanSpeed(m, atX: x, r: eta * m.radius(atX: x))
            let sweep = u / (PlumeTurbulence.integralLength * PlumeTurbulence.eddySize(m, atX: x))
            func depth(_ band: Int) -> Double {
                PlumeTurbulence.shutterAverage(life: PlumeTurbulence.life(band: band), sweep: sweep).depth
            }
            let w0 = (1 - beta) * (1 - beta), w1 = beta * beta
            return ((w0 * depth(j) * depth(j) + w1 * depth(j + 1) * depth(j + 1)) / (w0 + w1)).squareRoot()
        }
        let near = spread(atX: 10, eta: 0.3), far = spread(atX: 140, eta: 0.3), edge = spread(atX: 10, eta: 0.9)
        print(String(format: "PlumeTurbulenceTests: spread at 10 m %.3f (edge %.3f), at 140 m %.3f "
                     + "(shutter %.2f, %.2f, %.2f)", near, edge, far, expected(atX: 10, eta: 0.3),
                     expected(atX: 10, eta: 0.9), expected(atX: 140, eta: 0.3)))
        let ratio = expected(atX: 10, eta: 0.3) / expected(atX: 140, eta: 0.3)
        XCTAssertEqual(near / far, ratio, accuracy: 0.2 * ratio)
        XCTAssertLessThan(near, 0.6 * far)
        XCTAssertGreaterThan(edge, 1.3 * near, "the slow edge is smoothed less")
    }

    /// The volume noise's spread, 2 n − 1 over its texels, is the
    /// `noiseDeviation` that `field` divides by (within 0.01), and it is
    /// near enough a Gaussian (kurtosis 2.7 against 3, its 1 % and 99 %
    /// quantiles within 0.15 σ of a Gaussian's) for `JetFluctuations`' factor:
    /// the blended field has unit variance.
    func testNoiseDeviationAndShape() {
        var state: UInt32 = 5
        var values: [Double] = []
        for _ in 0..<20_000 {
            let c = Vec3(ParticleRandom.uniform(&state), ParticleRandom.uniform(&state), ParticleRandom.uniform(&state))
            values.append(2 * PlumeTurbulence.texel(c, channel: Int(state & 1)) - 1)
        }
        let n = Double(values.count), mean = values.reduce(0, +) / n
        let sd = (values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / n).squareRoot()
        let kurtosis = values.reduce(0) { $0 + pow(($1 - mean) / sd, 4) } / n
        let sorted = values.sorted()
        let q01 = (sorted[Int(0.01 * n)] - mean) / sd, q99 = (sorted[Int(0.99 * n)] - mean) / sd
        print(String(format: "PlumeTurbulenceTests: noise sd %.4f, kurtosis %.2f, 1 %% %.2f, 99 %% %.2f", sd, kurtosis,
                     q01, q99))
        XCTAssertEqual(mean, 0, accuracy: 0.01)
        XCTAssertEqual(sd, PlumeTurbulence.noiseDeviation, accuracy: 0.01)
        XCTAssertEqual(kurtosis, 3, accuracy: 0.5)
        XCTAssertEqual(q01, -2.326, accuracy: 0.15)
        XCTAssertEqual(q99, 2.326, accuracy: 0.15)
        // The blended field through the F-1's far field, many seeds.
        let m = member(ApolloExhaust.f1, altitude: 0)
        let field = (1...20).flatMap { seed in
            farField(m).map { p in
                PlumeTurbulence.field([m], at: p, bands: PlumeTurbulence.bands(time: 30), seed: UInt32(seed),
                                      noise: PlumeTurbulence.texel)?.noise ?? 0
            }
        }
        let variance = field.reduce(0) { $0 + $1 * $1 } / Double(field.count)
        print(String(format: "PlumeTurbulenceTests: the blended field's variance %.3f", variance))
        XCTAssertEqual(variance, 1, accuracy: 0.12)
    }

    /// The texture's sample is the noise's value at its texels: the
    /// trilinear reference meets the continuous noise there.
    func testTexelMatchesTheField() {
        let n = Double(VolumeNoiseField.size)
        for (x, y, z) in [(3, 7, 11), (100, 2, 64), (127, 127, 0)] {
            let c = Vec3((Double(x) + 0.5) / n, (Double(y) + 0.5) / n, (Double(z) + 0.5) / n)
            XCTAssertEqual(PlumeTurbulence.texel(c, channel: 1), VolumeNoiseField.value(x, y, z, channel: 1),
                           accuracy: 1e-9)
            XCTAssertEqual(PlumeTurbulence.texel(c, channel: 0), PlumeTurbulence.continuousNoise(c, channel: 0),
                           accuracy: 1e-9)
        }
    }
}



