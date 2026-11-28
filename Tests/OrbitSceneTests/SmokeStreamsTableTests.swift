import XCTest
import OrbitCore
@testable import OrbitScene

/// LR5's two-stream tabulated for the plumes' march (`SmokeStreamsTable`):
/// the table against `SmokeScattering.streams` between its points, and the
/// source it gives against `SmokeScattering.source`, the trail's and the
/// launch cloud's, for the kerosene smoke's asymmetry.
final class SmokeStreamsTableTests: XCTestCase {
    static let table = SmokeStreamsTable(asymmetry: PlumeLook.Optics.phaseG(.kerosene))

    /// Off the table's points (depths to 40 either way, and the shaded
    /// side: 4-14 deep, under 1 from the far side), albedos to 0.95 (the
    /// kerosene smoke's are 0.25-0.8): the diffuse downward and the upward
    /// flux per unit flux in, from 0.2 the relative error floored at a
    /// thousandth of the flux in (2.6 % measured, where a thin column's lit
    /// face has a thousandth), and the absolute error at any of them (0.006).
    func testTableHoldsTheStreams() {
        // Its values fit RG16Float's (under 65,504, and well inside it).
        let largest = Self.table.values.max() ?? 0
        print(String(format: "SmokeStreamsTableTests: the table's largest value %.1f", largest))
        XCTAssertLessThan(largest, 1e4)
        XCTAssertTrue(Self.table.values.allSatisfy { $0.isFinite && $0 >= 0 })
        var state: UInt32 = 3
        var worst = 0.0, worstAbsolute = 0.0, at = ""
        for k in 0..<20_000 {
            let shaded = k % 2 == 1
            let t = shaded ? 4 + 10 * ParticleRandom.uniform(&state) : 40 * pow(ParticleRandom.uniform(&state), 2.5)
            let u = shaded ? ParticleRandom.uniform(&state) : 40 * pow(ParticleRandom.uniform(&state), 2.5)
            let w = 0.95 * ParticleRandom.uniform(&state)
            let exact = SmokeScattering.streams(depth: t, column: t + u, albedo: w, asymmetry: Self.table.asymmetry)
            let got = Self.table.sample(depth: t, below: u, albedo: w)
            let down = max(exact.down - exp(-t), 0)
            worstAbsolute = max(worstAbsolute, abs(got.down - down), abs(got.up - exact.up))
            guard w >= 0.2 else { continue }
            let e = max(abs(got.down - down) / max(down, 1e-3), abs(got.up - exact.up) / max(exact.up, 1e-3))
            if e > worst { worst = e; at = String(format: "t %.2f u %.2f w %.2f (down %.4f up %.4f)", t, u, w, down, exact.up) }
        }
        print(String(format: "SmokeStreamsTableTests: the table within %.4f of the streams (worst at %@), %.5f of the "
                     + "flux in at any albedo", worst, at, worstAbsolute))
        XCTAssertLessThan(worst, 0.03)
        XCTAssertLessThan(worstAbsolute, 0.01)
    }

    /// The source the march takes from the table against LR5's own, over
    /// lights and columns at random (the Sun and the ambient's two sides
    /// unequal, the view anywhere, columns to 30 deep) and on the shaded
    /// side (the Sun 4-14 deep, less than 1 from the far side), the kerosene
    /// smoke's albedos (soot 0.25 to its condensate 0.8): the relative
    /// error, floored at a thousandth of the brightest light (w times the
    /// Sun's or the ambient's) where the source is darker still, within 2 %
    /// (1.7 % measured, on the shaded side too).
    func testSourceIsSmokeScatterings() {
        var state: UInt32 = 11
        var worst = 0.0, worstShaded = 0.0, at = ""
        for k in 0..<20_000 {
            func r() -> Double { ParticleRandom.uniform(&state) }
            let shaded = k % 2 == 1
            let sunDepth = shaded ? 4 + 10 * r() : 30 * pow(r(), 2)
            let sunChord = sunDepth + (shaded ? r() : 30 * pow(r(), 2))
            let chord = 30 * pow(r(), 2), depth = chord * r()
            let sun = Spectrum3(1e5, 1.05e5, 1.1e5) * r(), ambient = Spectrum3(2e3, 3e3, 5e3) * (0.2 + r())
            let light = SmokeScattering.Light(sun: sun, ambient: ambient, ambientUp: ambient * (0.5 + r()),
                                              ambientDown: ambient * (0.1 + 0.5 * r()), cosView: 2 * r() - 1,
                                              cosAxis: 2 * r() - 1, sunDepth: sunDepth, sunChord: sunChord,
                                              ambientDepth: depth, ambientChord: chord)
            let w = shaded ? 0.5 + 0.3 * r() : 0.25 + 0.55 * r()
            let exact = SmokeScattering.source(albedo: Spectrum3(w, w, w), asymmetry: Self.table.asymmetry, light: light)
            let got = Self.table.source(albedo: w, light: light)
            let e = abs(got.g - exact.g) / max(exact.g, 1e-3 * w * max(sun.g, ambient.g))
            if shaded { worstShaded = max(worstShaded, e) }
            if e > worst { worst = e; at = String(format: "sun %.1f/%.1f amb %.1f/%.1f w %.2f", sunDepth, sunChord, depth, chord, w) }
        }
        print(String(format: "SmokeStreamsTableTests: the source within %.4f of SmokeScattering's (%@), the shaded side's %.4f",
                     worst, at, worstShaded))
        XCTAssertLessThan(worst, 0.02)
        // Thin: the single scattering of the Sun and the ambient.
        let thin = SmokeScattering.Light(sun: Spectrum3(1e5, 1e5, 1e5), ambient: Spectrum3(3e3, 3e3, 3e3),
                                         ambientUp: Spectrum3(4e3, 4e3, 4e3), ambientDown: Spectrum3(1e3, 1e3, 1e3),
                                         cosView: 0.3, cosAxis: -0.4, sunDepth: 0, sunChord: 0, ambientDepth: 0,
                                         ambientChord: 0)
        let single = 0.5 * (1e5 * CloudPhase.henyeyGreenstein(0.3, g: Self.table.asymmetry) + 3e3)
        XCTAssertEqual(Self.table.source(albedo: 0.5, light: thin).g, single, accuracy: 1e-9 * single)
    }
}
