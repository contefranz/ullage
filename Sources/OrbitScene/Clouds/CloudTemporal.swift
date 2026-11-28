import Foundation

// Look round 2, LR2 PR1 (docs/m16/look-round-2.md §3): the clouds' temporal
// sampling and resolve. The march (`cloud_march_kernel`) and the resolve
// (`cloud_resolve`) mirror these rules line for line; docs/look/clouds.md,
// "Temporal", says why each is what it is.
//
// The march takes one texel in four a frame (the checkerboard), each texel
// one ray:
// - through a sub-texel point of the Halton (2, 3) sequence, so the history
//   integrates the texel's footprint;
// - starting at a jitter (R1's blue noise, rotated by the golden ratio each
//   march), which the march carries through its skips.
// The resolve keeps each texel's history where it still holds, and blends:
// - a marched texel takes max(1/16, 1/(n + 1)) of its new sample, n the
//   samples its history holds: the samples' mean while there are fewer than
//   16, then an exponential average;
// - an unmarched texel takes its history; where the reprojection may fail
//   nearby (one of the four texels marched around it left to the far layer,
//   or its depth and the texel's history parting by a texel at this frame's
//   motion), clamped to the YCoCg variance box of their new samples.
// The history is read with Catmull-Rom (five bilinear taps), its overshoot
// clamped to the taps' range, and kept or rejected texel by texel
// on its stored mean depth (`keepsHistory`). Each read takes from the
// history's count what it blurred (`samples(afterRead:response:)`), so in
// motion the blend takes more of the new samples and the edges stay sharp.

public enum CloudTemporal {
    // MARK: The blend

    /// The least weight a new sample takes. An exponential average of
    /// weight α holds 2/α − 1 samples' worth of variance (σ²α/(2 − α)), so
    /// 1/16 averages about 31 marches, about 2 s of the checkerboard at
    /// 60 fps; the history lags the clouds by (1 − α)/α = 15 marches, 1 s.
    /// (L: the plan's figure. The clouds' wind is reprojected, so the lag
    /// blurs only what the reprojection does not follow: the Sun's motion,
    /// the curl frame, the weather's own change.)
    public static let leastWeight = 1.0 / 16

    /// The samples a history counts up to: from there on the weight is the
    /// least one.
    public static let maximumSamples = 15.0

    /// The weight of a new sample over a history of `n` samples:
    /// max(1/16, 1/(n + 1)).
    public static func blendWeight(samples n: Double) -> Double { max(leastWeight, 1 / (max(n, 0) + 1)) }

    /// The samples the history holds after one more.
    public static func samples(after n: Double) -> Double { min(max(n, 0) + 1, maximumSamples) }

    /// What a read of the history leaves of its count: each read resamples
    /// it (Catmull-Rom at the read's sub-texel offset), which keeps only
    /// `readResponse` of its detail at half the target's Nyquist frequency
    /// (features four texels across; at the Nyquist itself no interpolation
    /// holds). A history read every frame for 64 frames, a texel's window at
    /// 1/16, kept 0.43 of it at a tenth of a texel a frame: the flown
    /// chase's edges came out 1.42 times as wide as the same instant's mean
    /// over fresh jitters (`testFlownChaseKeepsItsHistory`; 1.10 with the
    /// rule, the plan's limit: the three reads between a texel's marches,
    /// which no blend weight reaches, take the rest, and a power of 12 bought
    /// 1.095). So each read multiplies the count
    /// by r^k: at steady state, marched one frame in four, the count is
    /// 1/(1 − r^4k) and the detail kept k/(k + 1) of it (for r near 1); k = 9
    /// holds 0.9, the plan's 10 %. A still view reads at the texels'
    /// centres (r = 1) and keeps its whole count. (L: the reference
    /// frequency.)
    public static let responsePower = 9.0

    public static func samples(afterRead n: Double, response r: Double) -> Double { max(n, 0) * pow(r, responsePower) }

    /// Catmull-Rom's amplitude response at half the Nyquist frequency for a
    /// read at fraction t between two texels: |Σ w_k e^{iπ(k − t)/2}| over
    /// the taps k = −1...2, |(w1 − w3) + i (w2 − w0)|. 1 at t = 0, 0.884 at
    /// one half. A read in two dimensions is the product of its axes'.
    public static func readResponse(_ t: Double) -> Double {
        let w = catmullRom(t)
        return ((w[1] - w[3]) * (w[1] - w[3]) + (w[2] - w[0]) * (w[2] - w[0])).squareRoot()
    }

    /// `history` and `sample` blended over a history of `n` samples, and the
    /// count after it.
    public static func blend(history: [Double], sample: [Double], samples n: Double) -> (value: [Double], samples: Double) {
        let w = blendWeight(samples: n)
        return (zip(history, sample).map { $0 + ($1 - $0) * w }, samples(after: n))
    }

    // MARK: The march's samples

    /// How far apart along a ray the march fetches the weather's planes
    /// (covers, base, top), m; it interpolates between them (the shader's
    /// CLOUD_WEATHER_SEGMENT). Against the map's bilinear field (its grid
    /// 0.25°, 28 km), with neighbouring grid values unrelated (the worst
    /// case; ERA5's and the procedural weather's fields vary over several
    /// cells), a ray's planes depart from it by 3.2 % of the grid's spread
    /// in RMS, 14 % at the 99th percentile (where a chord crosses a grid
    /// line and the field bends). Fetched every 4 km and held, as before,
    /// they departed by 9.5 % and 31 %, in steps: bands across the view.
    /// Interpolated every 4 km: 1.1 % and 5.5 %, a fetch more for each 8 km
    /// (a quarter of a millisecond at the pad).
    /// (`CloudTemporalTests.testWeatherAlongARayAgainstTheBilinearField`.)
    public static let weatherSegment = 8_000.0

    /// The weather plane at distance s along a ray from planes p0 and p1
    /// fetched at the ends of its segment [start, start + weatherSegment].
    public static func weatherPlane(_ p0: Double, _ p1: Double, s: Double, start: Double) -> Double {
        p0 + (p1 - p0) * min(max((s - start) / weatherSegment, 0), 1)
    }

    /// Which march of a texel this frame is: every frame's index without
    /// the checkerboard; with it, a texel is marched one frame in four, so
    /// its own count is the frame's index over four. The sub-texel point
    /// and the jitter's rotation follow a texel's own marches, so each
    /// texel runs through their sequences in order.
    public static func marchIndex(frameIndex: Int, checkerboard: Bool) -> Int {
        let k = max(frameIndex, 0) % (1 << 24)
        return checkerboard ? k >> 2 : k
    }

    /// The radical inverse of i in base b (Halton 1960).
    public static func halton(_ i: Int, base b: Int) -> Double {
        var f = 1.0, r = 0.0, n = i
        while n > 0 {
            f /= Double(b)
            r += f * Double(n % b)
            n /= b
        }
        return r
    }

    /// The sub-texel points repeat after this many marches: the samples the
    /// blend holds before its weight is the least one, so one cycle spans
    /// the history's window. Halton's base 2 then splits the texel into
    /// sixteenths in x.
    public static let haltonPeriod = 16

    /// The ray's offset from the texel's centre on march k, texels:
    /// Halton (2, 3) at 1 + (k mod 16), less a half. The march's ray goes
    /// through (texel + 1/2 + offset) × frame pixels per texel.
    public static func subTexelOffset(marchIndex k: Int) -> (x: Double, y: Double) {
        let i = 1 + ((k % haltonPeriod) + haltonPeriod) % haltonPeriod
        return (halton(i, base: 2) - 0.5, halton(i, base: 3) - 0.5)
    }

    /// The jitter's rotation on march k: R6's golden-ratio rotation of the
    /// blue noise (`EffectSlots.jitterRotation`) over the texel's own
    /// marches.
    public static func jitterRotation(marchIndex k: Int) -> Double { EffectSlots.jitterRotation(frameIndex: k) }

    /// A texel's jitter on march k (orbit_effectJitter at the march's
    /// thread position: with the checkerboard, the texel's place in the
    /// lattice of the frame's marched texels, so each frame's samples are
    /// R1's blue noise over that lattice). The four texels of a 2 × 2 block
    /// share that place and march k, on the checkerboard's four frames
    /// (`phase`, the frame index's two low bits): each takes a quarter more,
    /// so the four are stratified (they shared one jitter: #116's review).
    public static func jitter(thread x: Int, _ y: Int, marchIndex k: Int, phase: Int = 0,
                              noise: BlueNoise = .shared) -> Double {
        let n = noise.size
        let v = Double(noise.values[(y % n) * n + x % n])
        return (v + jitterRotation(marchIndex: k) + Double(phase & 3) / 4).truncatingRemainder(dividingBy: 1)
    }

    /// A texel's layer, in its depths' w: the march adds `midTagMarch` where
    /// the mid layer holds most of a ray's opacity, the history adds
    /// `midTagHistory` to its samples' count (at most 15). The reprojection
    /// drifts each with its own layer's wind.
    public static let midTagMarch = 1e6, midTagHistory = 16.0

    /// The samples a history's depth w holds, its layer's tag taken off.
    public static func samples(depthW w: Double) -> Double { max(w >= midTagHistory ? w - midTagHistory : w, 0) }

    // MARK: The variance box

    /// Premultiplied linear RGB to YCoCg (Malvar and Sullivan 2003): the
    /// box is drawn in luminance and two chroma axes, so a clamp moves
    /// brightness and hue apart (an RGB box's corners hold hues none of its
    /// samples have).
    public static func ycocg(_ c: [Double]) -> [Double] {
        [0.25 * c[0] + 0.5 * c[1] + 0.25 * c[2], 0.5 * c[0] - 0.5 * c[2], -0.25 * c[0] + 0.5 * c[1] - 0.25 * c[2]]
    }

    public static func rgb(_ y: [Double]) -> [Double] {
        [y[0] + y[1] - y[2], y[0] + y[2], y[0] - y[1] - y[2]]
    }

    /// The box's half width in standard deviations of its four samples:
    /// √3, the most any one of four samples can lie from their mean (√(n −
    /// 1) σ), so the box always holds the four samples themselves. Narrower,
    /// it cut edges: an unmarched texel an edge crosses, with three of its
    /// four on one side, went towards them (γ = 1 doubled the edge texels'
    /// error in a checkerboard clamped every frame).
    public static let boxWidth = 3.0.squareRoot()

    /// The variance box of four samples (premultiplied RGB and opacity):
    /// in YCoCg and opacity, each channel's mean ± boxWidth × its standard
    /// deviation (Salvi 2016).
    public static func varianceBox(_ samples: [[Double]]) -> (low: [Double], high: [Double]) {
        let v = samples.map { ycocg($0) + [$0[3]] }
        let n = Double(v.count)
        var low = [Double](repeating: 0, count: 4), high = low
        for c in 0..<4 {
            let m = v.reduce(0) { $0 + $1[c] } / n
            let m2 = v.reduce(0) { $0 + $1[c] * $1[c] } / n
            let s = max(m2 - m * m, 0).squareRoot() * boxWidth
            low[c] = m - s
            high[c] = m + s
        }
        return (low, high)
    }

    /// Whether a texel not marched is clamped to the box of the four marched
    /// around it: where the reprojection may fail nearby, that is where one
    /// of the four is left to the far layer, or where its new depth and the
    /// texel's history would part by `rejectionTexels` at this frame's
    /// motion (`parallax`; the disocclusions `keepsHistory` rejects), so the
    /// texel's own history, kept by its depth, may still hold what was there.
    /// Elsewhere its history is a better estimate than four texels two away:
    /// clamped every frame of a still view, fine detail went towards its
    /// neighbours (the 8 × 8 blocks of `testSettledFrameMatchesTheJitterMean`
    /// 3.0 % off the jitters' mean after 64 frames, 1.3 % unclamped). The box
    /// is of the four's new samples, points at one sub-texel offset, which at
    /// an edge often all lie on one side of it (their box at every frame left
    /// edges at half a point sample's error,
    /// `testCheckerboardConvergesOnTheFootprint`): acceptable only where the
    /// history it clamps is in doubt. (Each marched texel's own test, read
    /// by the four texels around it, cost the pad a quarter of a millisecond.)
    public static func clampsBetween(neighbourFarLayer: [Bool], neighbourDepths: [Double], historyDepth: Double,
                                     motion: Double, texelAngle: Double) -> Bool {
        neighbourFarLayer.contains(true) || neighbourDepths.contains {
            parallax($0, historyDepth, motion: motion, texelAngle: texelAngle) >= rejectionTexels
        }
    }

    /// A history value clamped to the box (in YCoCg and opacity), back in
    /// premultiplied RGB and opacity.
    public static func clamp(_ x: [Double], to box: (low: [Double], high: [Double])) -> [Double] {
        let y = ycocg(x) + [x[3]]
        let c = (0..<4).map { min(max(y[$0], box.low[$0]), box.high[$0]) }
        return rgb(Array(c[0..<3])) + [c[3]]
    }

    // MARK: Catmull-Rom

    /// Catmull-Rom's weights at fraction t ∈ [0, 1) between taps 0 and 1,
    /// for the taps at −1, 0, 1 and 2.
    public static func catmullRom(_ t: Double) -> [Double] {
        [t * (-0.5 + t * (1 - 0.5 * t)), 1 + t * t * (-2.5 + 1.5 * t), t * (0.5 + t * (2 - 1.5 * t)),
         t * t * (-0.5 + 0.5 * t)]
    }

    /// The five bilinear taps of Catmull-Rom at texel coordinate (x, y)
    /// (texel centres at +1/2), the corners left out and the weights
    /// renormalised (Jimenez 2016): each tap's point (texel coordinates,
    /// sampled bilinearly) and weight.
    public static func catmullRomTaps(x: Double, y: Double) -> [(x: Double, y: Double, weight: Double)] {
        let cx = (x - 0.5).rounded(.down) + 0.5, cy = (y - 0.5).rounded(.down) + 0.5
        let wx = catmullRom(x - cx), wy = catmullRom(y - cy)
        let wx12 = wx[1] + wx[2], wy12 = wy[1] + wy[2]
        let x12 = cx + wx[2] / wx12, y12 = cy + wy[2] / wy12
        let taps = [(x12, cy - 1, wx12 * wy[0]), (cx - 1, y12, wx[0] * wy12), (x12, y12, wx12 * wy12),
                    (cx + 2, y12, wx[3] * wy12), (x12, cy + 2, wx12 * wy[3])]
        let total = taps.reduce(0) { $0 + $1.2 }
        return taps.map { ($0.0, $0.1, $0.2 / total) }
    }

    /// Catmull-Rom of a texture (`texel(i, j)`, clamped at the edges) at
    /// texel coordinate (x, y) through the five taps, bilinear between
    /// texel centres, as the GPU samples it.
    public static func catmullRomSample(x: Double, y: Double, width: Int, height: Int,
                                        texel: (Int, Int) -> [Double]) -> [Double] {
        var sum: [Double]?
        for t in catmullRomTaps(x: x, y: y) {
            let v = bilinear(x: t.x, y: t.y, width: width, height: height, texel: texel).map { $0 * t.weight }
            sum = sum.map { zip($0, v).map { $0 + $1 } } ?? v
        }
        return sum ?? []
    }

    /// A clamped bilinear read at texel coordinate (x, y).
    public static func bilinear(x: Double, y: Double, width: Int, height: Int, texel: (Int, Int) -> [Double]) -> [Double] {
        let fx = x - 0.5, fy = y - 0.5
        let x0 = Int(fx.rounded(.down)), y0 = Int(fy.rounded(.down))
        let ax = fx - Double(x0), ay = fy - Double(y0)
        func at(_ i: Int, _ j: Int) -> [Double] { texel(min(max(i, 0), width - 1), min(max(j, 0), height - 1)) }
        let a = at(x0, y0), b = at(x0 + 1, y0), c = at(x0, y0 + 1), d = at(x0 + 1, y0 + 1)
        return (0..<a.count).map { k in
            (a[k] * (1 - ax) + b[k] * ax) * (1 - ay) + (c[k] * (1 - ax) + d[k] * ax) * ay
        }
    }

    /// Catmull-Rom's overshoot clamped to the range of its five taps (each
    /// a bilinear read around the point, so the read costs nothing more): a
    /// sharp edge rings by up to 15 % of its step on each side, and a history
    /// read with 15/16 of its own weight every march would grow the ring.
    public static func antiRinging(_ v: [Double], x: Double, y: Double, width: Int, height: Int,
                                   texel: (Int, Int) -> [Double]) -> [Double] {
        let taps = catmullRomTaps(x: x, y: y).map { bilinear(x: $0.x, y: $0.y, width: width, height: height, texel: texel) }
        return (0..<v.count).map { k in
            min(max(v[k], taps.map { $0[k] }.min()!), taps.map { $0[k] }.max()!)
        }
    }

    // MARK: Parallax

    /// The most the clouds moved against the camera since last frame, m: the
    /// low layer's translation in the reprojection (the camera's motion
    /// over the Earth's body and the wind's drift), and the mid layer's
    /// drift apart from it. A turn moves every depth alike.
    public static func motion(translation: Double, driftApart: Double) -> Double { translation + driftApart }

    /// The most two contents at linear depths a and b on one ray can part
    /// between last frame and this one, texels of `texelAngle` (rad):
    /// motion × |1/a − 1/b|. Infinite depths (none) count as 0 inverse.
    public static func parallax(_ a: Double, _ b: Double, motion: Double, texelAngle: Double) -> Double {
        func inverse(_ z: Double) -> Double { z.isFinite && z < 1e29 ? 1 / max(z, 1) : 0 }
        return motion * abs(inverse(a) - inverse(b)) / texelAngle
    }

    /// Under this parallax a reprojection at one depth stands for one at
    /// another: the rejection's second step is the first (a still view's,
    /// the pad's), its read within a tenth of a texel.
    public static let exactTexels = 0.1

    // MARK: Rejection

    /// How far apart two reprojections of a texel's ray may fall and the
    /// history still be its own, history texels: the history is read
    /// through a footprint of its own texels, so content misplaced by less
    /// than one is within what the read blends anyway.
    public static let rejectionTexels = 1.0

    /// Whether a texel keeps its history (per texel, on the history's
    /// stored mean depth). The texel's ray is reprojected at its own depth
    /// (this frame's mean, or a neighbour's) to `read`, where the history
    /// holds content at its stored mean depth; that depth on the texel's
    /// ray reprojects to `own`. The history is the texel's when the two
    /// fall within `rejectionTexels`: the ray of last frame through `read`
    /// and this frame's ray pass through the same points at both depths.
    /// A still camera keeps every texel whatever the depths (no parallax);
    /// a camera that moves rejects where the history held something nearer
    /// or farther that now lies elsewhere (a disocclusion). Points in
    /// history texels; off the history's target, nothing is kept.
    public static func keepsHistory(read: (x: Double, y: Double), own: (x: Double, y: Double),
                                    width: Int, height: Int) -> Bool {
        func inside(_ p: (x: Double, y: Double)) -> Bool {
            p.x >= 0 && p.y >= 0 && p.x <= Double(width) && p.y <= Double(height)
        }
        guard inside(read), inside(own) else { return false }
        let dx = own.x - read.x, dy = own.y - read.y
        return dx * dx + dy * dy <= rejectionTexels * rejectionTexels
    }
}
