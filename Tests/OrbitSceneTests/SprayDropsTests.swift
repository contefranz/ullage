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
    // (Gunn and Kinzer) while its squared diameter falls at Rogers and Yau's
    // rate, ventilated: it is gone within 3.048 m. And the d²-law: at a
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

    // The veil: the clouds near the pad hold liquid water from the start,
    // the deluge's spray, while it feeds them and for the seconds its drops
    // last after (100 µm drops in clouds tens of kelvin above the air: two
    // or three seconds). A faint veil: a chord's depth of 0.05 or more
    // through the trench's cloud from its first second; about 0.1, far from
    // opaque, which would take drops of the Shuttle's 300 µm with all the
    // water atomised (the depth goes as the share times the diameter).
    // Printed for the trench's north cloud and the deck's.
    func testTheVeil() {
        let zero = GroundCloudFieldTests.zero
        var c = GroundCloud(origin: GroundCloudFieldTests.start)
        var veil: [String: (first: Double?, last: Double?)] = [:]
        var lines: [String] = []
        var t = -2.0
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
                line += String(format: " %@ spray τ %.1f (D %.0f µm) condensate τ %.1f", key, x.spray,
                               p.sprayDiameter * 1e6, x.condensate)
            }
            if t.truncatingRemainder(dividingBy: 2.5) == 0 { lines.append(line) }
            t += 0.5
        }
        lines.forEach { print($0) }
        for (key, v) in veil.sorted(by: { $0.key < $1.key }) {
            print("the veil in \(key):", v.first.map { String(format: "T%+.1f s", $0) } ?? "never",
                  "to", v.last.map { String(format: "T%+.1f s", $0) } ?? "never")
        }
        let trench = veil["trench(1.0)"] ?? (nil, nil)
        XCTAssertNotNil(trench.first, "the trench's cloud holds the spray")
        XCTAssertLessThan(trench.first ?? .infinity, 1, "from the start")
        XCTAssertGreaterThan(trench.last ?? -.infinity, 20, "while the deluge feeds it")
        XCTAssertLessThan(trench.last ?? .infinity, 30, "and its drops' seconds after")
    }
}
