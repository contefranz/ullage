import Foundation
import XCTest
import OrbitCore
@testable import OrbitScene

/// Sprite v2 (`GaussianSprite`): a puff as an isotropic Gaussian medium,
/// its optical depth from what it carries.
final class GaussianSpriteTests: XCTestCase {
    // Its cross-section is kept as it grows, so the column through its
    // centre falls as (r0/r)², P3's billboard's law; a material's optical
    // depth at the spawn radius is that column. Its radius, 3σ, holds 97 %
    // of its mass.
    func testCrossSectionIsKeptAsItGrows() {
        let k = GaussianSprite.crossSection(opticalDepth: 30, radius: 2)
        XCTAssertEqual(GaussianSprite.centreDepth(crossSection: k, radius: 2), 30, accuracy: 1e-12)
        XCTAssertEqual(GaussianSprite.centreDepth(crossSection: k, radius: 5), 30 * 4.0 / 25, accuracy: 1e-12)
        let s = GaussianSprite.sigma(radius: 1)
        let n = 100_000, h = 1.0 / Double(n)
        var inside = 0.0
        for i in 0..<n {
            let x = (Double(i) + 0.5) * h
            inside += 4 * Double.pi * x * x * exp(-x * x / (2 * s * s)) / pow(2 * Double.pi * s * s, 1.5) * h
        }
        XCTAssertEqual(inside, 0.9707, accuracy: 1e-4)
    }

    // It is LR5's medium: its cross-section is the medium's, and a ray's
    // depth through it is the closed form K/(2πσ²) e^(−b²/2σ²) at impact b.
    func testItIsTheSharedMedium() {
        let k = 37.0, r = 3.0
        let g = GaussianSprite.medium(centre: Vec3(10, -4, 2), radius: r, crossSection: k,
                                      albedo: Spectrum3(0.5, 0.5, 0.5), asymmetry: 0.4)
        XCTAssertEqual(g.extinctionCrossSection, k, accuracy: 1e-12 * k)
        for b in [0.0, 0.4, 1.1, 2.5] {
            let d = Vec3(0.3, 0.9, -0.2).normalized
            let across = d.cross(Vec3(0, 0, 1)).normalized
            let o = g.centre + across * b - d * 40
            let ray = g.ray(origin: o, direction: d)
            XCTAssertEqual(ray.total, GaussianSprite.column(crossSection: k, radius: r, impact: b),
                           accuracy: 1e-9 * ray.total, "b \(b) m")
            // The half in front of its centre.
            XCTAssertEqual(ray.depth(from: -1e6, to: 40), 0.5 * ray.total, accuracy: 1e-6 * ray.total)
        }
    }

    // Its quad reaches out to where its column falls to 0.01, softened to
    // nothing over its last 15 %: at least its 3σ, at most twice its radius.
    func testExtentHoldsAllButAHundredth() {
        let r = 2.0, s = GaussianSprite.sigma(radius: r)
        for tau in [0.001, 0.5, 3, 30, 190, 1e5] {
            let e = GaussianSprite.extent(centreDepth: tau, radius: r)
            let k = tau * 2 * Double.pi * s * s
            XCTAssertGreaterThanOrEqual(e, 3 * s - 1e-12)
            XCTAssertLessThanOrEqual(e, GaussianSprite.maximumExtent * r + 1e-12)
            if e < GaussianSprite.maximumExtent * r, e > 3 * s {
                XCTAssertEqual(GaussianSprite.column(crossSection: k, radius: r, impact: e), GaussianSprite.edgeDepth,
                               accuracy: 1e-9, "τ \(tau)")
            }
            // Drawn, softened to nothing at its edge, the Gaussian's inside.
            XCTAssertEqual(GaussianSprite.drawnColumn(crossSection: k, radius: r, impact: e * (1 - 1e-9)), 0,
                           accuracy: 1e-6 * tau)
            XCTAssertEqual(GaussianSprite.drawnColumn(crossSection: k, radius: r, impact: 0.8 * e),
                           GaussianSprite.column(crossSection: k, radius: r, impact: 0.8 * e), accuracy: 1e-12)
        }
        XCTAssertEqual(GaussianSprite.extent(centreDepth: 190, radius: r) / r, 1.48, accuracy: 0.01)
    }

    // Its albedo and asymmetry with a share of droplets are the medium's
    // (`LaunchCloudOptics.optics`) for the same soot and condensate.
    func testOpticsAreTheMediums() {
        var m = ParticleMaterial(name: "test", renderClass: .smoke)
        m.sprite = .gaussian
        m.albedo = ParticleColor(gray: LaunchCloudOptics.sootAlbedo)
        m.phaseG = LaunchCloudOptics.sootAsymmetry
        m.dropletAlbedo = 1
        m.dropletPhaseG = LaunchCloudOptics.dropletAsymmetry
        for (condensate, soot) in [(0.0, 1e-3), (1e-2, 1e-3), (1.0, 1e-4), (1.0, 0)] {
            let puff = LaunchCloudOptics.puff(condensate: condensate, soot: soot)
            let medium = LaunchCloudOptics.optics(.init(condensate: condensate, soot: soot, temperature: 290))
            XCTAssertEqual(puff.crossSection, medium.extinction, accuracy: 1e-12)
            let o = GaussianSprite.optics(m, dropletShare: puff.dropletShare)
            XCTAssertEqual(o.albedo.g, medium.albedo, accuracy: 1e-12)
            XCTAssertEqual(o.asymmetry, medium.asymmetry, accuracy: 1e-12)
        }
        XCTAssertEqual(GaussianSprite.shareCode(0.5), 128)
        XCTAssertEqual(GaussianSprite.shareCode(2), 255)
    }

    // What the pad's puffs carry is the medium's: a trench jet at full
    // thrust, hot, carries its soot alone; once the deluge takes all its
    // heat (a trench share the climb has cut to 0.5 %: half the deluge's
    // water boils, the other half atomised into spray, which the jets do
    // not carry), the steam condenses as it mixes and the droplets
    // dominate.
    func testPuffsCarryTheMediumsContent() {
        let air = (rho: 1.17, temperature: 302.0, pressure: 101_900.0, humidity: 0.0185)
        let hot = GroundCloud.side(GroundCloud.Sources(exhaust: LiftoffRise.flow, thrust: LiftoffRise.thrust, trench: 1,
                                                       deck: 0, trenchWater: 505, deckWater: 0),
                                   density: air.rho, ambient: air.temperature)
        let volume = GroundCloud.jetVolume * hot.momentum.squareRoot() * GroundCloud.exitDistance
        let dry = LaunchEffects.puffs(hot, volume: volume, rate: 100, ambient: air)
        XCTAssertEqual(dry.1, 0, "no droplets in the hot jet")
        XCTAssertEqual(dry.0 * 100, LaunchCloudOptics.sootExtinction * hot.soot, accuracy: 1e-9 * dry.0 * 100)
        let wet = GroundCloud.side(GroundCloud.Sources(exhaust: LiftoffRise.flow, thrust: LiftoffRise.thrust, trench: 0.005,
                                                       deck: 0, trenchWater: 505, deckWater: 0),
                                   density: air.rho, ambient: air.temperature)
        XCTAssertEqual(wet.heat, 0)
        let small = GroundCloud.jetVolume * wet.momentum.squareRoot() * GroundCloud.exitDistance
        let steam = LaunchEffects.puffs(wet, volume: small, rate: 100, ambient: air)
        print(String(format: "a trench puff: hot %.0f m² (droplets %.2f), the deluge's steam %.0f m² (droplets %.2f)",
                     dry.0, dry.1, steam.0, steam.1))
        XCTAssertGreaterThan(steam.1, 0.9)
    }
}
