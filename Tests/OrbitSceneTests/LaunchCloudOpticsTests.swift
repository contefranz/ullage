import Foundation
import XCTest
import OrbitCore
@testable import OrbitScene

/// The launch cloud's optics (`LaunchCloudOptics`) and moist air
/// (`MoistAir`): the two-stream is C2's where the medium does not absorb,
/// conserves energy where it does; saturation over water is IAPWS-95's; the
/// adjustment conserves water and heat.
final class LaunchCloudOpticsTests: XCTestCase {
    // The two-stream is LR5's shared one (`SmokeScattering.streams`), and at
    // albedo 1 C2's (Bohren's, `CloudLighting.streams`), at every depth of
    // slabs from thin to very thick, its reflectance C1's slab reflectance.
    func testTwoStreamIsC2sAtAlbedoOne() {
        let c2 = CloudLighting()
        for tau in [0.0, 0.01, 0.5, 3, 30, 300, 3_000] {
            for f in [0.0, 0.1, 0.5, 0.9, 1] {
                let a = LaunchCloudOptics.streams(depth: f * tau, column: tau, albedo: 1, asymmetry: c2.asymmetry)
                let b = c2.streams(depth: f * tau, column: tau)
                XCTAssertEqual(a.down, b.down, accuracy: 1e-12, "τ \(tau), t \(f * tau)")
                XCTAssertEqual(a.up, b.up, accuracy: 1e-12, "τ \(tau), t \(f * tau)")
                let shared = SmokeScattering.streams(depth: f * tau, column: tau, albedo: 0.6, asymmetry: 0.5)
                let own = LaunchCloudOptics.streams(depth: f * tau, column: tau, albedo: 0.6, asymmetry: 0.5)
                XCTAssertEqual(own.down, shared.down)
                XCTAssertEqual(own.up, shared.up)
            }
            let slab = LaunchCloudOptics.slab(column: tau, albedo: 1, asymmetry: c2.asymmetry)
            XCTAssertEqual(slab.reflectance, CloudOptics.slabReflectance(opticalDepth: tau, asymmetry: c2.asymmetry),
                           accuracy: 1e-12)
            XCTAssertEqual(slab.reflectance + slab.transmittance, 1, accuracy: 1e-12, "no absorption")
        }
    }

    // Absorbing (soot), the slab conserves energy: what enters its top less
    // what leaves it, up through the top and down through the bottom, is
    // what it absorbs, the beam's (1 − ω) e^(−t) and the diffuse streams' D
    // (1 − ω) at the diffusivity D = 5/3, integrated over the depth.
    func testTwoStreamConservesEnergyWhenAbsorbing() {
        for (omega, g) in [(0.99, 0.85), (0.72, 0.8), (0.2, 0.4)] {
            for tau in [0.3, 4.0, 40] {
                let s = LaunchCloudOptics.slab(column: tau, albedo: omega, asymmetry: g)
                let n = 20_000, dt = tau / Double(n)
                var absorbed = 0.0
                for i in 0..<n {
                    let t = (Double(i) + 0.5) * dt
                    let f = LaunchCloudOptics.streams(depth: t, column: tau, albedo: omega, asymmetry: g)
                    absorbed += (1 - omega) * (exp(-t) + SmokeScattering.diffusivity * (f.down - exp(-t) + f.up)) * dt
                }
                XCTAssertEqual(1 - s.reflectance - s.transmittance, absorbed, accuracy: 1e-6, "ω \(omega), τ \(tau)")
                XCTAssertLessThan(s.reflectance + s.transmittance, 1)
            }
        }
    }

    // The medium's optics from its mass: droplets of 10 µm at 150 m²/kg
    // (3 Q / 4 ρ r), soot absorbing 7.5 m²/g at 0.25 albedo (10 m²/g of
    // extinction); a cloud of water alone scatters as C2's.
    func testOpticsFromMass() {
        XCTAssertEqual(LaunchCloudOptics.dropletExtinction, 150, accuracy: 1e-9)
        let water = LaunchCloudOptics.optics(.init(condensate: 1e-3, soot: 0, temperature: 300))
        XCTAssertEqual(water.extinction, 0.15, accuracy: 1e-12)
        XCTAssertEqual(water.albedo, 1)
        XCTAssertEqual(water.asymmetry, CloudLighting().asymmetry)
        let soot = LaunchCloudOptics.optics(.init(condensate: 0, soot: 1e-5, temperature: 300))
        XCTAssertEqual(soot.extinction, 0.1, accuracy: 1e-12)
        XCTAssertEqual(soot.absorption, 0.075, accuracy: 1e-12, "Bond and Bergstrom's 7.5 m²/g")
        XCTAssertEqual(soot.albedo, 0.25, accuracy: 1e-12)
        // Mixed: the albedo is the extinctions' weighting.
        let both = LaunchCloudOptics.optics(.init(condensate: 1e-3, soot: 1e-5, temperature: 300))
        XCTAssertEqual(both.albedo, (0.15 + 0.25 * 0.1) / 0.25, accuracy: 1e-12)
        XCTAssertEqual(LaunchCloudOptics.phase(0.3, dropletShare: 1), LaunchCloudOptics.dropletPhase.phase(0.3))
        // The phase integrates to one over the sphere (μ = 1 − 2u², to
        // resolve the droplets' diffraction peak).
        var sum = 0.0
        let n = 40_000
        for i in 0..<n {
            let u = (Double(i) + 0.5) / Double(n)
            sum += LaunchCloudOptics.phase(1 - 2 * u * u, dropletShare: 0.6) * 2 * .pi * 4 * u / Double(n)
        }
        XCTAssertEqual(sum, 1, accuracy: 2e-3)
        // Cold soot gives off nothing; hot soot its absorption's blackbody.
        XCTAssertEqual(LaunchCloudOptics.emission(.init(condensate: 0, soot: 1e-5, temperature: 290)).luminance, 0)
        XCTAssertGreaterThan(LaunchCloudOptics.emission(.init(condensate: 0, soot: 1e-5, temperature: 1_200)).luminance, 0)
    }

    // A puff carries the deluge's spray as well as its soot and condensate
    // (sprite v2 with #115's `SprayDrops`): the spray's geometric
    // cross-section, 3/(ρ_w D) a kilogram, added to the rest and counted
    // with the droplets in the share that scatters.
    func testPuffCarriesTheSpray() {
        let puff = LaunchCloudOptics.puff(condensate: 1e-3, soot: 1e-5, spray: 0.3)
        XCTAssertEqual(puff.crossSection, 0.15 + 0.1 + 0.3, accuracy: 1e-12)
        XCTAssertEqual(puff.dropletShare, 0.45 / 0.55, accuracy: 1e-12)
        XCTAssertEqual(LaunchCloudOptics.puff(condensate: 1e-3, soot: 1e-5).crossSection, 0.25, accuracy: 1e-12)
        let air = (rho: 1.17, temperature: 300.0, pressure: 101_325.0, humidity: 0.01)
        let dry = GroundCloudField.carried(exhaust: 0, water: 0, smoke: 0, soot: 1e-5, heat: 0, volume: 1, ambient: air)
        let wet = GroundCloudField.carried(exhaust: 0, water: 0, smoke: 0, soot: 1e-5, heat: 0, spray: 0.02,
                                           sprayDiameter: 100e-6, volume: 1, ambient: air)
        let spray = 0.02 * 3 / (SprayDrops.waterDensity * 100e-6)
        XCTAssertEqual(wet.crossSection - dry.crossSection, spray, accuracy: 1e-12)
        XCTAssertEqual(wet.dropletShare, (wet.crossSection - dry.crossSection * (1 - dry.dropletShare))
                       / wet.crossSection, accuracy: 1e-12)
    }

    // The soot is LR5's one model (decision 12, `KeroseneSoot`): what the
    // afterburning leaves of the exit's soot at the air's pressure, 0.0145 %
    // of the exhaust at sea level at the default exit, the frame's exit soot
    // switching it; the medium's extinction Bond and Bergstrom's 7.5 m²/g of
    // absorption at P2's albedo 0.25 (10 m²/g).
    func testSootIsKeroseneSoots() {
        XCTAssertEqual(LaunchCloudOptics.sootExtinction, 7_500 / 0.75, accuracy: 1e-9)
        XCTAssertEqual(LaunchCloudOptics.sootAlbedo, PlumeLook.Optics.sootAlbedo)
        for p in [101_325.0, 95_000, 50_000] {
            XCTAssertEqual(LaunchCloudOptics.sootYield(pressure: p), KeroseneSoot.surviving(pressure: p))
            XCTAssertEqual(LaunchCloudOptics.sootYield(pressure: p, exit: 0.00385),
                           KeroseneSoot.surviving(pressure: p, exit: 0.00385))
        }
        XCTAssertEqual(LaunchCloudOptics.seaLevelSootYield * 100, 0.0145, accuracy: 0.0005)
        // The sources carry it into the clouds' soot.
        var s = GroundCloud.Sources(exhaust: LiftoffRise.flow, thrust: LiftoffRise.thrust, trench: 1, deck: 0,
                                    trenchWater: 0, deckWater: 0)
        s.soot = 3e-4
        let f = GroundCloud.side(s, density: 1.17, ambient: 300)
        XCTAssertEqual(f.soot, 3e-4 * f.exhaust, accuracy: 1e-12)
    }

    // Saturation over water is IAPWS-95's (its Table 8's check values and
    // the normal boiling point), within 0.01 %; below the triple point
    // Murphy and Koop's, continuous at it.
    func testSaturationPressureIsIAPWS95s() {
        for (t, p) in [(275.0, 698.451_167), (450, 932_203.564), (625, 16_908_269.3), (373.124, 101_325)] {
            XCTAssertEqual(MoistAir.saturationPressure(t), p, accuracy: 1e-4 * p, "\(t) K")
        }
        let below = MoistAir.saturationPressure(273.16 - 1e-9), above = MoistAir.saturationPressure(273.16)
        XCTAssertEqual(below, above, accuracy: 1e-6 * above)
        XCTAssertEqual(above, 611.657, accuracy: 0.01)
    }

    // The adjustment conserves the water and the heat: the condensate's
    // latent heat is the warming, c_p (T − T*) = L(T) q_c, and the vapour
    // left is saturated; an unsaturated mixture is left as it is.
    func testAdjustmentConservesWaterAndHeat() {
        for (t, qt, p) in [(300.0, 0.03, 101_325.0), (290, 0.02, 85_000), (285, 0.012, 80_000), (310, 0.06, 101_325)] {
            let a = MoistAir.adjust(temperature: t, water: qt, pressure: p)
            XCTAssertGreaterThan(a.condensate, 0)
            XCTAssertEqual(MoistAir.specificHeat * (a.temperature - t), MoistAir.latentHeat(a.temperature) * a.condensate,
                           accuracy: 1e-6)
            XCTAssertEqual(qt - a.condensate, MoistAir.saturationHumidity(a.temperature, pressure: p), accuracy: 1e-12)
        }
        let dry = MoistAir.adjust(temperature: 300, water: 0.01, pressure: 101_325)
        XCTAssertEqual(dry.temperature, 300)
        XCTAssertEqual(dry.condensate, 0)
    }
}
