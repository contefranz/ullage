import XCTest
import OrbitCore
@testable import OrbitScene

/// LR5's two-stream tabulated for the plumes' march (`SmokeStreamsTable`):
/// the table against `SmokeScattering.streams` between its points, and the
/// source it gives against `SmokeScattering.source`, the trail's and the
/// launch cloud's, for the kerosene smoke's asymmetry.
final class SmokeStreamsTableTests: XCTestCase {
    static let table = SmokeStreamsTable(asymmetry: PlumeLook.Optics.phaseG(.kerosene))

    /// Off the table's points (depths to 40 either way, albedos to 0.95):
    /// the diffuse downward and the upward flux, per unit flux in, within
    /// 0.01 of the streams' (0.006 measured, at albedo 0.94).
    func testTableHoldsTheStreams() {
        var state: UInt32 = 3
        var worst = 0.0, at = ""
        for _ in 0..<4_000 {
            let t = 40 * pow(ParticleRandom.uniform(&state), 2.5), u = 40 * pow(ParticleRandom.uniform(&state), 2.5)
            let w = 0.95 * ParticleRandom.uniform(&state)
            let exact = SmokeScattering.streams(depth: t, column: t + u, albedo: w, asymmetry: Self.table.asymmetry)
            let got = Self.table.sample(depth: t, below: u, albedo: w)
            let e = max(abs(got.down - max(exact.down - exp(-t), 0)), abs(got.up - exact.up))
            if e > worst { worst = e; at = String(format: "t %.2f u %.2f w %.2f", t, u, w) }
        }
        print(String(format: "SmokeStreamsTableTests: the table within %.4f of the streams (worst at %@)", worst, at))
        XCTAssertLessThan(worst, 0.01)
    }

    /// The source the march takes from the table against LR5's own, over
    /// lights and columns at random (the Sun and the ambient's two sides
    /// unequal, the view anywhere, columns to 30 deep), the kerosene
    /// smoke's albedos (soot 0.25 to its condensate 0.8): within 2 % of
    /// the source (1.4 % measured), or of a tenth of its brightest light
    /// where it is darker; and thin, exactly the single scattering.
    func testSourceIsSmokeScatterings() {
        var state: UInt32 = 11
        var worst = 0.0
        for _ in 0..<2_000 {
            func r() -> Double { ParticleRandom.uniform(&state) }
            let sunDepth = 30 * pow(r(), 2), sunChord = sunDepth + 30 * pow(r(), 2)
            let chord = 30 * pow(r(), 2), depth = chord * r()
            let sun = Spectrum3(1e5, 1.05e5, 1.1e5) * r(), ambient = Spectrum3(2e3, 3e3, 5e3) * (0.2 + r())
            let light = SmokeScattering.Light(sun: sun, ambient: ambient, ambientUp: ambient * (0.5 + r()),
                                              ambientDown: ambient * (0.1 + 0.5 * r()), cosView: 2 * r() - 1,
                                              cosAxis: 2 * r() - 1, sunDepth: sunDepth, sunChord: sunChord,
                                              ambientDepth: depth, ambientChord: chord)
            let w = 0.25 + 0.55 * r()
            let exact = SmokeScattering.source(albedo: Spectrum3(w, w, w), asymmetry: Self.table.asymmetry, light: light)
            let got = Self.table.source(albedo: w, light: light)
            let scale = w * max(sun.g, ambient.g)
            worst = max(worst, abs(got.g - exact.g) / max(exact.g, 0.1 * scale))
        }
        print(String(format: "SmokeStreamsTableTests: the source within %.4f of SmokeScattering's", worst))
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
