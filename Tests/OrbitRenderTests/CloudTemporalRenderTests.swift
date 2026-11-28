import Foundation
import Metal
import XCTest
import OrbitCore
import OrbitScene
@testable import OrbitRender

/// LR2 PR1 (docs/m16/look-round-2.md §3): the clouds' temporal sampling on
/// the GPU. The march's samples keep their jitter through its skips (no
/// lattice of heights); a settled frame converges on the clouds' mean over
/// many jitters; a flown chase keeps its history and its edges; the drawn
/// cover is still the weather's.
@MainActor
final class CloudTemporalRenderTests: XCTestCase {
    static var snapper: SnapshotRenderer?

    func snapper() throws -> SnapshotRenderer {
        if let s = Self.snapper { return s }
        let s = try SnapshotRenderer(device: try XCTUnwrap(RenderDevice.shared))
        Self.snapper = s
        return s
    }

    /// A renderer with the default passes and a capture after them.
    func renderer(_ settings: RenderSettings, weather: CloudWeather? = nil)
        throws -> (SceneRenderer, CloudRenderTests.Capture) {
        let s = try snapper()
        let capture = CloudRenderTests.Capture()
        capture.ids = [.cloudLayer, .cloudDepth, CloudPass.marchColor, CloudPass.marchDepth]
        let r = try SceneRenderer(device: s.device, outputFormat: .bgra8Unorm_srgb,
                                  passes: SceneRenderer.defaultPasses(loadsUserTextures: false) + [capture],
                                  plan: HDRTargetPlan(outputFormat: .bgra8Unorm_srgb, sampleCount: 4))
        r.setStars(s.stars)
        r.settings = settings
        if let weather { (r.graph.pass(named: "Clouds") as? CloudPass)?.weatherOverride = weather }
        XCTAssertEqual(r.failures.filter { $0.key.contains("Cloud") }, [:])
        return (r, capture)
    }

    /// The cumulus of a look-dev weather sample (one uniform weather: low
    /// cover 0.4, base 1,000 m, top 2,500 m; the noise's clouds at C1's
    /// extinction) seen from the pad, the clouds alone (R6's backdrop, no
    /// air), marched everywhere.
    static func cumulusShot(width: Int = 320, height: Int = 200, yaw: Double = -60, pitch: Double = -12,
                            fov: Double = 40) -> SnapshotSpec.Shot {
        var shot = SnapshotSpec.Shot(name: "c2-cumulus", scenario: "as506-first-motion",
                                     camera: SnapshotSpec.CameraSpec(yaw: yaw, pitch: pitch, distance: 300, fov: fov))
        shot.width = width
        shot.height = height
        shot.showOrbit = false
        shot.settings.cloud.lookDev = CloudSettings.LookDevSlab(cover: 0.4, base: 1_000, thickness: 1_500, field: true)
        shot.settings.cloud.regime = "march"
        shot.settings.transparency.testBackdrop = true
        shot.settings.atmosphere.enabled = false
        shot.settings.particle.quality = .off
        shot.settings.post.exposure.mode = .manual
        shot.settings.post.exposure.ev100 = 14
        return shot
    }

    /// The look-dev weather sample owes nothing to the weather the settings
    /// name: its winds are calm (the detail's curl frame took its axes from
    /// the wind at the camera, so the hard goldens changed with the
    /// gitignored ERA5 fields).
    func testLookDevWeatherIsTheSameUnderAnyWeather() throws {
        var a = Self.cumulusShot(width: 160, height: 100), b = a
        a.settings.cloud.weather = "apollo11"
        b.settings.cloud.weather = "random"
        b.settings.cloud.seed = 7
        let (ca, _) = try still(a, frames: 5), (cb, _) = try still(b, frames: 5)
        let va = try XCTUnwrap(ca.values(.cloudLayer)).texels, vb = try XCTUnwrap(cb.values(.cloudLayer)).texels
        XCTAssertGreaterThan(va.filter { $0[3] > 0.5 }.count, va.count / 20, "clouds in view")
        XCTAssertEqual(va, vb)
    }

    /// Renders `frames` frames of a still shot (the history accumulating
    /// after a first, reset one), returning the capture's values of the
    /// last.
    func still(_ shot: SnapshotSpec.Shot, frames: Int, settings: RenderSettings? = nil, weather: CloudWeather? = nil,
               firstIndex: Int = 1) throws -> (CloudRenderTests.Capture, SceneRenderer) {
        let s = try snapper()
        let prepared = try shot.prepare(system: s.system)
        let (r, capture) = try renderer(settings ?? shot.settings, weather: weather)
        let target = try XCTUnwrap(OffscreenTarget(device: s.device, width: shot.width, height: shot.height))
        var scene = shot.scene(prepared)
        for k in 0..<frames {
            scene.clock.frameIndex = firstIndex + k
            scene.clock.temporalReset = k == 0
            let cb = try XCTUnwrap(r.renderAndWait(scene, into: target))
            XCTAssertNil(cb.error)
        }
        return (capture, r)
    }

    /// No lattice of heights: a thin deck (60 m) seen from under it, each
    /// ray's first sample in the deck is a jittered fraction of the march's
    /// step through it (5 m of height) above its base, so the phases are
    /// uniform over the texels (their mean resultant 0.05). Landed without
    /// the jitter, 25 m under the base, every ray stepped on from one height:
    /// a resultant of 0.86, terraces on the clouds' sides.
    func testNoAltitudeLattice() throws {
        var shot = Self.cumulusShot(pitch: -20, fov: 60)
        shot.settings.cloud.lookDev = CloudSettings.LookDevSlab(cover: 1, opticalDepth: 1, base: 1_000, thickness: 60)
        shot.settings.cloud.reprojection = false
        let (c, r) = try still(shot, frames: 1)
        let report = try XCTUnwrap((r.graph.pass(named: "Clouds") as? CloudPass)?.lastFrame)
        XCTAssertTrue(report.drawn)
        let d = try XCTUnwrap(c.values(CloudPass.marchDepth))
        let step = 60.0 / 12
        var sx = 0.0, sy = 0.0, n = 0
        for t in d.texels where t[3] >= 0 && t[3] <= 60 {
            let a = 2 * Double.pi * (t[3] / step).truncatingRemainder(dividingBy: 1)
            sx += cos(a)
            sy += sin(a)
            n += 1
        }
        XCTAssertGreaterThan(n, d.texels.count / 3, "the deck fills the view's upper part")
        let resultant = (sx * sx + sy * sy).squareRoot() / Double(max(n, 1))
        print(String(format: "LATTICE first samples' phase in the deck's 5 m steps: resultant %.3f over %d rays", resultant, n))
        XCTAssertLessThan(resultant, 0.1, "the first samples' heights are spread over the step")
    }

    /// A settled frame (64 frames before it, the camera still: each texel
    /// marched 16 times, one cycle of its Halton points) is within 2 % of
    /// the clouds' mean over 256 jitters (fresh frames, every texel marched
    /// through its own Halton point and jitter each frame), over 8 × 8
    /// texels (16 × 16 pixels), and within 1 % over the view: the history
    /// converges on the same mean, not on a biased one. A texel alone keeps
    /// the noise of its samples (about 5 %, printed).
    func testSettledFrameMatchesTheJitterMean() throws {
        let shot = Self.cumulusShot()
        let settle = 64
        let (settled, _) = try still(shot, frames: 1 + settle)
        let a = try XCTUnwrap(settled.values(.cloudLayer))
        var fresh = shot.settings
        fresh.cloud.reprojection = false
        let s = try snapper()
        let prepared = try shot.prepare(system: s.system)
        let (r, capture) = try renderer(fresh)
        // Fresh frames take no sub-texel point in the app (they never
        // accumulate); the reference's do, explicitly.
        (r.graph.pass(named: "Clouds") as? CloudPass)?.jittersFreshFrames = true
        let target = try XCTUnwrap(OffscreenTarget(device: s.device, width: shot.width, height: shot.height))
        var scene = shot.scene(prepared)
        var mean = [[Double]](repeating: [0, 0, 0, 0], count: a.texels.count)
        let jitters = 256
        for k in 0..<jitters {
            scene.clock.frameIndex = 1 + k
            scene.clock.temporalReset = true
            _ = r.renderAndWait(scene, into: target)
            let v = try XCTUnwrap(capture.values(.cloudLayer))
            for i in mean.indices { for c in 0..<4 { mean[i][c] += v.texels[i][c] / Double(jitters) } }
        }
        // Radiance (green) and opacity: per texel, over 8 x 8 blocks, over the view.
        func errors(_ c: Int) -> (texel: Double, block: Double, view: Double) {
            var dt = 0.0, rt = 0.0, db = 0.0
            for (x, y) in zip(a.texels, mean) {
                dt += abs(x[c] - y[c])
                rt += y[c]
            }
            for by in stride(from: 0, through: a.height - 8, by: 8) {
                for bx in stride(from: 0, through: a.width - 8, by: 8) {
                    var sa = 0.0, sb = 0.0
                    for j in 0..<8 {
                        for i in 0..<8 {
                            let t = (by + j) * a.width + bx + i
                            sa += a.texels[t][c]
                            sb += mean[t][c]
                        }
                    }
                    db += abs(sa - sb)
                }
            }
            let va = a.texels.reduce(0) { $0 + $1[c] }
            return (dt / rt, db / rt, (va - rt) / rt)
        }
        let g = errors(1), o = errors(3)
        print(String(format: "JITTER MEAN settled %d frames against %d jitters: radiance %.4f per texel, %.4f over 8x8, " +
                     "%.4f over the view; opacity %.4f, %.4f, %.4f (mean opacity %.3f)", settle, jitters, g.texel, g.block,
                     g.view, o.texel, o.block, o.view, mean.reduce(0) { $0 + $1[3] } / Double(mean.count)))
        XCTAssertGreaterThan(mean.reduce(0) { $0 + $1[3] } / Double(mean.count), 0.1, "clouds in view")
        XCTAssertLessThan(g.block, 0.02)
        XCTAssertLessThan(o.block, 0.02)
        XCTAssertLessThan(abs(g.view), 0.01)
        XCTAssertLessThan(abs(o.view), 0.01)
    }

    /// Small cumulus about 25 km from the pad are not drawn too faint by the
    /// march's step through a layer: settled (65 frames), the opacity of
    /// the texels whose clouds lie 20-30 km off is within 10 % of a
    /// 1,024-step render's, settled alike. The near field's clear-air step
    /// grows with the distance (2 t / steps, about 1.6 km there at 32
    /// steps, 1.0 km at 48), and jittered rays stepped over 1-2 km clouds:
    /// 32 % too faint at 32, 20 % at 48. The layer's step is now at most half
    /// the shape's finest cell (`CloudSettings.layerStep`, 512 m): 6 % (2 %
    /// at 256 m), at 32 steps or 48 alike (the ratios printed).
    func testDistantCumulusHoldsAtTheStep() throws {
        let shot = Self.cumulusShot(pitch: -6, fov: 16)
        func settled(_ steps: Int) throws -> (opacity: [Double], depth: [Double]) {
            var s = shot
            s.settings.cloud.steps = steps
            let (c, _) = try still(s, frames: 65)
            return (try XCTUnwrap(c.values(.cloudLayer)).texels.map { $0[3] },
                    try XCTUnwrap(c.values(.cloudDepth)).texels.map { $0[1] })
        }
        func settled(_ steps: Int, layerStep: Double) throws -> [Double] {
            var s = shot
            s.settings.cloud.steps = steps
            s.settings.cloud.layerStep = layerStep
            let (c, _) = try still(s, frames: 65)
            return try XCTUnwrap(c.values(.cloudLayer)).texels.map { $0[3] }
        }
        let fine = try settled(1024), steps = try settled(CloudSettings().steps), more = try settled(48)
        let uncapped = try settled(CloudSettings().steps, layerStep: 1e9), uncapped48 = try settled(48, layerStep: 1e9)
        let pick = fine.depth.indices.filter {
            fine.depth[$0] >= log2(20_000.0) && fine.depth[$0] <= log2(30_000.0) && fine.opacity[$0] > 0.02
        }
        func mean(_ v: [Double]) -> Double { pick.reduce(0) { $0 + v[$1] } / Double(max(pick.count, 1)) }
        let f = mean(fine.opacity)
        print(String(format: "DISTANT %d texels 20-30 km off, against 1,024 steps (%.4f): %d steps %.3f, 48 %.3f; " +
                     "uncapped %.3f and %.3f", pick.count, f, CloudSettings().steps, mean(steps.opacity) / f,
                     mean(more.opacity) / f, mean(uncapped) / f, mean(uncapped48) / f))
        XCTAssertGreaterThan(pick.count, 200, "cumulus 20-30 km off in view")
        XCTAssertEqual(mean(steps.opacity) / f, 1, accuracy: 0.1)
    }

    /// Slant rays from the pad reach the far layers: under the pad's sky on
    /// launch day (low cover 0.1, mid 0.2, TM X-64796) the march's opacity
    /// 1.5-5° up, settled, is within 10 % of a 1,024-step render's. The cap
    /// on steps through a layer multiplies a slant ray's steps; bound at
    /// twice the steps, such rays stopped 60-80 km out and left 17-100 % of
    /// the mid layer unsampled (#116's review). Their budget grows by the
    /// capped steps their path through the layers needs, and once spent they
    /// go on uncapped (the ratios at 48 steps and uncapped printed).
    func testSlantRaysReachTheFarLayers() throws {
        var shot = Self.cumulusShot(pitch: -3.5, fov: 12)
        shot.settings.cloud.lookDev = nil
        shot.settings.cloud.coverageModulation = 0
        shot.settings.transparency.testBackdrop = false
        let weather = try CloudRenderTests.uniformWeather(low: 0.1, mid: 0.2)
        func settled(steps: Int, layerStep: Double = CloudSettings().layerStep) throws -> (width: Int, height: Int, a: [Double]) {
            var s = shot
            s.settings.cloud.steps = steps
            s.settings.cloud.layerStep = layerStep
            let (c, _) = try still(s, frames: 65, weather: weather)
            let v = try XCTUnwrap(c.values(.cloudLayer))
            return (v.width, v.height, v.texels.map { $0[3] })
        }
        let fine = try settled(steps: 1024), now = try settled(steps: CloudSettings().steps)
        let more = try settled(steps: 48), uncapped = try settled(steps: 48, layerStep: 1e9)
        // The rows 1.5-5° up (the view's axis 3.5° up, 12° across).
        let rows = (0..<fine.height).filter { row in
            let e = 3.5 + (0.5 - (Double(row) + 0.5) / Double(fine.height)) * 12
            return e > 1.5 && e < 5
        }
        func mean(_ a: [Double]) -> Double {
            rows.reduce(0) { s, row in s + (0..<fine.width).reduce(0) { $0 + a[row * fine.width + $1] } }
                / Double(rows.count * fine.width)
        }
        let f = mean(fine.a)
        print(String(format: "SLANT 1.5-5 deg up, against 1,024 steps (%.4f): %d steps %.3f, 48 %.3f, uncapped at 48 %.3f",
                     f, CloudSettings().steps, mean(now.a) / f, mean(more.a) / f, mean(uncapped.a) / f))
        XCTAssertGreaterThan(f, 0.05, "the layers in view")
        XCTAssertEqual(mean(now.a) / f, 1, accuracy: 0.1)
    }

    /// The per-texel rejection rejects where depths part: after 9 still
    /// frames the camera, 3 km from the vehicle, turns 6° about it (about
    /// 310 m sideways), which parts the cumulus 5-12 km off from the sky
    /// behind them by several texels. Texels away from the frame's edges
    /// whose history is rejected (a marched texel's count back to its one
    /// sample, another's to none) lie where depths part: the log2 depth steps
    /// by more than half an octave within the move's parallax of them (the
    /// frame's motion over the nearest clouds' 5 km, about 9 texels; a
    /// disocclusion is as wide). A still frame rejects none.
    func testRejectionRejectsWhereDepthsPart() throws {
        func run(moved: Bool) throws -> (rejected: Int, atEdges: Int, inner: Int) {
            let a = Self.cumulusShot(yaw: -60, pitch: -12, fov: 40)
            var b = a
            b.camera = SnapshotSpec.CameraSpec(yaw: moved ? -54 : -60, pitch: -12, distance: 3_000, fov: 40)
            var a3 = a
            a3.camera = SnapshotSpec.CameraSpec(yaw: -60, pitch: -12, distance: 3_000, fov: 40)
            let s = try snapper()
            let pa = try a3.prepare(system: s.system), pb = try b.prepare(system: s.system)
            let (r, capture) = try renderer(a3.settings)
            let target = try XCTUnwrap(OffscreenTarget(device: s.device, width: a3.width, height: a3.height))
            for k in 0..<10 {
                var scene = k < 9 ? a3.scene(pa) : b.scene(pb)
                scene.clock.frameIndex = 1 + k
                scene.clock.temporalReset = k == 0
                _ = r.renderAndWait(scene, into: target)
            }
            let report = try XCTUnwrap((r.graph.pass(named: "Clouds") as? CloudPass)?.lastFrame)
            XCTAssertTrue(report.reprojected)
            let reach = Int(CloudTemporal.parallax(5_000, 1e30, motion: report.cloudMotion,
                                                   texelAngle: report.texelAngle).rounded(.up))
            let d = try XCTUnwrap(capture.values(.cloudDepth))
            let checker = [(0, 0), (1, 1), (1, 0), (0, 1)][10 & 3]
            var rejected = 0, atEdges = 0, inner = 0
            for y in (d.height / 6)..<(d.height * 5 / 6) {
                for x in (d.width / 6)..<(d.width * 5 / 6) {
                    let marched = x & 1 == checker.0 && y & 1 == checker.1
                    inner += 1
                    guard CloudTemporal.samples(depthW: d.texels[y * d.width + x][3]) == (marched ? 1 : 0) else { continue }
                    rejected += 1
                    let window = (-reach...reach).flatMap { j in (-reach...reach).compactMap { i -> Double? in
                        let yy = y + j, xx = x + i
                        return yy >= 0 && yy < d.height && xx >= 0 && xx < d.width ? d.texels[yy * d.width + xx][1] : nil
                    } }
                    if window.max()! - window.min()! > 0.5 { atEdges += 1 }
                }
            }
            if moved { print("REJECTION the move's parallax: \(reach) texels") }
            return (rejected, atEdges, inner)
        }
        let moved = try run(moved: true), still = try run(moved: false)
        print("REJECTION moved: \(moved.rejected) of \(moved.inner) inner texels, \(moved.atEdges) at depth edges; " +
              "still: \(still.rejected)")
        XCTAssertEqual(still.rejected, 0, "a still frame rejects none")
        XCTAssertGreaterThanOrEqual(moved.rejected, 10, "the move rejects")
        XCTAssertGreaterThanOrEqual(Double(moved.atEdges), 0.9 * Double(moved.rejected), "where depths part")
    }

    /// The rejection skips its second reprojection only where two depths
    /// cannot part by a tenth of a texel, and the bound counts the clouds'
    /// own motion with the camera's. A held camera on the pad at 5× warp
    /// (the history kept below 10×) under a 20 m/s wind: the clouds drift
    /// 1.7 m a frame, which parts a deck 2 km off from the sky by more than
    /// a tenth of a texel, so the test runs; calm at 1×, nothing moves and
    /// it is skipped. (The Sun's motion, the exposure's rescale and the
    /// weather map's own change move no content along the ray: they do not
    /// enter the bound.)
    func testParallaxBoundCountsTheCloudsMotion() throws {
        func held(warp: Double, wind: Double) throws -> CloudPass.Report {
            var shot = Self.cumulusShot()
            shot.settings.cloud.lookDev = nil
            shot.settings.cloud.coverageModulation = 0
            shot.settings.transparency.testBackdrop = false
            let s = try snapper()
            let prepared = try shot.prepare(system: s.system)
            let (r, _) = try renderer(shot.settings, weather: try CloudRenderTests.uniformWeather(low: 0.4, eastWind: wind))
            let target = try XCTUnwrap(OffscreenTarget(device: s.device, width: shot.width, height: shot.height))
            var scene = shot.scene(prepared)
            let start = scene.clock.simTime
            for k in 0..<6 {
                scene.clock.frameIndex = 1 + k
                scene.clock.temporalReset = k == 0
                scene.clock.paused = false
                scene.clock.warp = warp
                scene.clock.simDt = k == 0 ? 0 : warp / 60
                scene.clock.realDt = 1.0 / 60
                scene.clock.simTime = start + Double(k) * warp / 60
                _ = r.renderAndWait(scene, into: target)
            }
            return try XCTUnwrap((r.graph.pass(named: "Clouds") as? CloudPass)?.lastFrame)
        }
        let windy = try held(warp: 5, wind: 20), calm = try held(warp: 1, wind: 0)
        let deck = CloudTemporal.parallax(2_000, 1e30, motion: windy.cloudMotion, texelAngle: windy.texelAngle)
        let still = CloudTemporal.parallax(2_000, 1e30, motion: calm.cloudMotion, texelAngle: calm.texelAngle)
        print(String(format: "PARALLAX held at 5x under 20 m/s: %.3f m a frame, %.3f texel between 2 km and the sky; " +
                     "calm at 1x: %.4f m, %.4f texel", windy.cloudMotion, deck, calm.cloudMotion, still))
        XCTAssertTrue(windy.reprojected)
        XCTAssertEqual(windy.cloudMotion, 20 * 5.0 / 60, accuracy: 0.05)
        XCTAssertGreaterThan(deck, CloudTemporal.exactTexels, "the test runs")
        XCTAssertLessThan(still, CloudTemporal.exactTexels, "still, it is skipped")
    }

    /// The edge spread of a cloud layer's opacity: the texels part covered
    /// (0.1-0.9) over those mostly covered, a measure of the edges' width.
    static func edgeSpread(_ texels: [[Double]]) -> Double {
        let edge = texels.filter { $0[3] > 0.1 && $0[3] < 0.9 }.count
        let cloud = texels.filter { $0[3] >= 0.5 }.count
        return Double(edge) / Double(max(cloud, 1))
    }

    /// How much of a reference's edges an image keeps: its opacity's
    /// gradients regressed on the reference's (central differences, the
    /// texels off the border), the reference two independent means of
    /// jitters, so that neither's noise biases it (the denominator is the
    /// two halves' cross product). 1 for the reference's own edges; a blur
    /// lowers it; noise, uncorrelated with the reference, does not bias it.
    /// Its inverse is the edges' spread against the reference's.
    static func edgesKept(_ image: [[Double]], reference a: [[Double]], _ b: [[Double]], width w: Int, height h: Int) -> Double {
        var cross = 0.0, own = 0.0
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                func g(_ v: [[Double]]) -> (Double, Double) {
                    (v[y * w + x + 1][3] - v[y * w + x - 1][3], v[(y + 1) * w + x][3] - v[(y - 1) * w + x][3])
                }
                let i = g(image), r1 = g(a), r2 = g(b)
                cross += i.0 * (r1.0 + r2.0) / 2 + i.1 * (r1.1 + r2.1) / 2
                own += r1.0 * r2.0 + r1.1 * r2.1
            }
        }
        return cross / max(own, 1e-30)
    }

    /// A flown chase (AS-506 from T+60 s, the camera 300 m off turning at
    /// 30°/s over a look-dev cumulus deck, the simulation stepped 1/60 s a
    /// frame):
    /// - 90 % of its frames reproject (before, 1.5 pixels of motion a frame
    ///   marched each one fresh);
    /// - in each, 90 % of the texels with clouds or a depth keep their
    ///   history;
    /// - after 60 frames the edges' spread is within 10 % of the same
    ///   instant drawn fresh: the history's reads do not blur them
    ///   (`edgesKept`). One fresh frame is a point sample per texel, nearly
    ///   binary at these texels (54 m at 7 km), so the fresh reference is the
    ///   mean of 128 fresh jitters, antialiased as the history is. Before the
    ///   reads took from the history's count (CloudTemporal.responsePower),
    ///   the edges kept 0.71 of the reference's (a spread of 1.42); 0.91 with
    ///   it (1.10, the plan's limit: the reads between a texel's marches take
    ///   the rest). The reference's halves are whole Halton cycles (split by
    ///   frame parity, one half took the right half-texels and the other the
    ///   left, a reference blurrier than itself, which flattered the history
    ///   by 8 %: #116's review).
    func testFlownChaseKeepsItsHistory() throws {
        let s = try snapper()
        let scenario = try XCTUnwrap(Scenario.named("as506-pad"))
        let sim = scenario.build(s.system)
        try ScenarioScript(["met:60"]).run(on: sim, missionClockZero: scenario.missionClockZero)
        sim.paused = false
        var camera = OrbitCamera()
        try SnapshotSpec.CameraSpec(yaw: 150, pitch: 30, distance: 300, fov: 60).apply(to: &camera, sim: sim)
        let width = 480, height = 300
        let viewport = RenderScene.Viewport(width: Double(width), height: Double(height), pointScale: 1)
        var settings = Self.cumulusShot().settings
        settings.transparency.testBackdrop = false
        settings.cloud.regime = "auto"
        let (r, capture) = try renderer(settings)
        let target = try XCTUnwrap(OffscreenTarget(device: s.device, width: width, height: height))
        let extractor = SceneExtractor()
        var reprojected = 0
        var keptShares: [Double] = []
        var scene: RenderScene?
        let frames = 60
        for k in 0...frames {
            if k > 0 {
                sim.advance(by: 1.0 / 60)
                camera.yaw += 30.0 / 60 * .pi / 180
            }
            camera.update(sim: sim)
            let sc = extractor.extract(sim: sim, camera: camera, viewport: viewport, realTime: Double(k) / 60,
                                       options: SceneExtractor.Options(showOrbit: false))
            scene = sc
            _ = r.renderAndWait(sc, into: target)
            guard k > 0, let clouds = r.graph.pass(named: "Clouds") as? CloudPass, clouds.lastFrame.reprojected else {
                continue
            }
            reprojected += 1
            // Rejected: a marched texel's count is its new sample alone (1),
            // another's none (0).
            let d = try XCTUnwrap(capture.values(.cloudDepth))
            let checker = [(0, 0), (1, 1), (1, 0), (0, 1)][sc.clock.frameIndex & 3]
            var kept = 0, counted = 0
            for (i, t) in d.texels.enumerated() where t[1] < 59 {
                let marched = (i % d.width) & 1 == checker.0 && (i / d.width) & 1 == checker.1
                counted += 1
                if CloudTemporal.samples(depthW: t[3]) != (marched ? 1 : 0) { kept += 1 }
            }
            keptShares.append(Double(kept) / Double(max(counted, 1)))
        }
        let held = try XCTUnwrap(capture.values(.cloudLayer)).texels
        let report = try XCTUnwrap((r.graph.pass(named: "Clouds") as? CloudPass)?.lastFrame)
        // The same instant drawn fresh, every texel marched, over two sets
        // of 64 jitters.
        var again = try XCTUnwrap(scene)
        (r.graph.pass(named: "Clouds") as? CloudPass)?.jittersFreshFrames = true
        var halves = [[[Double]]](repeating: [[Double]](repeating: [0, 0, 0, 0], count: held.count), count: 2)
        for k in 0..<128 {
            again.clock.frameIndex = (1 << 24) + k
            again.clock.temporalReset = true
            _ = r.renderAndWait(again, into: target)
            let v = try XCTUnwrap(capture.values(.cloudLayer)).texels
            // Whole Halton cycles to each half (by k & 1, one took the
            // right half-texels and the other the left: a reference less
            // sharp than itself, which flattered the history by 8 %).
            for i in held.indices { for c in 0..<4 { halves[(k / CloudTemporal.haltonPeriod) & 1][i][c] += v[i][c] / 64 } }
        }
        let mean = zip(halves[0], halves[1]).map { a, b in zip(a, b).map { ($0 + $1) / 2 } }
        let edges = Self.edgesKept(held, reference: halves[0], halves[1], width: width / 2, height: height / 2)
        let leastKept = keptShares.min() ?? 0
        let o = held.map { $0[3] }.reduce(0, +), of = mean.map { $0[3] }.reduce(0, +)
        print(String(format: "CHASE %d of %d frames reprojected; texels kept: least %.3f, mean %.3f; " +
                     "edges kept %.3f of the fresh jitters' (spread %.3f); opacity %.4f against %.4f",
                     reprojected, frames, leastKept, keptShares.reduce(0, +) / Double(max(keptShares.count, 1)),
                     edges, 1 / edges, o / Double(held.count), of / Double(held.count)))
        XCTAssertGreaterThan(held.filter { $0[3] >= 0.5 }.count, held.count / 20, "clouds in view")
        XCTAssertGreaterThanOrEqual(Double(reprojected), 0.9 * Double(frames))
        XCTAssertGreaterThanOrEqual(leastKept, 0.9)
        XCTAssertEqual(1 / edges, 1, accuracy: 0.1)
        // The chase's motion (the vehicle's, about 4 m a frame) parts a deck
        // 5 km off from the sky by more than a tenth of a texel: the
        // rejection's second reprojection runs.
        print(String(format: "CHASE motion %.2f m a frame", report.cloudMotion))
        XCTAssertGreaterThan(CloudTemporal.parallax(5_000, 1e30, motion: report.cloudMotion, texelAngle: report.texelAngle),
                             CloudTemporal.exactTexels)
        // No stale clouds: the history's opacity is the fresh one's (the
        // texels the far layer took from the march drop their history; kept,
        // they faded at 1/16 a march, 20 % too opaque a second after the
        // camera climbed over the mid layer's top).
        XCTAssertEqual(o / of, 1, accuracy: 0.02)
    }

    /// The drawn cover is still the weather's: from LEO straight down, the
    /// share of the march's texels with cloud in them against the cover of
    /// the climatology there (low and mid overlapping at random, the
    /// large-scale structure off), within 0.03; and against ERA5's field
    /// (Apollo 11's, when the gitignored fields are there).
    func testDrawnCoverIsTheWeathers() throws {
        var shot = CloudRenderTests.deckShot(regime: "march", width: 320, height: 200)
        shot.camera = SnapshotSpec.CameraSpec(yaw: -34.4, pitch: 80, distance: 70, fov: 20)
        shot.settings.atmosphere.enabled = true
        shot.settings.transparency.testBackdrop = false
        shot.settings.cloud.weather = "climatology"
        func drawn(_ settings: RenderSettings) throws -> (cover: Double, expected: Double) {
            var shot = shot
            shot.settings = settings
            let (c, r) = try still(shot, frames: 1)
            let report = try XCTUnwrap((r.graph.pass(named: "Clouds") as? CloudPass)?.lastFrame)
            let frame = try XCTUnwrap(report.frame), epoch = try XCTUnwrap(report.epoch)
            let v = try XCTUnwrap(c.values(.cloudLayer))
            let cover = Double(v.texels.filter { $0[3] > 0.1 }.count) / Double(v.texels.count)
            // The weather under the camera (the view is 20° across from
            // 190 km: about 70 km on the ground).
            let weather: CloudWeather = settings.cloud.weather == "climatology" ? CloudWeather() : .mission("apollo11")
            var expected = 0.0
            for (dl, dn) in [(0.0, 0.0), (0.2, 0.0), (-0.2, 0.0), (0.0, 0.2), (0.0, -0.2)] {
                let w = weather.sample(latitude: frame.latitude + dl * .pi / 180, longitude: frame.longitude + dn * .pi / 180,
                                       at: epoch)
                expected += (1 - (1 - w.low) * (1 - w.mid)) / 5
            }
            return (cover, expected)
        }
        let climate = try drawn(shot.settings)
        print(String(format: "COVER climatology: drawn %.3f, the weather's %.3f", climate.cover, climate.expected))
        XCTAssertEqual(climate.cover, climate.expected, accuracy: 0.03)
        guard CloudWeather.mission("apollo11").field != nil else {
            throw XCTSkip("no ERA5 field (the gitignored *.oscloud files): the climatology checked alone")
        }
        var historic = shot.settings
        historic.cloud.weather = "apollo11"
        let era5 = try drawn(historic)
        print(String(format: "COVER ERA5: drawn %.3f, the weather's %.3f", era5.cover, era5.expected))
        XCTAssertEqual(era5.cover, era5.expected, accuracy: 0.03)
    }
}
