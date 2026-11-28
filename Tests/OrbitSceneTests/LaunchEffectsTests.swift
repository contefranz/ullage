import Foundation
import XCTest
import OrbitCore
@testable import OrbitScene

/// P4's launch effects on the CPU: the ignition against the FER, the pad's
/// exhaust shares, the pre-aged pad at scenario start, a rebuilt history
/// against the frames that lead to it, the umbilicals' and the frost's
/// timing, and the trail drifting on AS-506's sounding.
final class LaunchEffectsTests: XCTestCase {
    static let system = try! SolarSystem.bundled()
    static let viewport = RenderScene.Viewport(width: 640, height: 400)

    // MARK: Helpers

    /// Opens a scenario; a terminal count holding is resumed at once, so
    /// that its T−0 falls on the launch's historic range zero.
    func open(_ id: String = "as506-first-motion") throws -> (Simulation, OrbitCamera) {
        let sim = try XCTUnwrap(Scenario.named(id)).build(Self.system)
        if let c = sim.terminalCount, c.isHolding { c.resume(at: sim.time, in: sim) }
        var camera = OrbitCamera()
        if let focus = sim.focus {
            camera.target = .vessel(focus.id)
            camera.distance = max(focus.boundingRadius * 3, 30)
        }
        camera.update(sim: sim)
        return (sim, camera)
    }

    /// Moves the simulation on by `seconds` of its own time.
    func advance(_ sim: Simulation, _ seconds: Double) {
        sim.paused = false
        sim.stepBudget = nil
        var left = seconds
        while left > 1e-9 {
            sim.advance(by: min(5, left) / sim.warp)
            left -= min(5, left)
        }
    }

    /// A session with P4's producer, and the frames it ran.
    final class Run {
        let sim: Simulation
        let camera: OrbitCamera
        let extractor = SceneExtractor()
        let effects = LaunchEffects()
        let session: EffectSession
        var realTime = 0.0
        var outputs: [EffectFrameOutput] = []
        /// Each output's epoch, and how long its effects' frame took (s).
        var epochs: [Epoch] = []
        var frameTimes: [Double] = []
        var scene: RenderScene?

        init(_ sim: Simulation, _ camera: OrbitCamera) {
            self.sim = sim
            self.camera = camera
            session = EffectSession(producers: [effects])
        }

        @discardableResult
        func frame() -> EffectFrameOutput {
            var camera = self.camera
            camera.update(sim: sim)
            let scene = extractor.extract(sim: sim, camera: camera, viewport: LaunchEffectsTests.viewport,
                                          realTime: realTime)
            self.scene = scene
            let started = ProcessInfo.processInfo.systemUptime
            let out = session.frame(scene, settings: ParticleSettings())
            frameTimes.append(ProcessInfo.processInfo.systemUptime - started)
            outputs.append(out)
            epochs.append(sim.time)
            return out
        }

        func requests(_ material: String, in out: EffectFrameOutput? = nil) -> [EmitRequest] {
            let all = out.map { [$0] } ?? outputs
            return all.flatMap { o in o.requests.filter { o.materials[$0.material].name == material } }
        }

        func count(_ material: String) -> Int { requests(material).reduce(0) { $0 + $1.count } }

    }

    /// The particles of `name` the frames emitted that are still alive now,
    /// each weighted by the chance it outlives its age (lifetimes uniform
    /// in `life`).
    func alive(_ run: Run, _ name: String, life: ClosedRange<Double>) -> Double {
        zip(run.outputs, run.epochs).reduce(0.0) { sum, o in
            let since = run.sim.time - o.1
            return sum + run.requests(name, in: o.0).reduce(0.0) { s, r in
                let age = since + 0.5 * (r.ages.lowerBound + r.ages.upperBound)
                return s + Double(r.count) * min(1, max(0, (life.upperBound - age) / (life.upperBound - life.lowerBound)))
            }
        }
    }

    /// Runs frames every `step` s of simulation time to `until` s from now.
    func fly(_ run: Run, step: Double, for seconds: Double, test: LaunchEffectsTests) {
        var t = 0.0
        while t < seconds - 1e-9 {
            let h = min(step, seconds - t)
            test.advance(run.sim, h)
            run.realTime += h
            t += h
            run.frame()
        }
    }

    // MARK: The ignition

    /// FER-506's start as the count plans it (`PadIgnition`, the core's
    /// `TerminalCount.Plan.as506`): the five F-1s' flow from their start
    /// commands to first motion is FER Table 20-9's 39,307 kg (H) at the
    /// flow AS-506's engines have at first motion, 32,563 kg of it with
    /// thrust; the first chamber lights at T−3.05 s, all are at full thrust
    /// by T−1.4 s, 1-2-2.
    func testIgnitionBurnsTheFERsBuildup() throws {
        let v = VesselLibrary.saturnV()
        let engines = v.parts.flatMap(\.thrusters).filter { $0.name.hasPrefix("S-IC engine") }
        XCTAssertEqual(engines.count, 5)
        let flow = engines[0].currentRating.massFlow
        let fm = LC39A.Countdown.apollo11.firstMotion
        XCTAssertEqual(fm, 0.30, accuracy: 1e-6)
        let plan = PadIgnition.plan
        var mass = 0.0, thrusting = 0.0
        for i in plan.starts.indices {
            var t = PadIgnition.firstCommand - 1
            let h = 1e-3
            while t < fm {
                mass += flow * plan.flowFraction(i, rangeTime: t + h / 2) * h
                thrusting += flow * plan.fraction(i, rangeTime: t + h / 2) * h
                t += h
            }
        }
        XCTAssertEqual(mass, 39_307, accuracy: 3, "FER Table 20-9's thrust buildup")
        XCTAssertEqual(thrusting, 32_563, accuracy: 3)
        XCTAssertEqual(PadIgnition.firstCommand, -6.4, accuracy: 1e-12)
        XCTAssertEqual(PadIgnition.thrustBuildup, -3.05, accuracy: 1e-12)
        XCTAssertEqual(PadIgnition.thrustFraction(rangeTime: -3.05 - 1e-6), 0)
        XCTAssertEqual(PadIgnition.thrustFraction(rangeTime: -1.4), 1, accuracy: 1e-12, "full thrust by T−1.4 s")
        XCTAssertEqual(PadIgnition.thrustFraction(rangeTime: -2.85), 0.2 / PadIgnition.rampTime / 5, accuracy: 1e-12,
                       "the centre engine first (1-2-2)")
        XCTAssertEqual(PadIgnition.integral(from: PadIgnition.thrustBuildup, to: fm) * 5 * flow, thrusting, accuracy: 3)
    }

    /// Down the opening while the vehicle stands on the pad; onto the deck
    /// as the jets outgrow it (P2's per-jet geometry); all of it reaching
    /// the pad until the climb nears the jets' fountain penetration (Turner
    /// 1966: about 400 m at the rated flow), none from where the jets'
    /// momentum is spent (about 500 m).
    func testPadExhaustShares() {
        let pad = PadExhaust.shares(exitHeight: PadExhaust.exitHeightOnPad)
        XCTAssertEqual(pad.trench, 1, accuracy: 1e-12)
        XCTAssertEqual(pad.deck, 0, accuracy: 1e-12)
        var last = pad
        for climb in stride(from: 5.0, through: 1_500, by: 5) {
            let s = PadExhaust.shares(exitHeight: PadExhaust.exitHeightOnPad + climb)
            XCTAssertLessThanOrEqual(s.total, last.total + 1e-12, "fades with climb")
            XCTAssertLessThanOrEqual(s.trench, last.trench + 1e-12)
            XCTAssert((0...1).contains(s.trench) && (0...1).contains(s.deck))
            last = s
        }
        // P2's members at that height meet the deck with the same share.
        for h in [20.0, 40, 65] {
            let (members, deck) = GroundCloudFieldTests.p2(climb: h - PadExhaust.exitHeightOnPad)
            let p2 = members.reduce(0.0) { $0 + (deck.meeting($1)?.deckShare ?? 0) } / Double(members.count)
            XCTAssertEqual(PadExhaust.shares(exitHeight: h).deck, p2, accuracy: 1e-9, "one model at \(h) m")
        }
        XCTAssertEqual(PadExhaust.shares(exitHeight: 20).deck, 0, accuracy: 1e-9, "the jets still inside the opening")
        XCTAssertGreaterThan(PadExhaust.shares(exitHeight: 65).deck, 0.2, "the deck takes a share at 65 m")
        let zm = PadExhaust.penetration()
        XCTAssertEqual(PadExhaust.shares(exitHeight: 0.99 * zm).total, 1, accuracy: 1e-12)
        XCTAssertEqual(PadExhaust.shares(exitHeight: PadExhaust.penetration(constant: PadExhaust.momentumConstant)).total, 0,
                       accuracy: 1e-12)
        XCTAssertEqual(PadExhaust.trenchExits.map(\.direction.x), [1, -1], "north and south")
    }

    // MARK: Pre-ageing and rebuilt histories

    /// The jets' eddies a second out of an exit at range time `t`, as the
    /// producer emits them at full flow on the pad (`GroundCloud`).
    static func jetRate(at t: Double) -> Double {
        let s = GroundCloud.Sources(exhaust: LiftoffRise.flow * PadIgnition.thrustFraction(rangeTime: t),
                                    thrust: LiftoffRise.thrust * PadIgnition.thrustFraction(rangeTime: t),
                                    trench: 1, deck: 0, trenchWater: PadExhaust.trenchWater * GroundCloud.gallon / 60,
                                    deckWater: 0)
        let air = Self.deckAir
        let f = GroundCloud.side(s, density: air.rho, ambient: air.temperature)
        let x = GroundCloud.exitDistance, eddy = LaunchEffects.jetEddy * GroundCloud.jetSpread * x
        return LaunchEffects.jetFill * GroundCloud.jetVolume * f.momentum.squareRoot() * x / (4 / 3 * .pi * pow(eddy, 3))
    }

    static let deckAir: (rho: Double, temperature: Double) = {
        let sim = Simulation(system: system, time: VesselLibrary.apollo11RangeZero)
        VesselLibrary.apollo11OnPad(in: sim)
        let a = AirProfile(sim.atmosphere(of: sim.system.earth)!).sample(altitude: LC39A.placement().height)
        return (a.density, a.temperature)
    }()

    /// AS-506's first-motion stand opens with what the count's start put
    /// out: the trench's jets since the first chamber lit (3.35 s before
    /// first motion), at their true ages, as many as the jets' volume flux
    /// gives; the gas generators' dark smoke since the first start command;
    /// the two clouds' eddies; the LOX tank's fog and the umbilicals'
    /// trickle; ice shaken off. Nothing more while paused.
    func testPadOpensPreAged() throws {
        let (sim, camera) = try open()
        let run = Run(sim, camera)
        let out = run.frame()
        let exhaust = run.requests("p4 pad exhaust", in: out)
        XCTAssertFalse(exhaust.isEmpty)
        let fm = LC39A.Countdown.apollo11.firstMotion
        let oldest = exhaust.map(\.ages.upperBound).max()!
        let span = fm - PadIgnition.thrustBuildup
        XCTAssertLessThanOrEqual(oldest, span + 1e-6)
        XCTAssertGreaterThan(oldest, span - 0.6)
        XCTAssertEqual(exhaust.map(\.ages.lowerBound).min()!, 0, accuracy: 1e-6)
        var expected = 0.0, t = PadIgnition.thrustBuildup
        while t < fm { expected += 2 * Self.jetRate(at: t + 5e-4) * 1e-3; t += 1e-3 }
        XCTAssertEqual(Double(exhaust.reduce(0) { $0 + $1.count }), expected, accuracy: max(3, 0.02 * expected))
        XCTAssertGreaterThan(run.count("p4 start smoke"), 50, "the gas generators' smoke")
        XCTAssertGreaterThan(run.count("p4 ground cloud"), 20, "the jets' clouds")
        XCTAssertGreaterThan(run.count("p4 cold vapour"), 50, "the LOX tank's fog and the umbilicals' trickle")
        XCTAssertGreaterThan(run.count("p4 ice slab") + run.count("p4 ice flake"), 0, "ice shaken off at ignition")
        XCTAssertTrue(run.effects.trail.chain.nodes.isEmpty, "no trail on the pad")
        // One anchor at the deck, fixed to the Earth.
        XCTAssertEqual(out.anchors.count, 1)
        let anchor = try XCTUnwrap(out.anchors.first?.frame)
        XCTAssertFalse(anchor.fallsFreely)
        XCTAssertEqual(anchor.altitude, LC39A.placement().height, accuracy: 0.5)
        // Paused: nothing more.
        sim.paused = true
        run.realTime += 1
        XCTAssertTrue(run.frame().requests.isEmpty)
    }

    /// A snapshot's first frame at T+8 s rebuilds the pad's history: about
    /// the jets' eddies the frames to it emitted, and the clouds'; the
    /// umbilicals burst once in both.
    func testRebuiltHistoryMatchesTheFrames() throws {
        let (sim, camera) = try open()
        let run = Run(sim, camera)
        run.frame()
        fly(run, step: 1.0 / 30, for: 8, test: self)
        let fresh = Run(sim, camera)
        let rebuilt = fresh.frame()
        for name in ["p4 pad exhaust", "p4 ground cloud"] {
            // The eddies alive now: the frames' that have not outlived their lives.
            let life = name == "p4 pad exhaust" ? ParticleLifetimes.padExhaust : ParticleLifetimes.groundCloud
            let framed = alive(run, name, life: life)
            let again = fresh.requests(name, in: rebuilt).reduce(0.0) { s, r in
                let age = 0.5 * (r.ages.lowerBound + r.ages.upperBound)
                return s + Double(r.count) * min(1, max(0, (life.upperBound - age) / (life.upperBound - life.lowerBound)))
            }
            XCTAssertEqual(again, framed, accuracy: max(6, 0.1 * framed), name)
            XCTAssertGreaterThan(again, 20, name)
            let oldest = fresh.requests(name, in: rebuilt).map(\.ages.upperBound).max()!
            XCTAssertLessThanOrEqual(oldest, 8 + LC39A.Countdown.apollo11.firstMotion - PadIgnition.firstCommand + 1e-6)
        }
        // The umbilicals' bursts are in both, once each.
        XCTAssertEqual(run.requests("p4 cold vapour").filter { $0.count == LaunchEffects.umbilicalBurst }.count, 5)
        XCTAssertEqual(fresh.requests("p4 cold vapour").filter { $0.count == LaunchEffects.umbilicalBurst }.count, 5)
    }

    /// Each in-flight umbilical bursts once, in the frame whose interval
    /// holds the liftoff switch, at its true age: where the count found the
    /// vehicle's 3/4 in of rise (`TerminalCount.liftoffSwitch`).
    func testUmbilicalBurstsAtTheLiftoffSwitch() throws {
        let (sim, camera) = try open()
        let run = Run(sim, camera)
        run.frame()
        var bursts: [(epoch: Epoch, request: EmitRequest)] = []
        for _ in 0..<30 {
            advance(sim, 0.1)
            run.realTime += 0.1
            let out = run.frame()
            for r in run.requests("p4 cold vapour", in: out) where r.count == LaunchEffects.umbilicalBurst {
                bursts.append((sim.time, r))
            }
        }
        let switchEpoch = try XCTUnwrap(sim.terminalCount?.liftoffSwitch)
        XCTAssertEqual(switchEpoch - VesselLibrary.apollo11FirstMotion, 0.14, accuracy: 0.03,
                       "3/4 in of rise at the model's 1.9 m/s²")
        XCTAssertEqual(bursts.count, LC39A.swingArms.filter(\.inFlight).count)
        for b in bursts {
            XCTAssertGreaterThanOrEqual(b.epoch - switchEpoch, 0)
            XCTAssertLessThan(b.epoch - switchEpoch, 0.1 + 1e-6, "in the frame that holds it")
            XCTAssertEqual(b.request.ages.lowerBound, b.epoch - switchEpoch, accuracy: 1e-6, "at its true age")
        }
    }

    // MARK: Frost

    /// The frost shed from the thrust buildup to CECO is FER Table 20-1's
    /// (H): 295 kg off the S-IC, 204 off the S-II, 90 off the S-IVB; the
    /// buildup takes the burst share (L).
    func testFrostScheduleIsTheFERs() {
        let fm = LC39A.Countdown.apollo11.firstMotion
        let lo = PadIgnition.thrustBuildup - fm
        for (band, mass) in [(FrostShedding.Band.sIC, 295.0), (.sII, 204), (.sIVB, 90)] {
            XCTAssertEqual(LaunchEffects.shed(band, from: lo - 10, to: FrostShedding.cutoffTime + 50, firstMotionRange: fm),
                           mass, accuracy: 1e-6)
            XCTAssertEqual(LaunchEffects.shed(band, from: lo, to: 0, firstMotionRange: fm), mass * FrostShedding.burstShare,
                           accuracy: 1e-9)
            // Intervals add up.
            let a = LaunchEffects.shed(band, from: lo, to: 7, firstMotionRange: fm)
            let b = LaunchEffects.shed(band, from: 7, to: 60, firstMotionRange: fm)
            XCTAssertEqual(a + b, LaunchEffects.shed(band, from: lo, to: 60, firstMotionRange: fm), accuracy: 1e-9)
        }
    }

    /// Over the frames to T+20 s the producer sheds the schedule's mass as
    /// flakes and slabs at its visual densities.
    func testFrostIsShedOnTheSchedule() throws {
        let (sim, camera) = try open()
        let run = Run(sim, camera)
        run.frame()
        fly(run, step: 0.25, for: 20, test: self)
        let fm = LC39A.Countdown.apollo11.firstMotion
        let lo = PadIgnition.thrustBuildup - fm
        var flakes = 0.0, slabs = 0.0
        for zone in Frost.zones {
            let band = try XCTUnwrap(FrostShedding.Band(rawValue: zone.stage.rawValue))
            let share = zone.weightedArea / Frost.weightedArea(zone.stage)
            let m = LaunchEffects.shed(band, from: lo, to: sim.time - LaunchCountdown.epoch(fm, in: .apollo11),
                                       firstMotionRange: fm) * share
            flakes += m * FrostShedding.flakeShare * LaunchEffects.flakesPerKilogram
            slabs += m * (1 - FrostShedding.flakeShare) * LaunchEffects.slabsPerKilogram
        }
        // Each source's carry may hold back less than a particle.
        XCTAssertEqual(Double(run.count("p4 ice flake")), flakes, accuracy: 8)
        XCTAssertEqual(Double(run.count("p4 ice slab")), slabs, accuracy: 8)
        XCTAssertGreaterThan(flakes, 1_000)
    }

    // MARK: The trail

    /// The site's axes in the pad's anchor (columns: north, west, up).
    func siteAxes(_ scene: RenderScene) throws -> Mat3 {
        let site = try XCTUnwrap(scene.sites.first { $0.name == "LC-39A" })
        let body = try XCTUnwrap(scene.bodies.first { $0.id == site.bodyID })
        return body.orientation.icrfToBody * site.orientation
    }

    /// The trail's nodes in `run` now, with the pad's anchor frame and air,
    /// the height each was laid at and where in the site frame.
    struct Laid {
        var node: TrailColumn.Node
        var frame: AnchorFrame
        var air: AirProfile
        var altitude: Double
        var site: Vec3
        var now: Epoch
        /// Its extinction now, P2's column over what it carries (m²).
        var extinction: Double { node.extinction(age: now - node.laid) }
    }

    func trail(_ run: Run, axes: Mat3) throws -> [Laid] {
        let o = try XCTUnwrap(run.outputs.last), pad = try XCTUnwrap(run.effects.pad)
        let a = try XCTUnwrap(o.anchors.first { $0.id == pad }?.frame)
        let air = try XCTUnwrap(a.airProfile.map { o.airProfiles[$0] })
        return run.effects.trail.chain.nodes.map { n in
            Laid(node: n, frame: a, air: air, altitude: a.altitude(of: n.position), site: axes.transposed * n.position,
                 now: run.sim.time)
        }
    }

    /// The rebuilt trail against the frames': at each height of `heights`
    /// the mean horizontal place where the nodes within 500 m of it were
    /// laid, apart by less than `tolerance` m, the rebuilt one moving away
    /// from the pad as it climbs. Returns the largest gap.
    @discardableResult
    func compareTrails(_ framed: [Laid], _ rebuilt: [Laid], heights: [Double], tolerance: Double,
                       _ label: String) throws -> Double {
        func mean(_ l: [Laid], _ h: Double) -> Vec3? {
            let near = l.filter { abs($0.altitude - h) < 500 }
            guard !near.isEmpty else { return nil }
            return near.reduce(Vec3.zero) { $0 + Vec3($1.site.x, $1.site.y, 0) } * (1 / Double(near.count))
        }
        var away = 0.0, worst = 0.0
        for h in heights {
            let f = try XCTUnwrap(mean(framed, h), "\(label): frames at \(Int(h)) m")
            let g = try XCTUnwrap(mean(rebuilt, h), "\(label): rebuilt at \(Int(h)) m")
            print(String(format: "LaunchEffectsTests: %@ trail at %.0f m: frames %.0f m from the pad, rebuilt %.0f m, %.0f m apart",
                         label, h, f.length, g.length, (f - g).length))
            XCTAssertLessThan((f - g).length, tolerance, "\(label) at \(Int(h)) m")
            XCTAssertGreaterThan(g.length, away - 10, "\(label): away from the pad as it climbs, at \(Int(h)) m")
            away = g.length
            worst = max(worst, (f - g).length)
        }
        return worst
    }

    /// One flight, frame by frame at 2 Hz, and fresh sessions rebuilding
    /// the history from it as a snapshot does.
    /// - T+75 s: the rebuilt pad clouds stay at the pad (the vehicle is
    ///   3.5 km downrange); the rebuilt trail lies along the frames' to
    ///   within 100 m at every kilometre of height, moving away from the pad
    ///   as it climbs; the rebuilt frost's last second moves with the vehicle.
    /// - T+135 s: the trail was laid from the deck to 40 km; a node laid at
    ///   about 10 km drifts on the launch day's wind there (AS-506's
    ///   sounding, datasheet §11): two minutes on, across its line (along
    ///   it, its jet's drift through the air), it moves with the particles'
    ///   air (`AirProfile`) within 3 %, its wind the profile's at its
    ///   height, and so the sounding's within 8 % in speed and 5° in
    ///   direction (the profile's levels are about a kilometre apart there,
    ///   the sounding's finer); one laid lower drifts differently (the
    ///   shear).
    /// - T+170 s, after CECO and OECO, and on to T+450 s: a rebuild has the
    ///   frames' pad clouds and trail, the S-IC's flow taken from the
    ///   journal's cutoffs, and the ground cloud's exhaust within 5 % (by
    ///   T+450 s the spent S-IC is low far downrange, so its climb must not
    ///   bound the rebuilt one); the frames' nodes are drawn every frame.
    func testFlightAndRebuiltHistories() throws {
        let (sim, camera) = try open()
        let run = Run(sim, camera)
        run.frame()
        let axes = try siteAxes(try XCTUnwrap(run.scene))

        // T+75 s.
        fly(run, step: 0.5, for: 75, test: self)
        let at75 = Run(sim, camera)
        let rebuilt75 = at75.frame()
        for name in ["p4 pad exhaust", "p4 ice slab"] {
            for r in at75.requests(name, in: rebuilt75) where r.sourceVelocity == .zero {
                let p = axes.transposed * r.origin
                XCTAssertLessThan(Vec3(p.x, p.y, 0).length, 100, "\(name) at the pad, not under the vehicle")
            }
        }
        XCTAssertGreaterThan(at75.count("p4 ground cloud"), 100)
        // The frost's last second, at the vehicle's velocity.
        let materials = try XCTUnwrap(run.effects.materials)
        let framedFrost = try XCTUnwrap(run.outputs.last?.requests.last { $0.material == materials.iceFlake })
        let rebuiltFrost = try XCTUnwrap(rebuilt75.requests.last { $0.material == materials.iceFlake })
        XCTAssertEqual((rebuiltFrost.sourceVelocity - framedFrost.sourceVelocity).length, 0, accuracy: 1,
                       "the vehicle's own velocity, \(framedFrost.sourceVelocity.length) m/s")
        // The rebuilt trail along the frames'.
        let framed = try trail(run, axes: axes), again = try trail(at75, axes: axes)
        try compareTrails(framed, again, heights: Array(stride(from: 1_000.0, through: 9_000, by: 1_000)), tolerance: 100,
                          "T+75 s")
        XCTAssertEqual(Double(again.count), Double(framed.count), accuracy: 0.05 * Double(framed.count))

        // T+135 s: the whole trail, and its drift.
        fly(run, step: 0.5, for: 60, test: self)
        let earth = try XCTUnwrap(sim.system.bodies.first { $0.id == 399 })
        let sounding = try XCTUnwrap(sim.atmosphere(of: earth))
        let laid = try trail(run, axes: axes)
        XCTAssertGreaterThan(laid.count, 1_000)
        let highest = laid.map(\.altitude).max()!
        XCTAssertLessThan(highest, ExhaustTrail.ceiling + 1_000, "nothing laid above 40 km")
        XCTAssertGreaterThan(highest, 38_000, "laid to the ceiling")
        XCTAssertGreaterThan(laid.map(\.altitude).min()!, LC39A.placement().height, "from the deck up")

        func drift(near h: Double) throws -> (moved: Vec3, wind: Vec3, frame: AnchorFrame) {
            let l = try XCTUnwrap(laid.min { abs($0.altitude - h) < abs($1.altitude - h) })
            let n = l.node, h = l.altitude, age = run.sim.time - n.laid
            // Two minutes on from now.
            let moved = n.centre(age: age + 120) - n.centre(age: age)
            let w = sounding.wind(altitude: h), a = l.air.sample(altitude: h)
            let profile = l.frame.east * a.windEast + l.frame.north * a.windNorth
            XCTAssertEqual((n.wind - profile).length, 0, accuracy: 1e-9 * profile.length, "with the particles' air at \(Int(h)) m")
            // Across the line (its own drift through the air is along it).
            func flat(_ v: Vec3) -> Vec3 {
                let level = v - l.frame.up * v.dot(l.frame.up), t = n.tangent - l.frame.up * n.tangent.dot(l.frame.up)
                return t.length > 1e-6 ? level - t.normalized * level.dot(t.normalized) : level
            }
            XCTAssertEqual((flat(moved) * (1.0 / 120) - flat(profile)).length, 0, accuracy: 0.03 * profile.length,
                           "drifts on the wind at \(Int(h)) m")
            print(String(format: "LaunchEffectsTests: trail node at %.0f m: drift %.2f m/s, sounding %.2f m/s, profile %.2f m/s",
                         h, moved.length / 120, (w.east * w.east + w.north * w.north).squareRoot(),
                         (a.windEast * a.windEast + a.windNorth * a.windNorth).squareRoot()))
            return (n.wind * 120, l.frame.east * w.east + l.frame.north * w.north, l.frame)
        }
        let high = try drift(near: 10_000)
        let up = high.frame.up
        let horizontal = high.moved - up * high.moved.dot(up)
        XCTAssertGreaterThan(high.wind.length, 5, "the day had wind at 10 km")
        XCTAssertEqual(horizontal.length / 120, high.wind.length, accuracy: 0.08 * high.wind.length)
        let angle = acos(min(1, horizontal.normalized.dot(high.wind.normalized))) * 180 / Double.pi
        XCTAssertLessThan(angle, 5)
        let low = try drift(near: 2_000)
        XCTAssertGreaterThan((low.moved - high.moved).length, 120 * 2, "the shear between 2 and 10 km")

        // T+170 s: CECO and OECO are past.
        fly(run, step: 0.5, for: 35, test: self)
        XCTAssertEqual(run.effects.cutoffs.count, 5, "the journal's five cutoffs")
        let at170 = Run(sim, camera)
        let rebuilt170 = at170.frame()
        XCTAssertEqual(at170.effects.cutoffs.count, 5, "delivered to the rebuild")
        // The clouds' eddies alive: the frames' still within their lives,
        // and the rebuild's.
        let life = ParticleLifetimes.groundCloud
        let framedClouds = alive(run, "p4 ground cloud", life: life)
        let rebuiltClouds = at170.requests("p4 ground cloud", in: rebuilt170).reduce(0.0) { s, r in
            let age = 0.5 * (r.ages.lowerBound + r.ages.upperBound)
            return s + Double(r.count) * min(1, max(0, (life.upperBound - age) / (life.upperBound - life.lowerBound)))
        }
        XCTAssertEqual(rebuiltClouds, framedClouds, accuracy: 0.15 * framedClouds, "the clouds")
        let heights = Array(stride(from: 2_000.0, through: 38_000, by: 4_000))
        // After OECO and the S-IC's separation the rebuilt trail ends at the
        // journal's last cutoff, not at the spent stage, which coasts on;
        // the frames' nodes live on (`TrailChain.lifetime`), drawn every
        // frame (`EffectFrameOutput.media`).
        for (seconds, label) in [(0.0, "T+170 s"), (30, "T+200 s"), (100, "T+300 s"), (150, "T+450 s")] {
            if seconds > 0 { fly(run, step: 2, for: seconds, test: self) }
            let framedTrail = try trail(run, axes: axes)
            // Drawn every frame, merged far off (`TrailChain.lod`): all of
            // the nodes' extinction (each fully in by now).
            let media = try XCTUnwrap(run.outputs.last?.media)
            let drawn = media.reduce(0.0) { $0 + $1.peakExtinction * pow(2 * Double.pi, 1.5) * $1.sigma.x * $1.sigma.y * $1.sigma.z }
            let laid = framedTrail.reduce(0.0) { $0 + $1.extinction }
            XCTAssertEqual(drawn, laid, accuracy: 1e-6 * laid, "\(label): every node drawn")
            XCTAssertLessThan(media.count, framedTrail.count / 4, "\(label): merged far off")
            let late = Run(sim, camera)
            late.frame()
            let again = try trail(late, axes: axes)
            print("LaunchEffectsTests: trail nodes at \(label): frames \(framedTrail.count), rebuilt \(again.count)")
            // The ground cloud re-advanced from the first command takes the
            // exhaust the frames' did, on the rebuilt climb: not the S-IC's
            // whole burn once the spent stage is low far downrange.
            if let framedCloud = run.effects.cloud, let rebuiltCloud = late.effects.cloud {
                let framedExhaust = framedCloud.lobes.reduce(0.0) { $0 + $1.exhaust }
                let rebuiltExhaust = rebuiltCloud.lobes.reduce(0.0) { $0 + $1.exhaust }
                print(String(format: "LaunchEffectsTests: ground cloud at %@: frames %.0f t of exhaust, rebuilt %.0f t",
                             label, framedExhaust / 1_000, rebuiltExhaust / 1_000))
                XCTAssertEqual(rebuiltExhaust, framedExhaust, accuracy: 0.05 * framedExhaust, "\(label): the ground cloud's exhaust")
                // Every lobe finite: the rebuilt climb is held from the last
                // cutoff, not taken past the free rise's burnout (NaN).
                for (cloud, which) in [(framedCloud, "frames"), (rebuiltCloud, "rebuilt")] {
                    for l in cloud.lobes {
                        let values = [l.front, l.volume, l.momentum, l.buoyancy, l.exhaust, l.water, l.smoke, l.soot, l.air,
                                      l.vapour, l.start, l.jet.momentum, l.jet.buoyancy, l.centre.x, l.centre.y, l.centre.z,
                                      l.drift.x, l.drift.y, l.drift.z, l.velocity.x, l.velocity.y, l.velocity.z]
                        XCTAssertTrue(values.allSatisfy(\.isFinite), "\(label), \(which): a lobe \(l.kind) not finite")
                    }
                }
            }
            XCTAssertEqual(Double(again.count), Double(framedTrail.count), accuracy: 0.05 * Double(framedTrail.count), label)
            try compareTrails(framedTrail, again, heights: heights, tolerance: 700, label)
        }
    }

    /// An outboard F-1 out at range 60 s (`as506-sic-engine1-out`): a
    /// rebuild at T+100 s lays the trail after the failure at the four
    /// engines' flow, as the frames did, from the journal's cutoff.
    func testEngineOutRebuild() throws {
        let (sim, camera) = try open("as506-sic-engine1-out")
        let run = Run(sim, camera)
        run.frame()
        let axes = try siteAxes(try XCTUnwrap(run.scene))
        // From the count's T−35 s to T+100 s.
        fly(run, step: 0.5, for: 135, test: self)
        let at100 = Run(sim, camera)
        at100.frame()
        let failure = try XCTUnwrap(at100.effects.cutoffs["S-IC engine 1"], "the journal's engine out")
        XCTAssertEqual(failure - LaunchCountdown.epoch(0, in: .apollo11), 60, accuracy: 0.1)
        XCTAssertEqual(LaunchEffects.flow(at: sim.time, cutoffs: Array(at100.effects.cutoffs.values), engines: 5), 0.8,
                       accuracy: 1e-12)
        let framed = try trail(run, axes: axes), again = try trail(at100, axes: axes)
        // By kilometre of height after the failure (from 10 km, below the
        // trail's end), the extinction the rebuild lays (each node's P2
        // column times its spacing) is the frames' within 6 %; laid at five
        // engines' flow it would be some 25 % more.
        func extinction(_ l: [Laid]) -> [Int: Double] {
            var b: [Int: Double] = [:]
            for x in l where x.altitude > 10_000 { b[Int(x.altitude / 1_000), default: 0] += x.extinction }
            return b
        }
        let framedBands = extinction(framed), againBands = extinction(again)
        XCTAssertGreaterThan(framedBands.count, 5)
        for band in framedBands.keys.sorted() {
            print(String(format: "LaunchEffectsTests: engine out, %d km: rebuilt %.0f against the frames' %.0f (%.3f)", band,
                         againBands[band] ?? 0, framedBands[band]!, (againBands[band] ?? 0) / framedBands[band]!))
        }
        // The highest band holds the trail's end, where the two stop a few
        // metres apart: the full ones below.
        let top = framedBands.keys.max() ?? 0
        for (band, e) in framedBands where band < top {
            XCTAssertEqual(againBands[band] ?? 0, e, accuracy: 0.06 * e, "\(band) km: the rebuild's extinction after the failure")
        }
        print("LaunchEffectsTests: engine out at T+100 s: frames \(framed.count) nodes, rebuilt \(again.count)")
        XCTAssertEqual(Double(again.count), Double(framed.count), accuracy: 0.03 * Double(framed.count))
        try compareTrails(framed, again, heights: Array(stride(from: 2_000.0, through: 18_000, by: 2_000)), tolerance: 200,
                          "engine out, T+100 s")
    }

    /// The journal's flow: five F-1s, one cut off, tailing off linearly
    /// over 0.66 s (the F-1's shutdown, FER §5.4).
    func testJournalFlow() {
        let e = Epoch(tdbSecondsPastJ2000: 1_000)
        XCTAssertEqual(LaunchEffects.flow(at: e + -1, cutoffs: [e], engines: 5), 1)
        XCTAssertEqual(LaunchEffects.flow(at: e + 0.33, cutoffs: [e], engines: 5), 0.9, accuracy: 1e-12)
        XCTAssertEqual(LaunchEffects.flow(at: e + 0.66, cutoffs: [e], engines: 5), 0.8, accuracy: 1e-12)
        XCTAssertEqual(LaunchEffects.flow(at: e + 30, cutoffs: [e], engines: 5), 0.8, accuracy: 1e-12)
        let all = (0..<5).map { e + Double($0) * 10 }
        XCTAssertEqual(LaunchEffects.flow(at: e + 50, cutoffs: all, engines: 5), 0)
        XCTAssertEqual(LaunchEffects.flow(at: e + 15, cutoffs: all, engines: 5), 0.6, accuracy: 1e-12)
    }

    /// The rebuilt rise is the model's climb (AS506-datasheet §8.5): 105 m at
    /// range 10 s and 473 m at 20 s, and the IU's 137 m program start at
    /// T1 + 10.7 s (T1 at range 0.63 s), 11.0 s after first motion; its flow
    /// is the vehicle's five F-1s' at first motion.
    func testLiftoffRiseIsTheModels() {
        let fm = 0.30
        XCTAssertEqual(LiftoffRise.rise(after: 10 - fm), 105, accuracy: 3)
        XCTAssertEqual(LiftoffRise.rise(after: 20 - fm), 473, accuracy: 4)
        XCTAssertEqual(LiftoffRise.programStart, 0.63 + 10.7 - fm, accuracy: 0.15)
        XCTAssertEqual(LiftoffRise.rise(after: LiftoffRise.programStart), LiftoffRise.programStartRise, accuracy: 1e-6)
        let flows = VesselLibrary.saturnV().parts.flatMap(\.thrusters).filter { $0.name.hasPrefix("S-IC engine") }
            .map(\.currentRating.massFlow)
        XCTAssertEqual(flows.reduce(0, +), LiftoffRise.flow, accuracy: 0.005 * LiftoffRise.flow)
        // Its speed is its rise's rate.
        let t = 15.0, h = 1e-4
        XCTAssertEqual(LiftoffRise.speed(after: t), (LiftoffRise.rise(after: t + h) - LiftoffRise.rise(after: t - h)) / (2 * h),
                       accuracy: 1e-5)
    }
}
