import Foundation
import XCTest
@testable import OrbitCore
@testable import OrbitScene

/// LR2 PR1: the clouds' temporal rules (CloudTemporal), which the march and
/// the resolve mirror.
final class CloudTemporalTests: XCTestCase {
    /// While the history holds fewer than 16 samples, the blend is their
    /// mean; then an exponential average of weight 1/16, whose variance is
    /// σ²/31.
    func testBlendIsTheMeanThenAnAverage() {
        XCTAssertEqual(CloudTemporal.blendWeight(samples: 0), 1)
        XCTAssertEqual(CloudTemporal.blendWeight(samples: 1), 0.5)
        XCTAssertEqual(CloudTemporal.blendWeight(samples: 15), 1.0 / 16)
        XCTAssertEqual(CloudTemporal.blendWeight(samples: 40), 1.0 / 16)
        var rng = TemporalRandom(seed: 7)
        var value = [0.0], n = 0.0, sum = 0.0
        for k in 1...12 {
            let x = rng.unit()
            sum += x
            (value, n) = CloudTemporal.blend(history: value, sample: [x], samples: n)
            XCTAssertEqual(value[0], sum / Double(k), accuracy: 1e-12)
        }
        XCTAssertEqual(n, 12)
        // Steady state: uniform samples (σ² = 1/12), the average's variance.
        var values: [Double] = []
        for k in 0..<200_000 {
            (value, n) = CloudTemporal.blend(history: value, sample: [rng.unit()], samples: n)
            if k > 1_000 { values.append(value[0]) }
        }
        XCTAssertEqual(n, CloudTemporal.maximumSamples)
        let m = values.reduce(0, +) / Double(values.count)
        let v = values.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(values.count)
        XCTAssertEqual(m, 0.5, accuracy: 0.005)
        XCTAssertEqual(v / (1.0 / 12), 1.0 / 31, accuracy: 0.003)
    }

    /// Halton's radical inverses, and the sub-texel points: within the
    /// texel, centred over a cycle, sixteenths in x.
    func testSubTexelPoints() {
        XCTAssertEqual([1, 2, 3, 4].map { CloudTemporal.halton($0, base: 2) }, [0.5, 0.25, 0.75, 0.125])
        XCTAssertEqual(CloudTemporal.halton(1, base: 3), 1.0 / 3, accuracy: 1e-15)
        XCTAssertEqual(CloudTemporal.halton(4, base: 3), 4.0 / 9, accuracy: 1e-15)
        let cycle = (0..<CloudTemporal.haltonPeriod).map { CloudTemporal.subTexelOffset(marchIndex: $0) }
        XCTAssertEqual(CloudTemporal.subTexelOffset(marchIndex: 16).x, cycle[0].x)
        for p in cycle {
            XCTAssertGreaterThanOrEqual(p.x, -0.5)
            XCTAssertLessThan(p.x, 0.5)
            XCTAssertGreaterThanOrEqual(p.y, -0.5)
            XCTAssertLessThan(p.y, 0.5)
        }
        let xs = Set(cycle.map { Int((($0.x + 0.5) * 16).rounded(.down)) })
        XCTAssertEqual(xs.count, 16, "one point in each sixteenth across")
        XCTAssertEqual(cycle.map(\.x).reduce(0, +) / 16, 0, accuracy: 1.0 / 32)
        XCTAssertEqual(cycle.map(\.y).reduce(0, +) / 16, 0, accuracy: 1.0 / 16)
        // A texel's own marches: one frame in four with the checkerboard.
        XCTAssertEqual(CloudTemporal.marchIndex(frameIndex: 41, checkerboard: true), 10)
        XCTAssertEqual(CloudTemporal.marchIndex(frameIndex: 41, checkerboard: false), 41)
    }

    /// The jitter over a texel's marches is the golden-ratio sequence: its
    /// gaps take at most three sizes (the three-distance theorem), the
    /// largest under 2.7 / n.
    func testJitterIsLowDiscrepancyOverMarches() {
        for n in [8, 13, 32] {
            let j = (0..<n).map { CloudTemporal.jitter(thread: 5, 9, marchIndex: $0) }.sorted()
            let gaps = zip(j, j.dropFirst() + [j[0] + 1]).map { $1 - $0 }
            XCTAssertLessThan(gaps.max()!, 2.7 / Double(n), "n \(n)")
        }
    }

    /// The four texels of a 2 × 2 block, marched at one lattice place and
    /// march on the checkerboard's four frames, take jitters a quarter apart.
    func testBlockJittersAreStratified() {
        let j = (0..<4).map { CloudTemporal.jitter(thread: 7, 3, marchIndex: 10, phase: $0) }.sorted()
        for (a, b) in zip(j, j.dropFirst()) { XCTAssertEqual(b - a, 0.25, accuracy: 1e-12) }
        XCTAssertEqual(CloudTemporal.samples(depthW: 16 + 7.5), 7.5)
        XCTAssertEqual(CloudTemporal.samples(depthW: 3), 3)
    }

    func testYCoCgRoundTripAndBox() {
        let c = [3.0, 1.5, 0.25, 0.8]
        let back = CloudTemporal.rgb(CloudTemporal.ycocg(c))
        for k in 0..<3 { XCTAssertEqual(back[k], c[k], accuracy: 1e-12) }
        // Four equal samples: no box; a value elsewhere goes to them.
        let same = CloudTemporal.varianceBox([c, c, c, c])
        let clamped = CloudTemporal.clamp([0, 0, 0, 0], to: same)
        for k in 0..<4 { XCTAssertEqual(clamped[k], c[k], accuracy: 1e-12) }
        // The mean of four samples is inside their box, and stays put.
        let s = [[1.0, 1, 1, 0.5], [2.0, 2, 1.5, 0.7], [1.5, 1.2, 1.1, 0.6], [1.2, 1.4, 1.0, 0.55]]
        let mean = (0..<4).map { k in s.reduce(0) { $0 + $1[k] } / 4 }
        let box = CloudTemporal.varianceBox(s)
        let kept = CloudTemporal.clamp(mean, to: box)
        for k in 0..<4 { XCTAssertEqual(kept[k], mean[k], accuracy: 1e-12) }
    }

    /// Catmull-Rom's weights sum to one and interpolate; the five taps are
    /// within 1 % of the sixteen on a smooth field and exact on a constant.
    func testCatmullRomTaps() {
        for t in stride(from: 0.0, to: 1.0, by: 0.125) {
            XCTAssertEqual(CloudTemporal.catmullRom(t).reduce(0, +), 1, accuracy: 1e-12)
        }
        XCTAssertEqual(CloudTemporal.catmullRom(0), [0, 1, 0, 0])
        let w = 32, h = 24
        func field(_ i: Int, _ j: Int) -> [Double] {
            let x = Double(i) + 0.5, y = Double(j) + 0.5
            return [2 + sin(x * 0.3) * cos(y * 0.2), 1.0]
        }
        for (x, y) in [(10.3, 11.8), (15.5, 9.5), (7.91, 13.07)] {
            let cr = CloudTemporal.catmullRomSample(x: x, y: y, width: w, height: h, texel: field)
            // The sixteen taps.
            let cx = (x - 0.5).rounded(.down), cy = (y - 0.5).rounded(.down)
            let wx = CloudTemporal.catmullRom(x - 0.5 - cx), wy = CloudTemporal.catmullRom(y - 0.5 - cy)
            var full = 0.0
            for a in 0..<4 { for b in 0..<4 { full += wx[a] * wy[b] * field(Int(cx) + a - 1, Int(cy) + b - 1)[0] } }
            XCTAssertEqual(cr[0], full, accuracy: 0.01 * full)
            XCTAssertEqual(cr[1], 1, accuracy: 1e-12)
            let exact = 2 + sin(x * 0.3) * cos(y * 0.2)
            XCTAssertEqual(cr[0], exact, accuracy: 0.01)
        }
        // At a texel's centre the read is the texel itself.
        let centre = CloudTemporal.catmullRomSample(x: 12.5, y: 7.5, width: w, height: h, texel: field)
        XCTAssertEqual(centre[0], field(12, 7)[0], accuracy: 1e-12)
    }

    /// The weather along a ray against the map's bilinear field (a grid of
    /// unrelated values at its 0.25° spacing, the worst case): the planes
    /// interpolated 8 km apart depart by under 4 % of the grid's spread in
    /// RMS and 16 % at the 99th percentile; held 4 km apart, as the march
    /// fetched them before, by about three times as much, in steps.
    func testWeatherAlongARayAgainstTheBilinearField() {
        let d = 27_800.0, n = 48
        var rng = TemporalRandom(seed: 11)
        // Unit-spread grid values (a sum of uniforms, close to normal).
        let grid = (0..<(n * n)).map { _ in (0..<12).reduce(-6.0) { s, _ in s + rng.unit() } }
        func field(_ x: Double, _ y: Double) -> Double {
            let i = Int((x / d).rounded(.down)), j = Int((y / d).rounded(.down))
            let u = x / d - Double(i), v = y / d - Double(j)
            func g(_ a: Int, _ b: Int) -> Double { grid[b * n + a] }
            return g(i, j) * (1 - u) * (1 - v) + g(i + 1, j) * u * (1 - v) + g(i, j + 1) * (1 - u) * v + g(i + 1, j + 1) * u * v
        }
        func errors(segment: Double, held: Bool) -> (rms: Double, p99: Double) {
            var e: [Double] = []
            for _ in 0..<1_500 {
                let x0 = (5 + 30 * rng.unit()) * d, y0 = (5 + 30 * rng.unit()) * d, a = 2 * Double.pi * rng.unit()
                let dx = cos(a), dy = sin(a), first = segment * rng.unit()
                for k in 0..<40 {
                    let s = first + Double(k) * 300
                    let start = (s / segment).rounded(.down) * segment
                    let p0 = field(x0 + dx * start, y0 + dy * start)
                    let p1 = field(x0 + dx * (start + segment), y0 + dy * (start + segment))
                    let estimate = held ? p0 : p0 + (p1 - p0) * (s - start) / segment
                    e.append(abs(estimate - field(x0 + dx * s, y0 + dy * s)))
                }
            }
            e.sort()
            return ((e.reduce(0) { $0 + $1 * $1 } / Double(e.count)).squareRoot(), e[e.count * 99 / 100])
        }
        // The march's own rule, then the old one.
        let now = errors(segment: CloudTemporal.weatherSegment, held: false), before = errors(segment: 4_000, held: true)
        XCTAssertEqual(CloudTemporal.weatherPlane(2, 4, s: 9_000 + CloudTemporal.weatherSegment / 4, start: 9_000), 2.5)
        print(String(format: "weather along a ray: RMS %.4f, p99 %.4f (held every 4 km: %.4f, %.4f)", now.rms, now.p99,
                     before.rms, before.p99))
        XCTAssertLessThan(now.rms, 0.04)
        XCTAssertLessThan(now.p99, 0.16)
        XCTAssertLessThan(now.rms, before.rms / 2.5)
    }

    /// The read's response at half the Nyquist frequency, against the sum
    /// it stands for; and the count's decay holds the history's detail at
    /// 0.9 in steady motion, whatever the read's offset.
    func testReadResponseHoldsTheDetail() {
        XCTAssertEqual(CloudTemporal.readResponse(0), 1, accuracy: 1e-12)
        XCTAssertEqual(CloudTemporal.readResponse(0.5), 0.884, accuracy: 0.001)
        for t in [0.1, 0.25, 0.4] {
            let w = CloudTemporal.catmullRom(t)
            var re = 0.0, im = 0.0
            for k in 0..<4 {
                let a = Double.pi / 2 * (Double(k - 1) - t)
                re += w[k] * cos(a)
                im += w[k] * sin(a)
            }
            XCTAssertEqual(CloudTemporal.readResponse(t), (re * re + im * im).squareRoot(), accuracy: 1e-12)
        }
        // A texel marched one frame in four, read every frame at offset t on
        // both axes: its detail (1 in each new sample) as its march leaves
        // it, after many frames. (Between marches each read takes its share
        // whatever the blend: that part no weight can hold.)
        for t in [0.05, 0.13, 0.25, 0.5] {
            let r = CloudTemporal.readResponse(t) * CloudTemporal.readResponse(t)
            var n = CloudTemporal.maximumSamples, detail = 1.0
            for frame in 0..<4_000 {
                n = CloudTemporal.samples(afterRead: n, response: r)
                detail *= r
                if frame % 4 == 0 {
                    let a = CloudTemporal.blendWeight(samples: n)
                    detail = detail * (1 - a) + a
                    n = CloudTemporal.samples(after: n)
                }
            }
            // The loop ended three reads after its last march.
            let marched = detail / (r * r * r)
            XCTAssertGreaterThanOrEqual(marched, 0.9, "offset \(t)")
            if t < 0.1 { XCTAssertLessThan(marched, 0.95, "offset \(t): no more of the count dropped than the detail needs") }
        }
        // Still: nothing dropped.
        XCTAssertEqual(CloudTemporal.samples(afterRead: 15, response: 1), 15)
    }

    /// A step's overshoot is clamped to the range of the read's five taps.
    func testAntiRinging() {
        func step(_ i: Int, _ j: Int) -> [Double] { [i < 8 ? 0 : 1] }
        let raw = CloudTemporal.catmullRomSample(x: 8.25, y: 4.5, width: 16, height: 8, texel: step)
        XCTAssertGreaterThan(raw[0], 0.75, "the read is sharper than bilinear")
        let x = 9.2
        let ring = CloudTemporal.catmullRomSample(x: x, y: 4.5, width: 16, height: 8, texel: step)
        XCTAssertGreaterThan(ring[0], 1, "Catmull-Rom overshoots past a step")
        XCTAssertEqual(CloudTemporal.antiRinging(ring, x: x, y: 4.5, width: 16, height: 8, texel: step)[0], 1)
    }

    /// The box clamps only where the reprojection may fail nearby: beside
    /// the far layer's texels, or where the motion parts a neighbour's depth
    /// from the texel's history by a texel. A still view clamps nothing.
    func testClampsWhereTheReprojectionMayFail() {
        let texel = 0.00095, far = [false, false, false, false]
        // Still (the wind's drift alone, 0.2 m): a cloud at 1 km against a
        // history at infinity parts by 0.2 texel.
        XCTAssertFalse(CloudTemporal.clampsBetween(neighbourFarLayer: far, neighbourDepths: [1_000, 3_000, 2_000, 5_000],
                                                   historyDepth: 1e30, motion: 0.2, texelAngle: texel))
        XCTAssertTrue(CloudTemporal.clampsBetween(neighbourFarLayer: [false, true, false, false],
                                                  neighbourDepths: [2_000, 2_000, 2_000, 2_000], historyDepth: 2_000,
                                                  motion: 0, texelAngle: texel))
        // A chase (7 m a frame): a cloud at 5 km beside a history at 20 km.
        XCTAssertTrue(CloudTemporal.clampsBetween(neighbourFarLayer: far, neighbourDepths: [20_000, 5_000, 20_000, 20_000],
                                                  historyDepth: 20_000, motion: 7, texelAngle: texel))
        // ... but not where the four and the history lie at one depth.
        XCTAssertFalse(CloudTemporal.clampsBetween(neighbourFarLayer: far, neighbourDepths: [20_000, 20_500, 19_800, 20_000],
                                                   historyDepth: 20_000, motion: 7, texelAngle: texel))
    }

    /// The parallax between two depths: motion × |1/a − 1/b| over a texel,
    /// none between equal depths or for a still camera; a direction counts
    /// as infinitely far.
    func testParallax() {
        XCTAssertEqual(CloudTemporal.parallax(1_000, 1e30, motion: 1, texelAngle: 0.001), 1, accuracy: 1e-12)
        XCTAssertEqual(CloudTemporal.parallax(5_000, 5_000, motion: 7, texelAngle: 0.001), 0)
        XCTAssertEqual(CloudTemporal.parallax(500, 20_000, motion: 0, texelAngle: 0.001), 0)
        XCTAssertEqual(CloudTemporal.motion(translation: 3, driftApart: 0.5), 3.5)
    }

    func testKeepsHistory() {
        XCTAssertTrue(CloudTemporal.keepsHistory(read: (10.5, 20.5), own: (10.5, 20.5), width: 64, height: 64))
        XCTAssertTrue(CloudTemporal.keepsHistory(read: (10.5, 20.5), own: (11.1, 21.2), width: 64, height: 64))
        XCTAssertFalse(CloudTemporal.keepsHistory(read: (10.5, 20.5), own: (11.3, 21.3), width: 64, height: 64))
        XCTAssertFalse(CloudTemporal.keepsHistory(read: (-0.5, 20.5), own: (-0.5, 20.5), width: 64, height: 64))
    }

    /// The checkerboard on a still view of a field with a sharp edge,
    /// marched one texel in four a frame through the Halton points with
    /// noise, the others keeping their history (nothing fails in a still
    /// view, so nothing is clamped): after 64 frames the edge's texels are
    /// within a quarter of a point sample's error of their footprint's mean.
    /// Clamped every frame to the box of the four's new samples, as beside
    /// a failure, they are within a point sample's error still.
    func testCheckerboardConvergesOnTheFootprint() {
        let still = checkerboardErrors(clamped: false), clamped = checkerboardErrors(clamped: true)
        print(String(format: "edge texels: %.3f still, %.3f clamped every frame, against a point sample's %.3f; inside %.4f",
                     still.edge, clamped.edge, still.point, still.inside))
        XCTAssertLessThan(still.edge, 0.25 * still.point, "converged on the edge's footprints")
        XCTAssertLessThan(still.inside, 0.02, "inside, the noise averaged")
        XCTAssertLessThan(clamped.edge, still.point)
    }

    func checkerboardErrors(clamped: Bool) -> (edge: Double, point: Double, inside: Double) {
        let w = 24, h = 16
        // The truth: a cloud whose edge is a line across the texels.
        func truth(_ x: Double, _ y: Double) -> Double { x + 0.37 * y < 13.3 ? 1 : 0.05 }
        func footprint(_ i: Int, _ j: Int) -> Double {
            var s = 0.0
            for a in 0..<32 { for b in 0..<32 { s += truth(Double(i) + (Double(a) + 0.5) / 32, Double(j) + (Double(b) + 0.5) / 32) } }
            return s / 1024
        }
        var rng = TemporalRandom(seed: 3)
        var history = [[Double]](repeating: [0, 0, 0, 0], count: w * h)
        var samples = [Double](repeating: 0, count: w * h)
        let checker = [(0, 0), (1, 1), (1, 0), (0, 1)]
        for frame in 1...64 {
            let c = checker[frame & 3]
            let k = CloudTemporal.marchIndex(frameIndex: frame, checkerboard: true)
            let o = CloudTemporal.subTexelOffset(marchIndex: k)
            var fresh = [[Double]?](repeating: nil, count: w * h)
            for j in stride(from: c.1, to: h, by: 2) {
                for i in stride(from: c.0, to: w, by: 2) {
                    let v = truth(Double(i) + 0.5 + o.x, Double(j) + 0.5 + o.y) * (1 + 0.1 * (rng.unit() - 0.5))
                    fresh[j * w + i] = [v, v, v, min(v, 1)]
                }
            }
            var next = history
            for j in 0..<h {
                for i in 0..<w {
                    let t = j * w + i
                    if let f = fresh[t] {
                        (next[t], samples[t]) = samples[t] == 0 ? (f, 1)
                            : CloudTemporal.blend(history: history[t], sample: f, samples: samples[t])
                    } else if frame > 4 {
                        let ox = (i & ~1) + c.0, oy = (j & ~1) + c.1
                        let sx = i >= ox ? 2 : -2, sy = j >= oy ? 2 : -2
                        let four = [(ox, oy), (ox + sx, oy), (ox, oy + sy), (ox + sx, oy + sy)].map { p in
                            fresh[min(max(p.1, c.1), h - 2 + c.1) * w + min(max(p.0, c.0), w - 2 + c.0)]!
                        }
                        // Clamped every frame, as beside the far layer; or
                        // not at all, as in a still view.
                        if CloudTemporal.clampsBetween(neighbourFarLayer: [Bool](repeating: clamped, count: 4),
                                                       neighbourDepths: [1, 1, 1, 1], historyDepth: 1, motion: 0,
                                                       texelAngle: 1) {
                            next[t] = CloudTemporal.clamp(history[t], to: CloudTemporal.varianceBox(four))
                        }
                    }
                }
            }
            history = next
        }
        // Over the texels the edge crosses (their footprint partly
        // covered) and over the others.
        var edge = 0.0, single = 0.0, inside = 0.0, nEdge = 0, nInside = 0
        for j in 2..<(h - 2) {
            for i in 2..<(w - 2) {
                let f = footprint(i, j)
                let e = abs(history[j * w + i][0] - f)
                if f > 0.06, f < 0.99 {
                    edge += e
                    single += abs(truth(Double(i) + 0.5, Double(j) + 0.5) - f)
                    nEdge += 1
                } else {
                    inside += e / f
                    nInside += 1
                }
            }
        }
        XCTAssertGreaterThan(nEdge, 10)
        return (edge / Double(nEdge), single / Double(nEdge), inside / Double(nInside))
    }
}

/// A small seeded generator (SplitMix64).
struct TemporalRandom {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}
