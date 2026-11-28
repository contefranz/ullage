import Foundation
import XCTest
import OrbitCore
@testable import OrbitScene

/// The deluge's spray (`SprayDrops`, look round 2's decision 10): drops the
/// exhaust atomises, carried in the clouds, evaporating at their own rate.
final class SprayDropsTests: XCTestCase {
    // The psychrometric rate against the Saturn programme's own reference:
    // "In an environment of 300° K and 50% humidity, a 100 micron droplet
    // will evaporate before it falls 3.048 meters" (NASA CR-61357, §XV, of
    // the S-IC test stand's deluge spray). Fallen at its terminal speed
    // (Gunn and Kinzer) while its squared diameter falls at its
    // psychrometric temperature's rate, ventilated: it is gone within
    // 3.048 m. And the d²-law: at a
    // fixed state D² falls at a rate that changes only with the
    // ventilation, which falls towards 1 as the drop shrinks.
    func testEvaporationIsPsychrometric() {
        let t = 300.0, p = 101_325.0, s = 0.5
        var d = 100e-6, fallen = 0.0, time = 0.0
        let dt = 1e-3
        while d > 0 {
            fallen += SprayDrops.terminalSpeed(diameter: d) * dt
            d = SprayDrops.evolve(diameter: d, temperature: t, pressure: p, saturation: s, time: dt)
            time += dt
        }
        print(String(format: "a 100 µm drop at 300 K and 50 %%: gone in %.1f s, after falling %.2f m (CR-61357: within 3.048 m)",
                     time, fallen))
        XCTAssertLessThan(fallen, 3.048)
        XCTAssertGreaterThan(fallen, 1, "the same order")
        let big = SprayDrops.squaredDiameterRate(diameter: 100e-6, temperature: t, pressure: p, saturation: s)
        let small = SprayDrops.squaredDiameterRate(diameter: 10e-6, temperature: t, pressure: p, saturation: s)
        XCTAssertLessThan(big, small, "faster the bigger: ventilation")
        XCTAssertEqual(big / small, SprayDrops.ventilation(diameter: 100e-6, temperature: t, pressure: p)
                       / SprayDrops.ventilation(diameter: 10e-6, temperature: t, pressure: p), accuracy: 1e-12)
        XCTAssertEqual(SprayDrops.ventilation(diameter: 1e-7, temperature: t, pressure: p), 1, accuracy: 1e-4)
        // Saturated it neither grows nor evaporates; supersaturated it grows.
        XCTAssertEqual(SprayDrops.squaredDiameterRate(diameter: 100e-6, temperature: t, pressure: p, saturation: 1), 0)
        XCTAssertGreaterThan(SprayDrops.squaredDiameterRate(diameter: 100e-6, temperature: t, pressure: p,
                                                            saturation: 1.01), 0)
        // Gunn and Kinzer's 0.27 m/s at 0.1 mm, Stokes's D² below.
        XCTAssertEqual(SprayDrops.terminalSpeed(diameter: 100e-6), 0.27, accuracy: 1e-12)
        XCTAssertEqual(SprayDrops.terminalSpeed(diameter: 50e-6), 0.0675, accuracy: 1e-12)
        XCTAssertEqual(SprayDrops.massExtinction(diameter: 100e-6), 3 / (SprayDrops.waterDensity * 100e-6),
                       accuracy: 1e-12)
    }

    // A drop sits at its psychrometric temperature: ASHRAE's thermodynamic
    // wet bulb (Handbook of Fundamentals 2017, ch. 1, eq. 35, with
    // Hyland and Wexler's saturation, eq. 6) at hot dry bulbs, 70-80 °C at
    // sea level, less the Lewis number's share. A drop's heat diffuses a
    // little slower than its vapour (K against ρ c_p D_v, Le about 0.85),
    // which the adiabatic saturation that ASHRAE's wet bulb is leaves out,
    // so the drop sits about 1 K below it (1.0-1.15 K, of which the film's
    // properties and Stefan's flow are under 0.2 K). The vapour densities
    // at the two temperatures in place of the mass fractions would put it
    // a further 1.8 K below, and Rogers and Yau's linearised rate 15-20 K
    // above.
    func testDropSitsAtItsWetBulb() {
        let p = 101_325.0
        func hylandWexler(_ t: Double) -> Double {
            exp(-5.8002206e3 / t + 1.3914993 - 4.8640239e-2 * t + 4.1764768e-5 * t * t - 1.4452093e-8 * t * t * t
                + 6.5459673 * log(t))
        }
        // ASHRAE's eq. 35 for the humidity ratio W at dry bulb t and wet bulb
        // tw (°C), solved for tw by bisection.
        func wetBulb(_ t: Double, humidityRatio w: Double) -> Double {
            var lo = 0.0, hi = t
            for _ in 0..<100 {
                let tw = 0.5 * (lo + hi), pws = hylandWexler(tw + 273.15), ws = 0.621945 * pws / (p - pws)
                let wc = ((2_501 - 2.326 * tw) * ws - 1.006 * (t - tw)) / (2_501 + 1.86 * t - 4.186 * tw)
                if wc > w { hi = tw } else { lo = tw }
            }
            return 0.5 * (lo + hi)
        }
        for (t, w) in [(70.0, 0.015), (77, 0.021), (80, 0.025)] {
            let dry = t + 273.15, pv = w * p / (0.621945 + w)
            let s = pv / MoistAir.saturationPressure(dry)
            let drop = SprayDrops.dropTemperature(temperature: dry, pressure: p, saturation: s) - 273.15
            let ashrae = wetBulb(t, humidityRatio: w)
            print(String(format: "dry bulb %.0f °C, %.0f g/kg: the drop at %.2f °C, ASHRAE's wet bulb %.2f °C", t,
                         w * 1_000, drop, ashrae))
            XCTAssertLessThan(drop, ashrae - 0.5, "below it: Le < 1")
            XCTAssertGreaterThan(drop, ashrae - 1.5, "by the Lewis number's share alone")
        }
        XCTAssertEqual(SprayDrops.dropTemperature(temperature: 300, pressure: p, saturation: 1), 300, accuracy: 1e-9)
    }

    // Above water's critical point (647.096 K), where its saturation pressure
    // stops rising, which the trench's cloud passes in its first seconds (to
    // 730 K), and hotter gas. The drop stays below the air and below boiling,
    // at the root a bisection of the same surface balance finds (Newton's
    // method from the air's temperature would climb to a false root near
    // 1,330 K, where L(x) = 0), and its life runs on smoothly through 647 K.
    func testDropStaysBelowBoilingInHotAir() {
        let p = 101_325.0, boiling = SprayDrops.boilingTemperature(pressure: p)
        XCTAssertEqual(boiling, 373.12, accuracy: 0.05, "Wagner and Pruss's 373.124 K at 101,325 Pa")
        XCTAssertEqual(MoistAir.saturationPressure(boiling), p, accuracy: 1e-6 * p)
        for t in [650.0, 800, 1_000, 1_254, 1_500] {
            for e in [2_000.0, 10_000, 30_000] {
                let s = e / MoistAir.saturationPressure(t)
                let drop = SprayDrops.dropTemperature(temperature: t, pressure: p, saturation: s)
                XCTAssertLessThan(drop, t)
                XCTAssertLessThanOrEqual(drop, boiling)
                var lo = 150.0, hi = boiling
                for _ in 0..<100 {
                    let m = 0.5 * (lo + hi)
                    if SprayDrops.surfaceBalance(m, temperature: t, pressure: p, vapourPressure: e) > 0 { lo = m } else { hi = m }
                }
                XCTAssertEqual(drop, 0.5 * (lo + hi), accuracy: 1e-6, "\(t) K, \(e) Pa")
                XCTAssertLessThan(SprayDrops.squaredDiameterRate(diameter: 100e-6, temperature: t, pressure: p,
                                                                 saturation: s), 0, "it evaporates")
            }
        }
        let below = SprayDrops.squaredDiameterRate(diameter: 100e-6, temperature: 646, pressure: p,
                                                   saturation: 10_000 / MoistAir.saturationPressure(646))
        let above = SprayDrops.squaredDiameterRate(diameter: 100e-6, temperature: 648, pressure: p,
                                                   saturation: 10_000 / MoistAir.saturationPressure(648))
        XCTAssertEqual(above / below, 1, accuracy: 0.02, "no jump at the critical point")
    }

    // A cloud's spray at GroundCloud's step against a step a hundred times
    // finer: fed steadily, as the trench's cloud is by its 8,000 gpm's atomised
    // half (126 kg/s), for half a second at a fixed state, from the clouds'
    // 350 K at T+10 s, through the trench cloud's 650-730 K in its first
    // seconds, to 1,500 K, where a fresh drop lasts a few of `GroundCloud`'s
    // steps (fewer than four above about 770 K). In sub-steps of a quarter of a
    // life with the feed spread across them, it holds within 10 % of the fine
    // step's spray, and never none.
    func testSprayStepMatchesAFineStep() {
        let p = 101_325.0, feed = 126.0, fresh = SprayDrops.mass(diameter: SprayDrops.diameter)
        func held(_ t: Double, step h: Double) -> Double {
            let s = 10_000 / MoistAir.saturationPressure(t)
            var spray = (mass: 0.0, count: 0.0)
            for _ in 0..<Int((0.5 / h).rounded()) {
                spray = SprayDrops.advance(mass: spray.mass, count: spray.count, feedMass: feed,
                                           feedCount: feed / fresh, temperature: t, pressure: p, saturation: s,
                                           time: h)
            }
            return spray.mass
        }
        for t in [350.0, 415, 520, 650, 750, 850, 950, 1_050, 1_150, 1_254, 1_500] {
            let fine = held(t, step: GroundCloud.step / 100), coarse = held(t, step: GroundCloud.step)
            let life = SprayDrops.diameter * SprayDrops.diameter
                / -SprayDrops.squaredDiameterRate(diameter: SprayDrops.diameter, temperature: t, pressure: p,
                                                  saturation: 10_000 / MoistAir.saturationPressure(t))
            print(String(format: "%.0f K: a fresh drop's life %.0f ms; held %.2f kg at a fine step, %.2f at the step (%.3f)",
                         t, life * 1_000, fine, coarse, coarse / fine))
            XCTAssertGreaterThan(coarse, 0, "\(t) K")
            XCTAssertEqual(coarse / fine, 1, accuracy: 0.1, "\(t) K")
        }
    }

    // The clouds' water is conserved: what the spray loses to evaporation
    // their vapour gains, so their water and spray together are what they
    // were fed, to rounding, through the ignition and the climb; and the
    // spray's drops keep their count until they are gone.
    func testWaterIsConserved() {
        let zero = GroundCloudFieldTests.zero
        var c = GroundCloud(origin: GroundCloudFieldTests.start)
        var fed = 0.0, evaporated = 0.0
        let t0 = GroundCloudFieldTests.start - zero
        for k in 1...Int(((40 - t0) / GroundCloud.step).rounded()) {
            let before = c.lobes.reduce(0.0) { $0 + $1.spray }
            // Aimed mid-step, so that each call takes exactly one step.
            c.advance(to: GroundCloudFieldTests.start + (Double(k) + 0.5) * GroundCloud.step,
                      sources: { GroundCloudFieldTests.sources(at: $0, zero: zero) },
                      air: GroundCloudFieldTests.air, deckHeight: GroundCloudFieldTests.deck,
                      siteFromEastNorth: { e, n in Vec3(n, -e, 0) })
            fed += c.lobes.reduce(0.0) { $0 + ($1.feed.water + $1.feed.spray) * GroundCloud.step }
            evaporated += before + c.lobes.reduce(0.0) { $0 + $1.feed.spray * GroundCloud.step }
                - c.lobes.reduce(0.0) { $0 + $1.spray }
        }
        let held = c.lobes.reduce(0.0) { $0 + $1.water + $1.spray }
        print(String(format: "fed %.0f kg of the deluge's water, %.0f kg of it evaporated from the spray", fed, evaporated))
        XCTAssertEqual(held, fed, accuracy: 1e-9 * fed)
        XCTAssertGreaterThan(evaporated, 0)
        for l in c.lobes where l.drops == 0 { XCTAssertEqual(l.spray, 0) }
    }

    // The deck's cloud keeps its spray while the deck is fed, with P2's wall
    // jet handing over or without: the jets carry none (the atomised share
    // is what reaches the clouds), so the spray in the field's primitives is
    // the lobes', to rounding, and none sits in P2's stretch (`inPlume`),
    // which nothing draws.
    func testCloudsKeepTheirSpray() throws {
        var checked = 0
        for t in [8.0, 12, 16, 20] {
            let c = GroundCloudFieldTests.cloud(to: t)
            let lobe = try XCTUnwrap(c.state(at: GroundCloudFieldTests.zero + t).lobes.first { $0.kind == .deck })
            let climb = lobe.feed.exitHeight - PadExhaust.exitHeightOnPad
            let (members, deck) = GroundCloudFieldTests.p2(climb: climb)
            for handover in [nil, GroundCloudField.WallJetHandover.p2(members, deck: deck)] {
                let f = GroundCloudFieldTests.field(c, at: t, handover: handover)
                let held = c.state(at: f.epoch).lobes.reduce(0.0) { $0 + $1.spray }
                let drawn = f.primitives.reduce(0.0) { $0 + $1.spray }
                XCTAssertEqual(drawn, held, accuracy: 1e-9 * max(held, 1), "T+\(t) s")
                XCTAssertEqual(f.inPlume.spray, 0)
                let cloud = try XCTUnwrap(f.primitives.first { $0.shape == .thermal && $0.lobe == .deck })
                if lobe.feed.spray > 0 {
                    XCTAssertGreaterThan(cloud.spray, 0, "T+\(t) s: the deck's cloud, handover \(handover != nil)")
                    XCTAssertEqual(cloud.spray, lobe.spray, accuracy: 1e-9 * lobe.spray)
                    checked += 1
                }
                for p in f.primitives where p.shape != .thermal { XCTAssertEqual(p.spray, 0, "\(p.shape)") }
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 4, "the deck fed at most of these times")
    }

    /// The spray's optical depth along a chord through the middle of `p`,
    /// and the condensate's.
    static func chord(_ f: GroundCloudField, _ p: GroundCloudField.Primitive) -> (spray: Double, condensate: Double) {
        let n = 240, dir = Vec3(0, 1, 0)
        let w = 2.6 * p.radius, a = p.origin - dir * w, ds = 2 * w / Double(n)
        var spray = 0.0, condensate = 0.0
        for i in 0..<n {
            let s = f.sample(at: a + dir * ((Double(i) + 0.5) * ds))
            spray += s.sprayExtinction * ds
            condensate += s.condensate * LaunchCloudOptics.dropletExtinction * ds
        }
        return (spray, condensate)
    }

    // The veil: the clouds near the pad hold liquid water from the start, the
    // deluge's spray, while it feeds them and for the seconds its drops last
    // after (100 µm drops in clouds tens of kelvin above the air: two or three
    // seconds). The trench's cloud is born dense, small where the exhaust first
    // meets the deluge's water: a chord's depth of about 6 at T−2.5 s, 11 m
    // across and at 415-520 K, where a fresh drop lasts half a second or more,
    // so not the step's doing. It thins within a second and a half as it grows
    // and its gas, at 650-730 K, evaporates the drops in about 225-285 ms (the
    // spray's step held to a fine step's within 10 % by
    // `testSprayStepMatchesAFineStep`): 1.0 at T−2 s, under 0.4 from T−1.5 s.
    // From T+0 s it is a faint veil, 0.13-0.19, far from opaque, which would
    // take drops of the Shuttle's 300 µm with all the water atomised (the depth
    // goes as the share times the diameter). The deck's cloud, small while the
    // deck's 50,000 gpm feed it, is deeper in its first seconds, 2-3, and keeps
    // a veil (0.05 or more) while it is fed. From the first command, printed
    // for the trench's north cloud and the deck's.
    func testTheVeil() {
        let zero = GroundCloudFieldTests.zero
        var c = GroundCloud(origin: GroundCloudFieldTests.start)
        var veil: [String: (first: Double?, last: Double?)] = [:]
        var peak: [String: (depth: Double, time: Double)] = [:], fromZero: [String: Double] = [:]
        var thinned: [String: Double] = [:]
        var lines: [String] = []
        var t = ((GroundCloudFieldTests.start - zero) * 2).rounded(.up) / 2
        while t <= 60 {
            c.advance(to: zero + t, sources: { GroundCloudFieldTests.sources(at: $0, zero: zero) },
                      air: GroundCloudFieldTests.air, deckHeight: GroundCloudFieldTests.deck,
                      siteFromEastNorth: { e, n in Vec3(n, -e, 0) })
            let f = GroundCloudFieldTests.field(c, at: t)
            var line = String(format: "T%+5.1f s:", t)
            for p in f.primitives where p.shape == .thermal && (p.lobe == .trench(1) || p.lobe == .deck) {
                let x = Self.chord(f, p), key = "\(p.lobe)"
                let opaque = x.spray >= 0.05
                var v = veil[key] ?? (nil, nil)
                if opaque, v.first == nil { v.first = t }
                if opaque { v.last = t }
                veil[key] = v
                if x.spray > (peak[key]?.depth ?? 0) { peak[key] = (x.spray, t) }
                if t >= 0 { fromZero[key] = max(fromZero[key] ?? 0, x.spray) }
                if t >= -1.5, t < 0 { thinned[key] = max(thinned[key] ?? 0, x.spray) }
                line += String(format: " %@ spray τ %.3f (D %.0f µm) condensate τ %.1f", key, x.spray,
                               p.sprayDiameter * 1e6, x.condensate)
            }
            if t.truncatingRemainder(dividingBy: 2.5) == 0 || t < 0 { lines.append(line) }
            t += 0.5
        }
        lines.forEach { print($0) }
        for (key, v) in veil.sorted(by: { $0.key < $1.key }) {
            print("the veil in \(key):", v.first.map { String(format: "T%+.1f s", $0) } ?? "never",
                  "to", v.last.map { String(format: "T%+.1f s", $0) } ?? "never",
                  peak[key].map { String(format: "(at most %.3f, at T%+.1f s;", $0.depth, $0.time) } ?? "(",
                  fromZero[key].map { String(format: "%.3f from T+0 s)", $0) } ?? ")")
        }
        let trench = veil["trench(1.0)"] ?? (nil, nil)
        XCTAssertNotNil(trench.first, "the trench's cloud holds the spray")
        XCTAssertLessThan(trench.first ?? .infinity, 1, "from the start")
        XCTAssertGreaterThan(trench.last ?? -.infinity, 20, "while the deluge feeds it")
        XCTAssertLessThan(trench.last ?? .infinity, 30, "and its drops' seconds after")
        XCTAssertLessThan(fromZero["trench(1.0)"] ?? .infinity, 0.5, "faint once it has grown")
        XCTAssert((2...10).contains(peak["trench(1.0)"]?.depth ?? 0), "dense at its birth")
        XCTAssertLessThan(peak["trench(1.0)"]?.time ?? 0, -2, "born when the exhaust first reaches the trench")
        XCTAssertLessThan(thinned["trench(1.0)"] ?? .infinity, 0.5, "thinned within a second and a half")
        let deck = veil["deck"] ?? (nil, nil)
        XCTAssertNotNil(deck.first, "the deck's cloud holds the spray")
        XCTAssert((4...10).contains(deck.first ?? 0), "once the jets meet the deck")
        XCTAssertGreaterThan(peak["deck"]?.depth ?? 0, 1, "deeper while it is small")
        XCTAssertLessThan(deck.last ?? .infinity, 30, "gone once the deck's feed ends")
    }
}
