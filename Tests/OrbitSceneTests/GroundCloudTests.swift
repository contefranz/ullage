import Foundation
import XCTest
import OrbitCore
@testable import OrbitScene

/// The ground cloud's physics (`GroundCloud`): its sources against the
/// F-1's exhaust and the pad's water, the deflector's jets, and the two
/// clouds on AS-506's sounding, with Apollo 10's and 16's photographed
/// clouds as the plausibility check (not a fit).
final class GroundCloudTests: XCTestCase {
    static let system = try! SolarSystem.bundled()

    /// AS-506's launch, as the count and the climb run it: the F-1s' flow
    /// and thrust from FER-506's start to first motion, then full; the
    /// shares with `LiftoffRise`'s climb; the trench's water through the
    /// ignition and the deck's from first motion.
    static func sources(at t: Epoch, zero: Epoch) -> GroundCloud.Sources {
        let plan = TerminalCount.Plan.as506
        let range = t - zero, fm = plan.release
        let fraction = range < fm ? plan.meanFraction(rangeTime: range) : 1
        let climb = range < fm ? 0 : LiftoffRise.rise(after: range - fm)
        let z = PadExhaust.exitHeightOnPad + climb
        let shares = PadExhaust.shares(exitHeight: z, flowFraction: max(fraction, 1e-3))
        let gpm = GroundCloud.gallon / GroundCloud.minute
        return GroundCloud.Sources(exhaust: LiftoffRise.flow * fraction, thrust: LiftoffRise.thrust * fraction,
                                   trench: shares.trench, deck: shares.deck, trenchWater: PadExhaust.trenchWater * gpm,
                                   deckWater: PadExhaust.deckWater(sinceFirstMotion: range - fm) * gpm,
                                   deckRadius: PadExhaust.footprint(height: z), exitHeight: z)
    }

    static func air() -> AirProfile {
        let sim = Simulation(system: system, time: VesselLibrary.apollo11RangeZero)
        VesselLibrary.apollo11OnPad(in: sim)
        return AirProfile(sim.atmosphere(of: sim.system.earth)!)
    }

    func cloud(to range: Double, every: Double = 1, _ each: (Double, GroundCloud) -> Void = { _, _ in }) -> GroundCloud {
        let zero = VesselLibrary.apollo11RangeZero
        let start = zero + TerminalCount.Plan.as506.starts.map(\.command).min()!
        var c = GroundCloud(origin: start)
        let air = Self.air()
        var t = (start - zero).rounded(.down)
        while t < range - 1e-9 {
            t = min(range, t + every)
            c.advance(to: zero + t, sources: { Self.sources(at: $0, zero: zero) }, air: air,
                      deckHeight: LC39A.placement().height,
                      siteFromEastNorth: { e, n in Vec3(n, -e, 0) })
            each(t, c)
        }
        return c
    }

    // At full thrust on the pad: 13.2 t/s of exhaust at 11.7 MJ/kg (its
    // stagnation enthalpy and afterburning, CEA), a quarter radiated, the
    // trench's 28,000 gpm boiled: a buoyancy flux of about 3.1 × 10⁶ m⁴/s³,
    // and each side's jet half the trench's thrust at the deflector's half,
    // 7.2 × 10⁶ m⁴/s² of kinematic momentum flux, out of the exits at about
    // 270 m/s, 7.3 m in half-width: the trench's own 58 ft by 42 ft.
    func testSourcesAtFullThrust() {
        XCTAssertEqual(GroundCloud.exhaustHeat(ambient: 300) / 1e6, 11.7, accuracy: 0.2)
        XCTAssertEqual(GroundCloud.deflectorMomentum, 0.5, accuracy: 0.01)
        let s = GroundCloud.Sources(exhaust: LiftoffRise.flow, thrust: LiftoffRise.thrust, trench: 1, deck: 0,
                                    trenchWater: PadExhaust.trenchWater * GroundCloud.gallon / 60, deckWater: 0)
        let side = GroundCloud.side(s, density: 1.17, ambient: 300)
        XCTAssertEqual(2 * side.buoyancy / 1e6, 3.1, accuracy: 0.2)
        XCTAssertEqual(side.momentum / 1e6, 7.3, accuracy: 0.3)
        let x = GroundCloud.exitDistance
        XCTAssertEqual(x, 68.58, accuracy: 0.01)
        XCTAssertEqual(GroundCloud.jetVelocity * side.momentum.squareRoot() / x, 270, accuracy: 15)
        XCTAssertEqual(GroundCloud.jetSpread * x, 7.3, accuracy: 0.1)
        let exit = PadExhaust.trenchExits[0]
        XCTAssertEqual(GroundCloud.jetSpread * x, (2 * exit.radius * 12.8 / .pi).squareRoot(), accuracy: 1.5)
    }

    // The two clouds on AS-506's sounding: the jets out to a few hundred
    // metres within seconds, the clouds past the tower's 120 m within about
    // 15 s, hundreds of metres across by then; at 30 s and 60 s within a
    // factor of two of Apollo 16's south lobe (0.5 km, 1 km, TM X-2935
    // Fig. 3) and Apollo 10's and 16's widths (1.2-1.3 km at 30 s; CR-61326
    // Fig. E-9, TM X-2935 Fig. 4).
    func testCloudsRiseAndGrowAsPhotographed() {
        var printed: [String] = []
        let marks: Set<Double> = [1, 3, 5, 8, 10, 15, 20, 30, 45, 60, 90, 120, 180]
        let c = cloud(to: 180) { t, c in
            guard marks.contains(t.rounded()) && abs(t - t.rounded()) < 1e-6 else { return }
            let n = c.lobes[0], s = c.lobes[1], d = c.lobes[2]
            let width = (n.centre.x + n.radius) - (s.centre.x - s.radius)
            printed.append(String(format: "T%+5.0f s: jet %4.0f m, cloud R %4.0f m top %5.0f m w %5.1f m/s; deck R %4.0f m top %5.0f m; N-S %5.0f m",
                                  t, n.front, n.radius, n.top, n.rise, d.radius, d.top, width))
        }
        print(printed.joined(separator: "\n"))
        // The lobes at a few times: (range s, jet front m, top m, N-S width m).
        var at: [Double: (front: Double, top: Double, deckTop: Double, width: Double)] = [:]
        _ = cloud(to: 180) { t, c in
            let n = c.lobes[0], s = c.lobes[1]
            at[t.rounded()] = (n.front - GroundCloud.exitDistance, max(n.top, s.top), c.lobes[2].top,
                               (n.centre.x + n.radius) - (s.centre.x - s.radius))
        }
        let t5 = try! XCTUnwrap(at[5]), t15 = try! XCTUnwrap(at[15]), t30 = try! XCTUnwrap(at[30])
        let t60 = try! XCTUnwrap(at[60]), t180 = try! XCTUnwrap(at[180])
        // The jets out of the trench a few hundred metres within seconds
        // (Apollo 10's lobes, CR-61326 Fig. E-9), the clouds past the tower
        // (121 m to its crane's top above the deck) within seconds of T−0.
        XCTAssert((150...400).contains(t5.front), "jets \(t5.front) m beyond the exits at T+5 s")
        XCTAssertGreaterThan(t5.top, 136)
        XCTAssertGreaterThan(t15.deckTop, 136, "the deck's cloud past the tower by T+15 s")
        // Within a factor of two of Apollo 16's cloud (TM X-2935): 750 m
        // across at 15 s, 1.2 km at 30 s; its top 0.5 km at 30 s, 1 km at
        // 60 s, stabilising near 2 km.
        XCTAssert((375...1_500).contains(t15.width), "\(t15.width) m across at 15 s")
        XCTAssert((600...2_400).contains(t30.width), "\(t30.width) m across at 30 s")
        XCTAssert((250...1_000).contains(t30.top), "top \(t30.top) m at 30 s")
        XCTAssert((500...2_000).contains(t60.top), "top \(t60.top) m at 60 s")
        XCTAssert((1_000...3_000).contains(t180.top), "top \(t180.top) m at 180 s")
        _ = c
    }

    // The deck's wall jet carries the heat its cloud gets: the deck share's
    // once its share of the deck's 50,000 gpm has boiled, the half not
    // atomised into spray (with 30 % of the exhaust on the deck, about 3.5 %
    // of that heat), and its eddies are that
    // much less hot than they would be dry. From 40 m off the axis (the
    // envelope of a stack some way up), below the 2,000 K cap: nearer, at
    // the ML's opening, the volume is too small for the heat and both are
    // capped.
    func testDeckJetCarriesTheHeatLeftByItsWater() {
        let gpm = GroundCloud.gallon / GroundCloud.minute
        let wet = GroundCloud.Sources(exhaust: LiftoffRise.flow, thrust: LiftoffRise.thrust, trench: 0.7, deck: 0.3,
                                      trenchWater: PadExhaust.trenchWater * gpm,
                                      deckWater: PadExhaust.deckWater(sinceFirstMotion: 1) * gpm)
        var dry = wet
        dry.deckWater = 0
        let rho = 1.17, ambient = 300.0, r0 = 40.0
        let w = LaunchEffects.deckJet(wet, from: r0, density: rho, ambient: ambient)
        let d = LaunchEffects.deckJet(dry, from: r0, density: rho, ambient: ambient)
        let left = GroundCloud.fluxes(wet, lobe: .deck, density: rho, ambient: ambient).heat
        let all = GroundCloud.fluxes(dry, lobe: .deck, density: rho, ambient: ambient).heat
        let boiled = (1 - SprayDrops.atomisedShare) * wet.deckWater * wet.deck
            * (GroundCloud.waterHeat * (373.15 - ambient) + GroundCloud.waterLatent)
        XCTAssertEqual(all - left, boiled, accuracy: 1e-9 * all)
        XCTAssertEqual(1 - left / all, 0.035, accuracy: 0.01)
        // The excess is the heat over the volume's heat capacity.
        XCTAssertLessThan(d.temperature, 2_000, "below the cap")
        XCTAssertLessThan(w.temperature, d.temperature)
        XCTAssertEqual((w.temperature - ambient) / (d.temperature - ambient), left / all, accuracy: 1e-9)
        XCTAssertEqual(w.speed, d.speed)
        // The layer GroundCloud's deck lobe is fed by, its speed and volume
        // (one law for the deck's sprites, its lobe and the medium).
        let f = GroundCloud.fluxes(wet, lobe: .deck, density: rho, ambient: ambient)
        XCTAssertEqual(w.speed, GroundCloud.jetSpeed(.deck, momentum: f.momentum, at: r0, exitHeight: wet.exitHeight))
        XCTAssertEqual(w.speed, GroundCloudField.wallSpeed(momentum: f.momentum, rho: r0,
                                                           thickness: PadExhaust.wallThickness(rho: r0, height: wet.exitHeight)))
        let volume = GroundCloud.jetFeed(.deck, momentum: f.momentum, at: r0, exitHeight: wet.exitHeight)
        XCTAssertEqual(d.temperature - ambient, all / (rho * GroundCloud.airHeat * volume),
                       accuracy: 1e-9 * d.temperature)
    }

    // The state is integrated on a fixed grid from the first start command:
    // advanced in frames of any length to the same epoch, it is the same,
    // and its samples give the lobes as they were.
    func testGridMakesFramesAndRebuildsAgree() {
        let zero = VesselLibrary.apollo11RangeZero
        let start = zero + TerminalCount.Plan.as506.starts.map(\.command).min()!
        let air = Self.air()
        func advance(_ c: inout GroundCloud, to t: Double) {
            c.advance(to: zero + t, sources: { Self.sources(at: $0, zero: zero) }, air: air,
                      deckHeight: LC39A.placement().height, siteFromEastNorth: { e, n in Vec3(n, -e, 0) })
        }
        var once = GroundCloud(origin: start), framed = GroundCloud(origin: start)
        advance(&once, to: 20)
        var t = -6.4
        while t < 20 { t = min(20, t + 1.0 / 30); advance(&framed, to: t) }
        XCTAssertEqual(once, framed)
        XCTAssertEqual(once.lobes(at: zero + 10.2), framed.lobes(at: zero + 10.2))
        var tenth = GroundCloud(origin: start)
        advance(&tenth, to: 10.2)
        XCTAssertEqual(once.lobes(at: zero + 10.2)[0].front, tenth.lobes[0].front, accuracy: 30, "within a sample")
    }

    // The gas generators' start smoke feeds three small thermals of its
    // own, half through the ML's opening and a quarter out of each exit:
    // none of it is lost (what the lobes hold is what the start gave on
    // the grid). The trench's lobes are left as they were (P4's sprites are
    // built from them).
    func testStartSmokeFeedsItsThermals() {
        let zero = VesselLibrary.apollo11RangeZero
        let start = zero + TerminalCount.Plan.as506.starts.map(\.command).min()!
        var c = GroundCloud(origin: start), plain = GroundCloud(origin: start)
        let sources = { GroundCloudFieldTests.sources(at: $0, zero: zero) }
        var given = 0.0
        for k in 0..<Int(((zero + 1 - start) / GroundCloud.step).rounded(.down)) {
            given += sources(start + (Double(k) + 0.5) * GroundCloud.step).startSmoke * GroundCloud.step
        }
        let air = Self.air(), deck = LC39A.placement().height
        c.advance(to: zero + 1, sources: sources, air: air, deckHeight: deck, siteFromEastNorth: { e, n in Vec3(n, -e, 0) })
        plain.advance(to: zero + 1, sources: { Self.sources(at: $0, zero: zero) }, air: air, deckHeight: deck,
                      siteFromEastNorth: { e, n in Vec3(n, -e, 0) })
        let held = c.lobes.reduce(0) { $0 + $1.smoke }
        XCTAssertGreaterThan(given, 1_000, "five engines' 2.9 % for some 3 s")
        XCTAssertEqual(held, given, accuracy: 1e-9 * given)
        let chimney = c.lobes.first { $0.kind == .startSmoke(0) }!
        XCTAssertEqual(chimney.smoke, GroundCloud.chimneyShare * given, accuracy: 1e-9 * given)
        XCTAssertGreaterThan(chimney.centre.z, chimney.radius, "rising, buoyant at 887 K")
        for side in [1.0, -1.0] {
            let exit = c.lobes.first { $0.kind == .startSmoke(side) }!
            XCTAssertEqual(exit.smoke, 0.25 * given, accuracy: 1e-9 * given)
            XCTAssertEqual(c.lobes.first { $0.kind == .trench(side) }!, plain.lobes.first { $0.kind == .trench(side) }!,
                           "the trench's lobe as without the start smoke")
        }
        // Once the jets run, the medium draws all of it in the trench's
        // clouds: the exits' through them, the chimney's (round the vehicle,
        // over the opening) taken in by the jets down it, half to each. No
        // start smoke lingers round the vehicle.
        let field = GroundCloudField(c, at: zero + 1, air: air, deckHeight: deck)
        XCTAssertFalse(field.primitives.contains { if case .startSmoke = $0.lobe { true } else { false } })
        for side in [1.0, -1.0] {
            XCTAssertEqual(field.primitives.filter { $0.lobe == .trench(side) }.reduce(0) { $0 + $1.smoke }, 0.5 * given,
                           accuracy: 1e-9 * given, "drawn in the trench's cloud")
        }
    }

    // The jets reach the pad as a fountain (Turner 1966): a hot jet aimed
    // down turns back at z_m = 1.85 M^¾ F^−½ with the physical fluxes (2.46
    // r0 Fr0 per π: 1.85 π^¼ = 2.46), M = thrust/ρ and F the jets' own
    // buoyancy flux, GroundCloud's for the same exhaust (twice a trench
    // side's with no water, all of it down the opening). About 400 m at the
    // rated flow; Seban et al.'s (1978) 2.35 r0 Fr0 for heated air jets aimed
    // down gives 1.77 with the physical fluxes, 4.5 % less. It goes as f^¼.
    func testJetsReachThePadAsAFountain() {
        XCTAssertEqual(PadExhaust.fountainConstant * pow(Double.pi, 0.25), 2.46, accuracy: 0.005)
        let air = USStandardAtmosphere1976().state(altitude: 0)
        let s = GroundCloud.Sources(exhaust: LiftoffRise.flow, thrust: LiftoffRise.thrust, trench: 1, deck: 0,
                                    trenchWater: 0, deckWater: 0)
        let side = GroundCloud.side(s, density: air.density, ambient: air.temperature)
        XCTAssertEqual(PadExhaust.buoyancyFlux, 2 * side.buoyancy, accuracy: 1e-9 * PadExhaust.buoyancyFlux)
        XCTAssertEqual(PadExhaust.buoyancyFlux / 1e6, 3.2, accuracy: 0.1)
        let m = LiftoffRise.thrust / air.density
        let zm = PadExhaust.penetration()
        XCTAssertEqual(zm, 1.85 * pow(m, 0.75) / PadExhaust.buoyancyFlux.squareRoot(), accuracy: 1e-9 * zm)
        XCTAssertEqual(zm, 400, accuracy: 15)
        XCTAssertEqual(PadExhaust.penetration(constant: PadExhaust.sebanConstant) / zm,
                       2.35 / (PadExhaust.fountainConstant * pow(Double.pi, 0.25)), accuracy: 1e-12)
        XCTAssertEqual(PadExhaust.penetration(flowFraction: 0.5) / zm, pow(0.5, 0.25), accuracy: 1e-12)
        print(String(format: "fountain: M %.3e m4/s2, F %.3e m4/s3, z_m %.0f m (Seban %.0f m), gone by %.0f m",
                     m, PadExhaust.buoyancyFlux, zm, PadExhaust.penetration(constant: PadExhaust.sebanConstant),
                     PadExhaust.penetration(constant: PadExhaust.momentumConstant)))
    }

    // On the way down the jets' buoyancy slows them: a forced fountain's
    // jet, dM/dz = −F Q / M with Fischer's Q = 0.25 √M z, integrated here by
    // RK4 in 20,000 steps, against the closed form (1 − (h/z0)²)^⅔, z0 =
    // √(16/3) M^¾ F^−½. Half the momentum is left at z_m, none from z0
    // (about 500 m at the rated flow). The deck lobe and the trench's take
    // what is left.
    func testFountainSlowsTheJetsOnTheirWayDown() {
        let air = USStandardAtmosphere1976().state(altitude: 0)
        for f in [1.0, 0.4] {
            let m0 = f * LiftoffRise.thrust / air.density, b = f * PadExhaust.buoyancyFlux
            let z0 = PadExhaust.penetration(flowFraction: f, constant: PadExhaust.momentumConstant)
            XCTAssertEqual(z0, (16.0 / 3).squareRoot() * pow(m0, 0.75) / b.squareRoot(), accuracy: 1e-9 * z0)
            func slope(_ z: Double, _ m: Double) -> Double {
                m > 0 ? -b * GroundCloud.jetVolume * m.squareRoot() * z / m : 0
            }
            var m = m0, z = 0.0
            let dz = 0.999 * z0 / 20_000
            for i in 1...20_000 {
                let k1 = slope(z, m), k2 = slope(z + dz / 2, m + dz / 2 * k1)
                let k3 = slope(z + dz / 2, m + dz / 2 * k2), k4 = slope(z + dz, m + dz * k3)
                m += dz / 6 * (k1 + 2 * k2 + 2 * k3 + k4)
                z += dz
                if i % 4_000 == 0, i < 20_000 {
                    XCTAssertEqual(PadExhaust.momentumReaching(height: z, flowFraction: f), m / m0, accuracy: 1e-6,
                                   "f \(f), \(z) m")
                }
            }
        }
        let zm = PadExhaust.penetration()
        XCTAssertEqual(PadExhaust.momentumReaching(height: zm), 0.5, accuracy: 0.01)
        XCTAssertEqual(PadExhaust.momentumReaching(height: 0), 1)
        XCTAssertEqual(PadExhaust.momentumReaching(height: 500), 0)
        // The deck lobe's and a trench jet's momentum: what is left of the
        // cluster's thrust.
        for h in [20.0, 200, 400] {
            let s = GroundCloud.Sources(exhaust: LiftoffRise.flow, thrust: LiftoffRise.thrust, trench: 0.4, deck: 0.6,
                                        trenchWater: 0, deckWater: 0, exitHeight: h)
            let kept = PadExhaust.momentumReaching(height: h)
            let deck = GroundCloud.fluxes(s, lobe: .deck, density: air.density, ambient: air.temperature)
            XCTAssertEqual(deck.momentum, LiftoffRise.thrust * 0.6 / air.density * kept,
                           accuracy: 1e-9 * deck.momentum)
            let side = GroundCloud.side(s, density: air.density, ambient: air.temperature)
            XCTAssertEqual(side.momentum, 0.5 * LiftoffRise.thrust * 0.4 * GroundCloud.deflectorMomentum / air.density * kept,
                           accuracy: 1e-9 * side.momentum)
        }
        // What reaches the pad brings momentum: the reach ends where the
        // momentum is spent, so wherever the deck has a share its momentum
        // is positive, at full and at part flow.
        for f in [1.0, 0.4] {
            for h in stride(from: 1.0, through: 700, by: 1) {
                let shares = PadExhaust.shares(exitHeight: h, flowFraction: f)
                guard shares.deck > 0 else { continue }
                let s = GroundCloud.Sources(exhaust: f * LiftoffRise.flow, thrust: f * LiftoffRise.thrust,
                                            trench: shares.trench, deck: shares.deck, trenchWater: 0, deckWater: 0,
                                            exitHeight: h)
                XCTAssertGreaterThan(GroundCloud.fluxes(s, lobe: .deck, density: air.density, ambient: air.temperature)
                                     .momentum, 0, "\(h) m at flow \(f)")
            }
            XCTAssertEqual(PadExhaust.reaching(height: PadExhaust.penetration(flowFraction: f,
                                                                              constant: PadExhaust.momentumConstant),
                                               flowFraction: f), 0)
        }
        print(String(format: "the fountain leaves %.2f of the momentum at 200 m, %.2f at z_m, none from %.0f m",
                     PadExhaust.momentumReaching(height: 200), PadExhaust.momentumReaching(height: zm),
                     PadExhaust.penetration(constant: PadExhaust.momentumConstant)))
    }

    // Apollo 16's cloud stabilised with its centre line at about 2.2 km by
    // T+2.5 min, some 800 m deep, under a subsidence inversion at about 2 km
    // (Gregory, Hulten and Wornom 1974, NASA TM X-2910, conclusion 3:
    // photographs from 5.5 km west, then aircraft); TM X-2935's Fig. 3 has
    // its south plume at 0.8, 1.65, 2.2 and 2.35 km at 1-4 min. Apollo 16 is
    // another vehicle (AS-511) and another day (16 April 1972) than this
    // AS-506 sounding, which has no such inversion. The model's clouds are
    // about as deep (900 m) and the south trench cloud's top is within 7 %
    // of Fig. 3's from 2 min (48 % above it at 1 min), but their centre
    // (volume-weighted) at T+2.5 min is 1.5 km, 30 % below Apollo 16's: the
    // model's clouds rise too little, flagged (the check holds it within
    // 35 %, not tuned). They rise on, slowing, not capped.
    func testCloudRisesNearApollo16s() throws {
        var centre: [Double: Double] = [:], top: [Double: Double] = [:], rise: [Double: Double] = [:]
        var each: [Double: String] = [:]
        _ = cloud(to: 240) { t, c in
            let l = c.lobes.prefix(3)
            let v = l.reduce(0) { $0 + $1.volume }
            centre[t.rounded()] = l.reduce(0) { $0 + $1.volume * $1.centre.z } / v
            top[t.rounded()] = c.lobes.first { $0.kind == .trench(-1) }!.top
            rise[t.rounded()] = l.reduce(0) { $0 + $1.volume * $1.rise } / v
            each[t.rounded()] = l.map { String(format: "%.0f", $0.centre.z) }.joined(separator: "/")
        }
        let all = cloud(to: 240)
        print(String(format: "exhaust in the ground clouds by T+240 s: %.0f t (trench %.0f t, deck %.0f t)",
                     all.lobes.prefix(3).reduce(0) { $0 + $1.exhaust } / 1e3,
                     all.lobes.prefix(2).reduce(0) { $0 + $1.exhaust } / 1e3, all.lobes[2].exhaust / 1e3))
        for t in [60.0, 120, 150, 180, 240] {
            print(String(format: "T+%3.0f s: centre %4.0f m (lobes N/S/deck %@ m), south top %4.0f m, rising %.1f m/s",
                         t, centre[t]!, each[t]!, top[t]!, rise[t]!))
        }
        let c150 = try XCTUnwrap(centre[150])
        XCTAssertEqual(c150, 2_200, accuracy: 0.35 * 2_200, "TM X-2910: the centre line at about 2.2 km by T+2.5 min")
        XCTAssertLessThan(rise[240]!, 0.5 * rise[60]!, "slowing")
        for (t, z) in [(60.0, 800.0), (120, 1_650), (180, 2_200), (240, 2_350)] {
            XCTAssertEqual(top[t]!, z, accuracy: 0.5 * z, "TM X-2935 Fig. 3 (the south plume) at \(t) s")
        }
    }
}
