import Foundation
import XCTest
import OrbitCore
@testable import OrbitScene

/// LR5 PR2's trail column along AS-506's flight: its nodes 25 m apart, its
/// head carrying P2's hand-over, and the same column from frames at 2 Hz,
/// from 1000× warp's frames and from a rebuild.
final class TrailChainTests: XCTestCase {
    static let zero = LaunchCountdown.epoch(0, in: .apollo11)

    static func open() -> LaunchEffectsTests.Run {
        let sim = try! XCTUnwrap(Scenario.named("as506-first-motion")).build(LaunchEffectsTests.system)
        if let c = sim.terminalCount, c.isHolding { c.resume(at: sim.time, in: sim) }
        var camera = OrbitCamera()
        if let focus = sim.focus {
            camera.target = .vessel(focus.id)
            camera.distance = max(focus.boundingRadius * 3, 30)
        }
        camera.update(sim: sim)
        sim.paused = false
        sim.stepBudget = nil
        let run = LaunchEffectsTests.Run(sim, camera)
        run.frame()
        return run
    }

    /// Flies `run` on to range time `at` in frames about `step` s apart.
    static func fly(_ run: LaunchEffectsTests.Run, to at: Double, step: Double,
                    each: ((LaunchEffectsTests.Run) -> Void)? = nil) {
        let n = max(1, Int(((at - (run.sim.time - zero)) / step).rounded()))
        let h = (at - (run.sim.time - zero)) / Double(n)
        for _ in 0..<n {
            run.sim.advance(by: h / run.sim.warp)
            run.realTime += h
            run.frame()
            each?(run)
        }
    }

    /// The chain's nodes at range time `t` in each frame run: at 2 Hz, at
    /// 1000× warp's frames (16.7 s apart), and rebuilt there.
    struct Snapshot {
        var t: Double
        var framed: [TrailColumn.Node]
        var head: PlumeAirflow.Handover?
        var airspeed: Double
        var now: Epoch
        /// P2's own column's Gaussian width where its fade ends (x + w), m.
        var p2WidthAtEnd: Double?
        /// The S-IC's members, the pad's deck they meet, and the pad's
        /// anchor then.
        var members: [PlumeMember]
        var deck: PlumeImpingement?
        var frame: AnchorFrame
        /// Its eighth of the lattice's step past `t` (0 at `t`), and the
        /// first node's serial.
        var phase = 0
        var first = 0
    }

    /// The times the joint is measured at, each at eight phases of the
    /// node lattice (frames an eighth of its step apart): the first in the
    /// split's ramp, the trail holding part of the exhaust.
    static let jointTimes = [19.5, 20, 30, 60, 75, 120]

    /// A node the frames laid from T+17 to 30 s, across the split's ramp:
    /// its epoch (T+, s), its share, and what the ground cloud's sources
    /// leave at its epoch on the frame's climb, 1 − (trench + deck).
    struct Laid {
        var t: Double
        var share: Double
        var left: Double
    }

    static var fine: [Snapshot] { flight.fine }

    static let flight: (fine: [Snapshot], ramp: [Laid]) = {
        let run = open()
        var out: [Snapshot] = [], ramp: [Laid] = []
        func record(_ run: LaunchEffectsTests.Run) {
            let t = run.sim.time - zero
            guard t > 17, t <= 30, run.epochs.count > 1, let sources = run.effects.groundSources else { return }
            let from = run.epochs[run.epochs.count - 2]
            for n in run.effects.trail.chain.nodes where n.laid > from {
                let s = sources(n.laid)
                ramp.append(Laid(t: n.laid - zero, share: n.share, left: 1 - (s.trench + s.deck)))
            }
        }
        for t in [3.0, 8, 19.5, 20, 30, 60, 75, 120] {
            fly(run, to: t, step: 0.5, each: record)
            out.append(snapshot(run, t: t, phase: 0))
            let nodes = run.effects.trail.chain.nodes
            guard jointTimes.contains(t), nodes.count > 1 else { continue }
            let step = nodes[nodes.count - 1].laid - nodes[nodes.count - 2].laid
            for k in 1..<8 {
                fly(run, to: t + Double(k) * step / 8, step: step / 8, each: record)
                out.append(snapshot(run, t: t, phase: k))
            }
        }
        return (out, ramp)
    }()

    static func snapshot(_ run: LaunchEffectsTests.Run, t: Double, phase: Int) -> Snapshot {
        let scene = run.scene!
        let own = scene.emitters.filter { $0.name.hasPrefix("S-IC engine") }
        let head = PlumeAirflow.trailHandover(own)
        var end: Double?
        let members = own.filter { !$0.isJet }.compactMap { PlumeLook.member($0, settings: PlumeSettings()) }
        if let h = head, let column = h.column, !members.isEmpty {
            let (origin, axis) = PlumeClusters.frame(members)
            if let m = PlumeClusters.merged(members, origin: origin, axis: axis) {
                let x = h.x + h.window - (m.member.exit - origin).dot(axis)
                let c = PlumeAirflow.column(m.member, atX: x, lineDensity: column.lineDensity)
                end = c.crossSection / (c.depth * (2 * Double.pi).squareRoot())
            }
        }
        return Snapshot(t: t, framed: run.effects.trail.chain.nodes, head: head,
                        airspeed: own.first?.relativeWind.length ?? 0, now: run.sim.time, p2WidthAtEnd: end,
                        members: members, deck: PlumeImpingement.deck(scene), frame: run.outputs.last!.anchors.first!.frame,
                        phase: phase,
                        first: run.effects.trail.chain.first)
    }

    /// `s`'s nodes as the frame draws them for a camera at `camera`
    /// (camera-relative world): faded in about its hand-over's window and
    /// merged far off (`TrailChain.lod`, about the joint unless not
    /// `aboutTheJoint`), in the world.
    static func drawn(_ s: Snapshot, camera: Vec3, aboutTheJoint: Bool = true) -> [GaussianMedium] {
        guard let h = s.head, let o = h.origin, let a = h.axis else { return [] }
        let back = s.frame.toWorld.transposed
        let window = TrailChain.Window(origin: back * (o - s.frame.origin), axis: back * a, range: h.fadeWindow)
        let items = TrailChain.drawn(s.framed, first: s.first, at: s.now, window: window)
        return TrailChain.lod(items, camera: back * (camera - s.frame.origin), window: aboutTheJoint ? window : nil).map { d in
            var g = d.medium
            g.centre = s.frame.world(g.centre)
            g.axisU = s.frame.toWorld * g.axisU
            g.axisV = s.frame.toWorld * g.axisV
            return g
        }
    }

    /// The extinction laid per 2 km of height (m² of cross-section), faded
    /// in at `now`.
    static func bands(_ nodes: [TrailColumn.Node], now: Epoch) -> [Int: Double] {
        var b: [Int: Double] = [:]
        for n in nodes {
            let band = Int((n.air.height / 2_000).rounded(.down))
            b[band, default: 0] += n.extinction(age: now - n.laid) * n.fade(age: now - n.laid)
        }
        return b
    }

    /// Nodes one spacing apart along the jet at the joint, laid in order,
    /// at T+30 and 60 s: through the air (the ground chord between two less
    /// the wind's drift between their epochs, as the wind carries them all)
    /// spacing V / (V + u) apart, u the jet's excess, along their tangent.
    func testNodesAreSpacedAlongThePathThroughTheAir() throws {
        for t in [30.0, 60] {
            let s = try XCTUnwrap(Self.fine.first { $0.t == t })
            let recent = s.framed.filter { s.now - $0.laid < 10 }
            XCTAssertGreaterThan(recent.count, 20)
            var ground = 0.0
            for (a, b) in zip(recent, recent.dropFirst()) {
                XCTAssertGreaterThan(b.laid - a.laid, 0)
                let seen = (b.position - a.position) - (a.wind + b.wind) * (0.5 * (b.laid - a.laid))
                // At the joint the jet runs the excess u on from the air.
                let u = b.coflow.state(age: 0).excess
                XCTAssertEqual(seen.length + u * (b.laid - a.laid), TrailChain.spacing, accuracy: 0.02 * TrailChain.spacing,
                               "T+\(t) s")
                XCTAssertGreaterThan(seen.normalized.dot(b.tangent), 0.998, "T+\(t) s")
                XCTAssertEqual(b.spacing, TrailChain.spacing)
                ground += (b.position - a.position).length
            }
            print(String(format: "TrailChainTests: T+%.0f s: %d nodes in 10 s, %.1f m of ground path apart",
                         t, recent.count, ground / Double(recent.count - 1)))
        }
    }

    /// The split with LR4's ground cloud across its ramp: every node the
    /// frames laid from T+17 to 30 s holds what the ground cloud's sources
    /// leave at its epoch, on the frame's climb (`LaunchEffects.sources`:
    /// 1 − (trench + deck)), to 1e-9, so the two sum to one. The ramp is
    /// crossed: some nodes hold part of the exhaust (5 to 95 %), and by
    /// T+30 s the trail holds all of it.
    func testNodesHoldWhatTheGroundCloudLeaves() throws {
        let ramp = Self.flight.ramp
        XCTAssertGreaterThan(ramp.count, 20)
        for n in ramp {
            XCTAssertEqual(n.share, n.left, accuracy: 1e-9, String(format: "T+%.2f s", n.t))
        }
        let part = ramp.filter { $0.share > 0.05 && $0.share < 0.95 }
        XCTAssertGreaterThan(part.count, 3, "nodes laid across the ramp")
        XCTAssertEqual(ramp.last?.share ?? 0, 1, accuracy: 1e-12, "all of it by T+30 s")
        let first = try XCTUnwrap(ramp.first)
        print(String(format: "TrailChainTests: the split: %d nodes laid from T+17 to 30 s, the first at T+%.2f s holding %.4f; %d holding 5-95 %% (T+%.2f-%.2f s); |share − left| at most %.1e",
                     ramp.count, first.t, first.share, part.count, part.first?.t ?? 0, part.last?.t ?? 0,
                     ramp.map { abs($0.share - $0.left) }.max() ?? 0))
    }

    /// The head at T+19.5, 30, 60 and 120 s (none at T+3 and 8 s: the
    /// exits below the deck, then the ground cloud holding the exhaust, the
    /// fountain bringing it all back to the pad): the nodes laid this second
    /// carry the frame's own hand-over (its column, so P2's width at the
    /// joint, and its window); as it finishes crossing the window, fully in,
    /// it is as wide as P2's own field where its fade ends (x + w), within
    /// 25 %: past the hand-over (capped at 85 % of the plume's built
    /// length) the jet still runs 120 m/s over the air, and both go on
    /// spreading.
    func testHeadCarriesTheHandover() throws {
        var checked = 0
        for s in Self.fine where s.t != 75 && s.phase == 0 {
            let newest = s.framed.filter { s.now - $0.laid < 1 }
            guard let head = s.head, let column = head.column, !newest.isEmpty else {
                print("TrailChainTests: T+\(s.t) s: no node yet (below the deck, or the ground cloud's)")
                continue
            }
            let n = try XCTUnwrap(newest.last)
            XCTAssertEqual(n.column, column, "T+\(s.t) s")
            XCTAssertEqual(n.window, 2 * head.window, accuracy: 1e-9)
            let columns = try XCTUnwrap(n.windowColumns)
            XCTAssertEqual(n.spread(age: 0).principal.major, columns.start.sigma, accuracy: 1e-9 * columns.start.sigma,
                           "P2's width at the window's start")
            // The newest node as it finishes crossing the window.
            let crossed = n
            let width = crossed.spread(age: crossed.fadeIn).principal.major
            let p2 = try XCTUnwrap(s.p2WidthAtEnd)
            XCTAssertEqual(crossed.fade(age: crossed.fadeIn), 1, accuracy: 1e-9)
            XCTAssertEqual(width, p2, accuracy: 0.25 * p2, "T+\(s.t) s")
            print(String(format: "TrailChainTests: T+%5.1f s: head σ %.1f m once in (P2's %.1f m at the joint, %.1f m at its fade's end), fade-in %.2f s over %.0f m, %d nodes",
                         s.t, width, crossed.startWidth, p2, crossed.fadeIn, crossed.window, s.framed.count))
            checked += 1
        }
        XCTAssertGreaterThanOrEqual(checked, 4)
    }

    /// The joint seen side-on along the axis, as drawn, from 2.5σ before
    /// P2's window to 2.5σ past it, at T+19.5 and 20 s (in the split's
    /// ramp), 30, 60, 75 and 120 s, each at eight phases of the node
    /// lattice: P2's merged far field handing over the trail's share s
    /// (`PlumeMember.handoverShare`, within 0.1 of the newest node's) and
    /// the trail's nodes fading in (each young node by where it is in the
    /// window, with P2's column there), each line's depth through P2's
    /// centreline across the axis; the trail as drawn for no camera
    /// (`TrailChain.media`, no merging) and as the frame draws it for
    /// cameras side-on at 1 and 2.5 km and 45° off the axis at 1, 2 and
    /// 3 km, ahead of the joint and behind it (`TrailChain.lod`).
    /// - The two fades sum to one: the handed share's 1 − R ((F − (1 − s)
    ///   F_own)/s) and the trail's own, its depth as drawn over the same
    ///   nodes fully in, unmerged (continued past the newest along its
    ///   line), the nodes as if each held all of the exhaust. Not exactly:
    ///   the nodes sample the ramp a local spacing apart (seen through σ
    ///   along 15 m), and across a short window the lattice's phase sets
    ///   most of what is left (the ramp's corners sampled, of order
    ///   h²/(σ 2w): at worst over the eight phases 6.8 % at T+19.5 s, a
    ///   41 m window, 5.8 % at 20 s, 5.0 % at 30 s, 2.5 % at 60 s, 1.6 % at
    ///   75 s and 0.45 % at 120 s); the column falling across the window
    ///   (the ramp seen through σ along a falling column is R less about
    ///   σ² f′ τ′/τ, f′ = 1/2w) the rest.
    /// - As PR1's puffs were held: P2's faded field and the trail over P2's
    ///   field ((1 − s) F_own + s: the share not handed over keeping P2's
    ///   own end), across the window, within 0.85 to 1.15; in the ramp
    ///   over 0.8, the nodes crossing the window having been laid up to a
    ///   quarter of a second before at a smaller share than P2 hands over
    ///   now (0.815 at T+19.5 s). The trail carries what P2 hands over at
    ///   each node's own share within 0.85 to 1.15 at every time. Where the
    ///   trail holds under 5 % (the exits under the fountain's penetration,
    ///   about 400 m of climb, to T+18.85 s) there is no joint to hold.
    /// - Merged for any of the cameras the same: about the joint no node
    ///   fading in is merged, nor a run past its end longer than a third
    ///   of its distance from it (the control, merged as if the joint were
    ///   not there, shows what that keeps out).
    /// - The trail's column at the window's middle, its nodes holding all
    ///   of the exhaust, is P2's within 10 %.
    func testJointsFadesSumToOneSideOn() throws {
        struct Row {
            var t: Double
            var camera: String
            var worst = 0.0, lowest = Double.infinity, highest = 0.0, phases = 0
            var carriedLowest = Double.infinity, carriedHighest = 0.0, ramp = false
        }
        var rows: [Row] = []
        func record(_ t: Double, _ camera: String, worst: Double, lowest: Double, highest: Double,
                    carried: (Double, Double), ramp: Bool) {
            if let i = rows.firstIndex(where: { $0.t == t && $0.camera == camera }) {
                rows[i].worst = max(rows[i].worst, worst)
                rows[i].lowest = min(rows[i].lowest, lowest)
                rows[i].highest = max(rows[i].highest, highest)
                rows[i].carriedLowest = min(rows[i].carriedLowest, carried.0)
                rows[i].carriedHighest = max(rows[i].carriedHighest, carried.1)
                rows[i].ramp = rows[i].ramp || ramp
                rows[i].phases += 1
            } else {
                rows.append(Row(t: t, camera: camera, worst: worst, lowest: lowest, highest: highest, phases: 1,
                                carriedLowest: carried.0, carriedHighest: carried.1, ramp: ramp))
            }
        }
        for s in Self.fine where Self.jointTimes.contains(s.t) {
            let cluster = PlumeClusters.cluster(s.members, deck: s.deck)
            let merged = try XCTUnwrap(cluster.merged), head = try XCTUnwrap(s.head)
            // P2 hands over the trail's share of its exhaust (1 − share R):
            // its own, at the exits now, the newest node's within a node's
            // laying of it.
            let handed = merged.handoverShare
            let start = (merged.exit - cluster.origin).dot(cluster.axis)
            let window = try XCTUnwrap(merged.handoverFade), sigma = merged.handoverAlong
            XCTAssertEqual(sigma, TrailChain.jointAlong)
            XCTAssertEqual(window.lowerBound, head.x - head.window, accuracy: 1e-9)
            XCTAssertEqual(window.upperBound, head.x + head.window, accuracy: 1e-9)
            let joint = cluster.origin + cluster.axis * head.x
            // The trail's share of the exhaust there (LR4's ground cloud
            // holding the rest): the column across the window is P2's
            // faded field and that share of P2's unfaded field faded in.
            let share = s.framed.last?.share ?? 0
            XCTAssertEqual(handed, share, accuracy: 0.1, "T+\(s.t) s: P2's share and the newest node's")
            guard share >= 0.05 else {
                if s.phase == 0 {
                    print(String(format: "TrailChainTests: T+%5.1f s: the trail holds %.3f of the exhaust (the ground cloud the rest): no joint",
                                 s.t, share))
                }
                continue
            }
            func near(_ media: [GaussianMedium]) -> [GaussianMedium] {
                media.filter { ($0.centre - joint).length < 3_000 + 3 * max($0.sigma.x, $0.sigma.y, $0.sigma.z) }
            }
            // The line fully in, continued past its newest node towards
            // the vehicle (copies of it along its line, its local spacing
            // apart), as the weight R of a line laid on is reckoned; and the
            // same nodes holding all of the exhaust, for the trail's local
            // share across the window, its column over theirs (in the ramp
            // each node holds its own, neighbours a few percent apart).
            func line(_ nodes: [TrailColumn.Node]) -> [GaussianMedium] {
                var full = TrailChain.media(nodes, at: s.now, in: s.frame, faded: false)
                if let newest = full.last, let node = nodes.last {
                    let spacing = node.section(age: s.now - node.laid).spacing
                    for k in 1...6 {
                        var g = newest
                        g.centre = g.centre + g.axisU * (spacing * Double(k))
                        full.append(g)
                    }
                }
                return near(full)
            }
            var holdingAll = s
            holdingAll.framed = s.framed.map { n -> TrailColumn.Node in
                var n = n
                n.share = 1
                return n
            }
            let full = line(s.framed), unshared = line(holdingAll.framed)
            func p2(_ xm: Double, faded: Bool, own: Bool = false) -> Double {
                var m = merged
                if own {
                    // Its own end alone: the share not handed over.
                    m.handoverFade = nil
                } else if !faded {
                    m.length = 1e9
                    m.fadeStart = nil
                    m.handoverFade = nil
                }
                let e = m.fieldExtent(atX: xm), n = 96, dr = e / Double(n)
                return (0..<n).reduce(0.0) { t, i in t + 2 * m.sample(x: xm, r: (Double(i) + 0.5) * dr).extinction * dr }
            }
            func trail(_ media: [GaussianMedium], _ xm: Double) -> Double {
                let centre = merged.centre(atX: xm), far = 10 * merged.fieldExtent(atX: xm) + 500
                return media.reduce(0.0) { t, g in
                    t + g.depth(origin: centre - cluster.u * far, direction: cluster.u, from: 0, to: 2 * far)
                }
            }
            let lo = window.lowerBound - 2.5 * sigma, hi = window.upperBound + 2.5 * sigma
            let samples = (0...60).map { k
                -> (x: Double, xm: Double, fade: Double, whole: Double, unfaded: Double, own: Double, local: Double) in
                let x = lo + (hi - lo) * Double(k) / 60, xm = x - start, unfaded = p2(xm, faded: false)
                let whole = trail(unshared, xm)
                return (x, xm, p2(xm, faded: true) / unfaded, whole, unfaded, p2(xm, faded: false, own: true) / unfaded,
                        whole > 1e-12 ? trail(full, xm) / whole : handed)
            }
            var cameras: [(String, Vec3?, Bool)] = [("no merging", nil, true), ("side-on 1 km", joint + cluster.u * 1_000, true),
                                                     ("side-on 2.5 km", joint + cluster.u * 2_500, true)]
            for d in [1_000.0, 2_000, 3_000] {
                cameras.append(("45° ahead \(Int(d / 1_000)) km", joint + (cluster.u - cluster.axis).normalized * d, true))
                cameras.append(("45° behind \(Int(d / 1_000)) km", joint + (cluster.u + cluster.axis).normalized * d, true))
            }
            // The control: merged as the joint were not there.
            cameras.append(("2.5 km, no joint rule", joint + cluster.u * 2_500, false))
            for (label, camera, about) in cameras {
                func draw(_ s: Snapshot) -> [GaussianMedium] {
                    camera.map { Self.drawn(s, camera: $0, aboutTheJoint: about) }
                        ?? TrailChain.media(s.framed, at: s.now, in: s.frame, head: head)
                }
                let media = draw(s), drawn = near(media), drawnWhole = near(draw(holdingAll))
                if s.phase == 0 && camera != nil && about && label.hasPrefix("side-on 2.5") {
                    let started = ProcessInfo.processInfo.systemUptime
                    for _ in 0..<5 { _ = Self.drawn(s, camera: camera!) }
                    let ms = (ProcessInfo.processInfo.systemUptime - started) / 5 * 1e3
                    print(String(format: "TrailChainTests: T+%.1f s: %d nodes drawn as %d media from %@ in %.2f ms",
                                 s.t, s.framed.count, media.count, label, ms))
                    if s.framed.count > 20 { XCTAssertLessThan(media.count, s.framed.count, "T+\(s.t) s: merged far off") }
                }
                var worst = 0.0, lowest = Double.infinity, highest = 0.0, carriedLowest = Double.infinity, carriedHighest = 0.0
                for x in samples {
                    guard x.whole > 1e-6 else {
                        XCTAssertEqual(x.fade, (1 - handed) * x.own + handed, accuracy: 0.015, "T+\(s.t) s, x \(x.x) m: no trail yet")
                        continue
                    }
                    let t = trail(drawn, x.xm)
                    // The handed share's own fade, 1 − R, against the trail's R.
                    let handedFade = (x.fade - (1 - handed) * x.own) / handed
                    worst = max(worst, abs(1 - handedFade - trail(drawnWhole, x.xm) / x.whole))
                    // Across the window itself, as PR1's puffs were held: P2's
                    // field and the trail over P2's (its own end on the share
                    // not handed over); and the trail carrying what P2 hands
                    // over at each node's own share (in the ramp, the nodes
                    // crossing the window were laid at a smaller share).
                    if window.contains(x.x) {
                        let total = (x.fade + t / x.unfaded) / ((1 - handed) * x.own + handed)
                        lowest = min(lowest, total)
                        highest = max(highest, total)
                        let carried = (x.fade + t / x.unfaded) / (x.fade + x.local * (1 - handedFade))
                        carriedLowest = min(carriedLowest, carried)
                        carriedHighest = max(carriedHighest, carried)
                    }
                }
                record(s.t, label, worst: worst, lowest: lowest, highest: highest, carried: (carriedLowest, carriedHighest),
                       ramp: handed < 1)
            }
            if s.phase == 0 {
                let mid = head.x - start, held = trail(full, mid), all = trail(unshared, mid)
                let continuity = all / p2(mid, faded: false)
                XCTAssertEqual(continuity, 1, accuracy: 0.1, "T+\(s.t) s")
                print(String(format: "TrailChainTests: T+%5.1f s: window %.0f-%.0f m, the trail's share %.3f at the head, %.3f at the middle, P2's %.3f; its column there %.3f of P2's times that",
                             s.t, window.lowerBound, window.upperBound, share, held / all, handed, continuity))
            }
        }
        print("TrailChainTests: the joint across 8 lattice phases: T+, camera, sum within (worst), P2's faded field and the trail over P2's field across the window (lowest to highest), the trail carrying what P2 hands over (lowest to highest)")
        let bound: [Double: Double] = [19.5: 0.07, 20: 0.07, 30: 0.055, 60: 0.03, 75: 0.02, 120: 0.006]
        for r in rows {
            print(String(format: "TrailChainTests:   T+%5.1f s  %-22@ %d phases  %.4f  %.3f to %.3f  %.3f to %.3f", r.t, r.camera,
                         r.phases, r.worst, r.lowest, r.highest, r.carriedLowest, r.carriedHighest))
            XCTAssertEqual(r.phases, 8, "T+\(r.t) s, \(r.camera)")
            guard !r.camera.hasSuffix("no joint rule") else { continue }
            XCTAssertLessThan(r.worst, bound[r.t] ?? 0, "T+\(r.t) s, \(r.camera)")
            XCTAssertGreaterThan(r.carriedLowest, 0.85, "T+\(r.t) s, \(r.camera)")
            XCTAssertLessThan(r.carriedHighest, 1.15, "T+\(r.t) s, \(r.camera)")
            // In the ramp the nodes crossing the window hold less than P2
            // hands over now, a lag of up to a quarter of a second.
            XCTAssertGreaterThan(r.lowest, r.ramp ? 0.8 : 0.85, "T+\(r.t) s, \(r.camera)")
            XCTAssertLessThan(r.highest, 1.15, "T+\(r.t) s, \(r.camera)")
        }
        let times = Set(rows.map(\.t))
        XCTAssertEqual(rows.count, times.count * 10)
        XCTAssertTrue(times.isSuperset(of: Set(Self.jointTimes)), "\(times.sorted())")
    }

    /// The same column at 1000× warp (frames 16.7 s apart) and rebuilt at
    /// T+75 s as from frames at 2 Hz: the nodes' count within 3 % (each
    /// node's step follows its hand-over's jet, the model's off the frames)
    /// and the
    /// extinction laid in each 2 km of height within 8 % (where the frames
    /// take the live hand-over the others take the model's, within 6 %).
    /// Printed: what laying costs on the CPU, the rebuild's frame (every
    /// effect) and each node's own construction (its moments' table), and
    /// the most nodes one 1000× warp frame lays.
    func testWarpAndRebuildLayTheSameColumn() throws {
        let fine = try XCTUnwrap(Self.fine.first { $0.t == 75 })
        let warped = Self.open()
        Self.fly(warped, to: 75, step: 1_000.0 / 60)
        let rebuilt = LaunchEffectsTests.Run(warped.sim, warped.camera)
        let started = ProcessInfo.processInfo.systemUptime
        rebuilt.frame()
        let rebuildTime = ProcessInfo.processInfo.systemUptime - started
        let nodes = rebuilt.effects.trail.chain.nodes
        let built = ProcessInfo.processInfo.systemUptime
        let copies = nodes.map { n in
            TrailColumn.Node(laid: n.laid, position: n.position, tangent: n.tangent, up: n.up, wind: n.wind, spacing: n.spacing,
                             column: n.column, coflow: n.coflow, heat: n.heat, air: n.air, window: n.window,
                             acceleration: n.acceleration, share: n.share, windowColumns: n.windowColumns,
                             windowBurn: n.windowBurn)
        }
        let perNode = (ProcessInfo.processInfo.systemUptime - built) / Double(max(nodes.count, 1))
        XCTAssertEqual(copies, nodes)
        // The warped run's own frames: the effects' whole frame (the
        // hand-over's model per new height bin, the path's integration and
        // lattice, the nodes, the media), the worst of them.
        let laidIn = warped.epochs.indices.dropFirst().map { k in
            warped.effects.trail.chain.nodes.filter { $0.laid > warped.epochs[k - 1] && $0.laid <= warped.epochs[k] }.count
        }
        let worst = try XCTUnwrap(warped.frameTimes.indices.dropFirst().max { warped.frameTimes[$0] < warped.frameTimes[$1] })
        print(String(format: "TrailChainTests: laying: the rebuild's frame %.0f ms (%d nodes); a node %.1f µs to build; the worst 1000× warp frame %.1f ms (the effects' whole frame, %d nodes laid; the nodes' construction alone %.1f ms)",
                     rebuildTime * 1e3, nodes.count, perNode * 1e6, warped.frameTimes[worst] * 1e3, laidIn[worst - 1],
                     Double(laidIn[worst - 1]) * perNode * 1e3))
        let want = Self.bands(fine.framed, now: fine.now)
        for (label, nodes) in [("1000× warp", warped.effects.trail.chain.nodes), ("rebuilt", rebuilt.effects.trail.chain.nodes)] {
            XCTAssertEqual(Double(nodes.count), Double(fine.framed.count), accuracy: 0.03 * Double(fine.framed.count), label)
            let got = Self.bands(nodes, now: fine.now)
            for (band, w) in want where w > 0.05 * (want.values.max() ?? 0) {
                XCTAssertEqual(got[band] ?? 0, w, accuracy: 0.08 * w, "\(label), \(2 * band)-\(2 * band + 2) km")
            }
            print("TrailChainTests: \(label): \(nodes.count) nodes against \(fine.framed.count)")
        }
    }

    /// Far from the camera runs of nodes are drawn as one (`TrailChain.lod`):
    /// a straight line of 1,200 nodes 25 m apart (σ 15 m along, 40 and
    /// 30 m across), 100 m to 30 km long:
    /// - from a camera beside its start looking down it, it is drawn in a
    ///   tenth as many media, the nearest as nodes; every merged run keeps
    ///   its extinction, albedo and asymmetry; a ray down the line within
    ///   a few degrees of its axis crosses at most 40 boxes, against
    ///   hundreds of nodes: four runs a doubling of the distance (8.5
    ///   doublings from 100 m to 30 km; the plan's estimate of 25 took
    ///   fewer), and the nearest nodes;
    /// - seen side-on from 30 km, its runs are at most about two of its
    ///   widths long, and its depth along it is the nodes' within 3 % up to
    ///   two runs from its ends;
    /// - the runs are aligned on the serials: dropping the first node
    ///   changes no run but the first's.
    func testFarNodesMergeAsOneLine() throws {
        var items: [TrailChain.Item] = []
        func mass(_ g: GaussianMedium) -> Double { g.peakExtinction * pow(2 * Double.pi, 1.5) * g.sigma.x * g.sigma.y * g.sigma.z }
        var line = 0.0
        for k in 0..<1_200 {
            let g = GaussianMedium(centre: Vec3(100 + 25 * Double(k), 0, 0), axisU: .unitX, axisV: .unitY,
                                   sigma: Vec3(15, 40, 30), peakExtinction: 2e-3, albedo: Spectrum3(repeating: 0.6),
                                   asymmetry: 0.35)
            line = mass(g) / 25 / (2 * Double.pi * 40 * 30)
            items.append((k + 7, TrailChain.Drawn(medium: g, linePeak: line), 1))
        }
        let before = items.reduce(0) { $0 + mass($1.drawn.medium) }, nodes = items.map(\.drawn.medium)
        // Down the line.
        let down = Vec3(0, -50, 0), drawn = TrailChain.lod(items, camera: down), merged = drawn.map(\.medium)
        for d in drawn { XCTAssertEqual(d.linePeak, line, accuracy: 1e-9 * line, "a uniform line's line, merged or not") }
        XCTAssertEqual(merged.reduce(0) { $0 + mass($1) }, before, accuracy: 1e-9 * before)
        XCTAssertLessThan(merged.count, items.count / 10)
        XCTAssertEqual(merged.first?.sigma.x, 15, "near the camera, the nodes themselves")
        for g in merged {
            XCTAssertEqual(g.albedo.g, 0.6, accuracy: 1e-12)
            XCTAssertEqual(g.asymmetry, 0.35, accuracy: 1e-12)
        }
        for angle in [0.5, 1.0, 2.0] {
            let d = Vec3(cos(angle * .pi / 180), sin(angle * .pi / 180), 0)
            let crossed = merged.filter { $0.box(origin: down, direction: d) != nil }.count
            print("TrailChainTests: a ray \(angle)° off the line crosses \(crossed) of \(merged.count) boxes (\(nodes.filter { $0.box(origin: down, direction: d) != nil }.count) nodes)")
            XCTAssertLessThanOrEqual(crossed, 40)
        }
        // Side-on.
        let side = Vec3(15_000, -30_000, 0), across = TrailChain.lod(items, camera: side).map(\.medium)
        XCTAssertEqual(across.reduce(0) { $0 + mass($1) }, before, accuracy: 1e-9 * before)
        let longest = across.map(\.sigma.x).max() ?? 0
        XCTAssertLessThan(longest, 0.6 * 2 * 40 / 0.89 + 1, "side-on, runs about two widths long")
        func depth(_ media: [GaussianMedium], _ x: Double) -> Double {
            media.reduce(0) { $0 + $1.depth(origin: Vec3(x, -500, 0), direction: .unitY, from: 0, to: 1_000) }
        }
        var worst = 0.0
        for x in stride(from: 100 + 4 * longest, through: 30_075 - 4 * longest, by: 10) {
            worst = max(worst, abs(depth(across, x) / depth(nodes, x) - 1))
        }
        print(String(format: "TrailChainTests: %d nodes drawn as %d media down the line, %d side-on; side-on within %.4f of the nodes' line",
                     items.count, merged.count, across.count, worst))
        XCTAssertLessThan(worst, 0.03)
        let shifted = TrailChain.lod(Array(items.dropFirst()), camera: down).map(\.medium)
        XCTAssertEqual(Array(shifted.suffix(merged.count - 1)), Array(merged.suffix(merged.count - 1)))
    }

    /// Nodes closed up as the jet slows to the air (here 10 m apart, σ 6 m
    /// along) merge by their local spacing: a uniform line 30 km long seen
    /// down it is drawn in about as many media as at 25 m (within 25 %:
    /// each run as long as its distance allows, not 10/25 of it), and every
    /// medium's line is the line's own, C over the local spacing, merged or
    /// not (the shadows through it do not step where the strides double).
    func testClosedUpNodesMergeByTheirSpacing() {
        func line(spacing: Double) -> [TrailChain.Item] {
            (0..<Int(30_000 / spacing)).map { k in
                let g = GaussianMedium(centre: Vec3(100 + spacing * Double(k), 0, 0), axisU: .unitX, axisV: .unitY,
                                       sigma: Vec3(0.6 * spacing, 40, 30), peakExtinction: 2e-3,
                                       albedo: Spectrum3(repeating: 0.6), asymmetry: 0.35)
                return (k + 3, TrailChain.Drawn(medium: g, linePeak: TrailChain.linePeak(g)), 1)
            }
        }
        let down = Vec3(0, -50, 0)
        let wide = TrailChain.lod(line(spacing: 25), camera: down), close = line(spacing: 10)
        let drawn = TrailChain.lod(close, camera: down)
        let want = close[0].drawn.linePeak
        XCTAssertEqual(want, line(spacing: 25)[0].drawn.linePeak, accuracy: 1e-12 * want, "C per metre, however close")
        for d in drawn { XCTAssertEqual(d.linePeak, want, accuracy: 1e-9 * want) }
        XCTAssertEqual(Double(drawn.count), Double(wide.count), accuracy: 0.25 * Double(wide.count))
        print("TrailChainTests: 30 km of nodes 10 m apart drawn as \(drawn.count) media down the line (\(wide.count) at 25 m)")
    }

}
