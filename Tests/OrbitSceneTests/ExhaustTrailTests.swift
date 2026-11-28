import Foundation
import XCTest
import OrbitCore
@testable import OrbitScene

/// Look round 2's LR5: the trail carries on P2's far field. Along AS-506's
/// flight at T+3, 8, 15, 30, 60 and 120 s:
/// - the hand-over's column is P2's cluster field there projected side-on
///   (a brute-force march across it), and λ is the F-1s' flow over the
///   airspeed;
/// - P2 fades out as the complement of the trail's nodes fading in
///   (`TrailChainTests` holds the joint's sum side-on);
/// - a rebuild's modelled column is the frames' within 5 %.
final class ExhaustTrailTests: XCTestCase {
    static let checkpoints: [Double] = [3, 8, 15, 30, 60, 120]

    struct Checkpoint {
        var t: Double
        var scene: RenderScene
        var head: PlumeAirflow.Handover
        var members: [PlumeMember]
        var vehicle: LaunchEffects.Vehicle
        /// The pad's anchor at the checkpoint.
        var anchor: AnchorFrame
    }

    /// One flight at 2 Hz from first motion, kept at the checkpoints.
    static let flight: [Checkpoint] = {
        let sim = try! XCTUnwrap(Scenario.named("as506-first-motion")).build(LaunchEffectsTests.system)
        if let c = sim.terminalCount, c.isHolding { c.resume(at: sim.time, in: sim) }
        var camera = OrbitCamera()
        if let focus = sim.focus {
            camera.target = .vessel(focus.id)
            camera.distance = max(focus.boundingRadius * 3, 30)
        }
        camera.update(sim: sim)
        let run = LaunchEffectsTests.Run(sim, camera)
        run.frame()
        let zero = LaunchCountdown.epoch(0, in: .apollo11)
        sim.paused = false
        sim.stepBudget = nil
        var out: [Checkpoint] = []
        for at in checkpoints {
            // In equal steps of about half a second onto the checkpoint.
            let n = max(1, Int(((at - (sim.time - zero)) / 0.5).rounded()))
            let h = (at - (sim.time - zero)) / Double(n)
            for _ in 0..<n {
                sim.advance(by: h / sim.warp)
                run.realTime += h
                run.frame()
            }
            let scene = run.scene!
            let site = scene.sites.first { $0.name == LC39A.placement().name }!
            let own = scene.emitters.filter { $0.name.hasPrefix("S-IC engine") }
            let members = own.filter { !$0.isJet }.compactMap { PlumeLook.member($0, settings: PlumeSettings()) }
            // P4's one anchor, at the deck.
            let anchor = run.outputs.last!.anchors.first!.frame
            out.append(Checkpoint(t: at, scene: scene, head: PlumeAirflow.trailHandover(own)!, members: members,
                                  vehicle: LaunchEffects.vehicle(in: scene, site: site)!, anchor: anchor))
        }
        return out
    }()

    /// The cluster's field at the camera-relative `p`, unfaded: the members
    /// and, beyond the merge, the merged far field, blended as P2's march
    /// blends them (`plume_march_fragment`).
    func field(_ cluster: PlumeCluster, at p: Vec3) -> PlumeMember.Sample {
        func unfaded(_ m: PlumeMember) -> PlumeMember {
            var m = m
            m.length = 1e9
            m.fadeStart = nil
            m.handoverFade = nil
            return m
        }
        let x = (p - cluster.origin).dot(cluster.axis)
        let wm = cluster.mergeX > 0 ? PlumeMember.smoothstep(cluster.mergeX, 1.15 * cluster.mergeX, x) : 0
        var s = PlumeMember.Sample()
        if wm < 1 { for m in cluster.members { s = s + unfaded(m).sample(at: p).scaled(by: 1 - wm) } }
        if wm > 0, let m = cluster.merged { s = s + unfaded(m).sample(at: p).scaled(by: wm) }
        return s
    }

    /// The hand-over's column against the cluster's field marched across
    /// the axis there, side-on (a 2-D grid across the bent centreline), and
    /// λ against the F-1s' rated flow.
    func testColumnIsP2sFarFieldProjected() throws {
        for c in Self.flight {
            let col = try XCTUnwrap(c.head.column, "T+\(c.t) s")
            let cluster = PlumeClusters.cluster(c.members)
            XCTAssertGreaterThan(c.head.x, 1.15 * cluster.mergeX, "T+\(c.t) s: the merged far field alone")
            let merged = try XCTUnwrap(cluster.merged)
            let centre = merged.centre(atX: c.head.x - (merged.exit - cluster.origin).dot(cluster.axis))
            let extent = 1.2 * merged.fieldExtent(atX: c.head.x)
            let n = 160, d = 2 * extent / Double(n)
            var profile: [Double] = [], scattering = 0.0
            for i in 0..<n {
                let y = -extent + (Double(i) + 0.5) * d
                var tau = 0.0
                for j in 0..<n {
                    let z = -extent + (Double(j) + 0.5) * d
                    let s = field(cluster, at: centre + cluster.u * y + cluster.v * z)
                    tau += s.extinction * d
                    scattering += s.scattering * d * d
                }
                profile.append(tau)
            }
            let peak = profile.max()!, cross = profile.reduce(0, +) * d
            XCTAssertEqual(col.depth, peak, accuracy: 0.03 * peak, "T+\(c.t) s: depth")
            XCTAssertEqual(col.crossSection, cross, accuracy: 0.02 * cross, "T+\(c.t) s: cross-section")
            XCTAssertEqual(col.albedo, scattering / cross, accuracy: 0.01, "T+\(c.t) s: albedo")
            // The trail's Gaussian line (`TrailColumn.Node.startWidth`, σ =
            // C / (τ √(2π))), its depth and cross-section the column's, is
            // as wide at half its depth as the marched field within 15 %:
            // 2 √(2 ln 2) σ against the profile's (12 % narrower at T+120 s,
            // where P2's field is flatter than a Gaussian).
            let sigma = col.crossSection / (col.depth * (2 * Double.pi).squareRoot())
            let fieldWidth = Double(profile.filter { $0 >= 0.5 * peak }.count) * d
            XCTAssertEqual(2 * (2 * log(2.0)).squareRoot() * sigma, fieldWidth, accuracy: 0.15 * fieldWidth,
                           "T+\(c.t) s: the line's width")
            // λ: the F-1s' flow over the airspeed.
            let own = c.scene.emitters.filter { $0.name.hasPrefix("S-IC engine") && !$0.isJet }
            let flow = own.reduce(0) { $0 + $1.flowFraction } * ApolloExhaust.f1.ratedFlow
            XCTAssertEqual(col.lineDensity, flow / max(c.vehicle.airspeed, 1), accuracy: 1e-9 * col.lineDensity)
            let half = profile.filter { $0 >= 0.5 * peak }.count
            print(String(format: "ExhaustTrailTests: T+%3.0f s: hand-over at %.0f m (window %.0f m), column depth %.2f, width %.0f m (field's FWHM %.0f m), albedo %.3f, λ %.1f kg/m at %.0f m/s, soot %.3f %% (10 m²/g)",
                         c.t, c.head.x, c.head.window, col.depth, col.width, Double(half) * d, col.albedo,
                         col.lineDensity, c.vehicle.airspeed, 100 * col.sootYield(massExtinction: LaunchCloudOptics.sootExtinction)))
        }
    }

    /// Decision 4's soot (`KeroseneSoot`) in P2's members, at soot's one
    /// mass extinction (`LaunchCloudOptics.sootExtinction`: 7.5 m²/g of
    /// absorption at albedo 0.25, 10 m²/g, as the launch cloud has it).
    /// P2's photo fit, its soot depth across the F-1's exit (8 per soot
    /// index) on the exit's density (P1's, at sea level), implies 0.289 %
    /// of the exhaust at the exit (`PlumeLook.Optics.fitSootExit`). A
    /// member's depth is the fit's times `sootExit` over that, so it implies
    /// `sootExit` itself: 2.2 % by default, 7.6 times the fit. Past the
    /// afterburning (1.5 `sootBurnout`) its soot is `KeroseneSoot
    /// .survivingShare` of it at its air's pressure, whatever P1's
    /// afterburning there (CSVEM's fit carries the fade with height): 0.66 %
    /// at sea level, 24 % at 30 km, 44 % at 35 km; halfway through the
    /// ramp, √ of it (burnt geometrically).
    func testP2sSootIsKeroseneSoots() throws {
        let f1 = ApolloExhaust.f1
        let us76 = USStandardAtmosphere1976()
        let kappa = LaunchCloudOptics.sootExtinction
        XCTAssertEqual(kappa, 10_000, accuracy: 1e-9)
        func member(_ altitude: Double, sootExit: Double = KeroseneSoot.exit) -> (PlumeMember, PlumeState) {
            let air = us76.state(altitude: altitude)
            let state = PlumeModel.state(f1.spec, flowFraction: 1, ambient: air, streamAlong: 0, streamAcross: 0)
            return (PlumeLook.member(f1.spec, state: state, exit: .zero, axis: -.unitZ, exitRadius: f1.spec.exitRadius,
                                     ambient: air, sootExit: sootExit), state)
        }
        let (sea, state) = member(0)
        let sigma = PlumeLook.Optics.sootDepth * f1.spec.sootIndex / (2 * f1.spec.exitRadius)
        let fit = sigma / (kappa * state.exitDensity)
        XCTAssertEqual(PlumeLook.Optics.fitSootExit, fit, accuracy: 1e-12)
        XCTAssertEqual(fit, 0.00289, accuracy: 0.00003)
        XCTAssertEqual(fit * PlumeLook.Optics.burntSoot, 0.00072, accuracy: 0.00002, "the fit past its afterburning")
        // The member's exit soot at the one extinction is the setting's.
        XCTAssertEqual(sea.gasExtinction / (kappa * state.exitDensity), KeroseneSoot.exit, accuracy: 1e-9)
        for exit in [0.00289, 0.000575] {
            XCTAssertEqual(member(0, sootExit: exit).0.gasExtinction / (kappa * state.exitDensity), exit, accuracy: 1e-12)
        }
        // What the afterburning leaves, at the member's own air: past the
        // ramp the soot's own extinction is the surviving share of it,
        // halfway through √ of it.
        for h in [0.0, 10_000, 30_000, 35_000] {
            var m = member(h).0
            let share = KeroseneSoot.survivingShare(pressure: us76.state(altitude: h).pressure)
            XCTAssertEqual(m.sootSurviving, share, accuracy: 1e-12, "\(Int(h)) m")
            XCTAssertGreaterThan(m.sootBurnout, 0, "\(Int(h)) m")
            m.particleExtinction = 0
            m.condensationDensity = 0
            m.length = 1e9
            m.fadeStart = nil
            var clear = m, unburnt = m
            clear.gasExtinction = 0
            unburnt.sootSurviving = 1
            func soot(_ x: Double, _ k: PlumeMember) -> Double {
                k.sample(x: x, r: 0).extinction - clear.sample(x: x, r: 0).extinction
            }
            for (x, want) in [(1.6 * m.sootBurnout, share), (1.25 * m.sootBurnout, share.squareRoot())] {
                XCTAssertEqual(soot(x, m) / soot(x, unburnt), want, accuracy: 1e-9 * max(want, 1e-3), "\(Int(h)) m, x \(x) m")
            }
            if h >= 30_000 {
                XCTAssertLessThan(m.afterburning, 1, "P1's afterburning fades there; the soot does not take it again")
            }
        }
        XCTAssertEqual(sea.sootSurviving, 0.0066, accuracy: 0.0002)
        XCTAssertEqual(member(30_000).0.sootSurviving, 0.24, accuracy: 0.01)
        print(String(format: "ExhaustTrailTests: P2's fit implies %.3f %% at the exit (10 m²/g); the member's %.3f %% at the exit, %.4f %% past the afterburning at sea level (%.2f %% left), %.2f %% left at 30 km, %.2f %% at 35 km",
                     100 * fit, 100 * KeroseneSoot.exit, 100 * KeroseneSoot.exit * sea.sootSurviving,
                     100 * sea.sootSurviving, 100 * member(30_000).0.sootSurviving, 100 * member(35_000).0.sootSurviving))
    }

    /// Decision 4's setting: `PlumeSettings.sootExit` scales P2's kerosene
    /// soot, so the hand-over's soot, and reaches the trail through the
    /// frame's plume settings (`LaunchEffects.vehicle`); it is coded and
    /// decoded with the settings, and the retired `sootScale`'s key is
    /// ignored.
    func testSootExitReachesTheTrail() throws {
        let c = try XCTUnwrap(Self.flight.first { $0.t == 60 })
        let own = c.scene.emitters.filter { $0.name.hasPrefix("S-IC engine") }
        var settings = PlumeSettings()
        settings.sootExit = 5 * KeroseneSoot.exit
        let base = try XCTUnwrap(PlumeAirflow.trailHandover(own)?.column)
        let sooty = try XCTUnwrap(PlumeAirflow.trailHandover(own, settings: settings)?.column)
        XCTAssertEqual(sooty.sootCrossSection, 5 * base.sootCrossSection, accuracy: 1e-9 * sooty.sootCrossSection)
        XCTAssertLessThan(sooty.albedo, base.albedo)
        let site = try XCTUnwrap(c.scene.sites.first { $0.name == LC39A.placement().name })
        let vehicle = try XCTUnwrap(LaunchEffects.vehicle(in: c.scene, site: site, plumes: settings))
        XCTAssertEqual(vehicle.trailHead?.column, sooty)
        let encoded = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(PlumeSettings.self, from: encoded).sootExit, 5 * KeroseneSoot.exit)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("sootScale"))
        let old = try JSONDecoder().decode(PlumeSettings.self, from: Data(#"{"sootScale": 5}"#.utf8))
        XCTAssertEqual(old.sootExit, KeroseneSoot.exit, "the retired key ignored")
    }

    /// P2's hand-over fade is the complement of the trail's nodes fading
    /// in over the window, seen through their σ along the path
    /// (`PlumeAirflow.trailFade`): the merged far field sampled with and
    /// without it, along the axis from 2.5σ before the window to 2.5σ past
    /// it, at T+60 s; the plume as built reaches that far; and the window
    /// ends 2.5σ before the built length's end where that is short.
    func testHandoverFadeIsTheTrailsComplement() throws {
        let c = try XCTUnwrap(Self.flight.first { $0.t == 60 })
        let cluster = PlumeClusters.cluster(c.members)
        var m = try XCTUnwrap(cluster.merged)
        let window = try XCTUnwrap(m.handoverFade), sigma = m.handoverAlong
        XCTAssertEqual(sigma, TrailChain.jointAlong)
        XCTAssertEqual(window, c.head.fadeWindow)
        let reach = window.upperBound + PlumeAirflow.trailFadeReach * sigma
        XCTAssertLessThanOrEqual(reach, (c.members.map(\.builtLength).max() ?? 0) + 1e-9)
        XCTAssertEqual(cluster.members.map(\.length).max() ?? 0, reach, accuracy: 1e-9)
        m.fadeStart = nil
        m.length = 1e9
        var unfaded = m
        unfaded.handoverFade = nil
        for k in 0...20 {
            let x = window.lowerBound - 2.5 * sigma + (reach - window.lowerBound + 2.5 * sigma) * Double(k) / 20
            let ratio = m.sample(x: x, r: 0).extinction / unfaded.sample(x: x, r: 0).extinction
            XCTAssertEqual(ratio, PlumeAirflow.trailFade(x, window: window, along: sigma), accuracy: 1e-9, "x \(x) m")
        }
        // The complement of the ramp seen through σ: R = ramp ⊛ G by
        // quadrature, and its reach.
        for x in stride(from: window.lowerBound - 40, through: reach + 40, by: 7.0) {
            let n = 4_000, lo = -6 * sigma, du = 12 * sigma / Double(n)
            var r = 0.0
            for i in 0..<n {
                let u = lo + (Double(i) + 0.5) * du
                let ramp = min(max((x - u - window.lowerBound) / (window.upperBound - window.lowerBound), 0), 1)
                r += ramp * exp(-0.5 * u * u / (sigma * sigma)) * du / (sigma * (2 * Double.pi).squareRoot())
            }
            XCTAssertEqual(PlumeAirflow.trailFade(x, window: window, along: sigma), 1 - r, accuracy: 2e-6, "x \(x) m")
        }
        let tail = 2.1e-3 * sigma / (window.upperBound - window.lowerBound)
        XCTAssertLessThan(PlumeAirflow.trailFade(reach, window: window, along: sigma), tail)
        XCTAssertEqual(PlumeAirflow.trailFade(window.lowerBound - 2.5 * sigma, window: window, along: sigma), 1, accuracy: tail)
    }

    /// P2 hands over only the trail's share of its exhaust
    /// (`PlumeMember.handoverShare`, 1 − `PadExhaust.reaching` at the exits'
    /// height over the pad, as `TrailChain` lays its nodes): at T+8 s, the
    /// exits under the jets' reach, none, so the members keep their own
    /// built end and soft end; at T+60 s all of it. A share s fades the
    /// field by 1 − s R; a wall-jet sample is never handed over.
    func testP2HandsOverTheTrailsShare() throws {
        let low = try XCTUnwrap(Self.flight.first { $0.t == 8 })
        let deck = try XCTUnwrap(PlumeImpingement.deck(low.scene))
        let cluster = PlumeClusters.cluster(low.members, deck: deck)
        let (origin, axis) = PlumeClusters.frame(low.members)
        let height = (origin - deck.centre).dot(deck.normal)
        XCTAssertLessThan(height, PadExhaust.penetration())
        XCTAssertEqual(PlumeClusters.trailShare(low.members, origin: origin, axis: axis, deck: deck), 0)
        // Away from the pad, or aimed up, nothing is the pad's.
        XCTAssertEqual(PlumeClusters.trailShare(low.members, origin: origin + deck.normal * -6_000, axis: axis, deck: deck), 1)
        XCTAssertEqual(PlumeClusters.trailShare(low.members, origin: origin, axis: axis * -1, deck: deck), 1)
        XCTAssertNotNil(cluster.handover)
        for (m, own) in zip(cluster.members, low.members) {
            XCTAssertEqual(m.handoverShare, 0)
            XCTAssertNotNil(m.handoverFade)
            XCTAssertEqual(m.length, own.length, accuracy: 1e-9, "its own built end")
            XCTAssertEqual(m.fadeStart ?? 0.7 * m.length, own.fadeStart ?? 0.7 * own.length, accuracy: 1e-9, "its own soft end")
            XCTAssertLessThanOrEqual(m.handedLength, m.length, "the share handed over ends at the cut")
        }
        let high = try XCTUnwrap(Self.flight.first { $0.t == 60 })
        let all = PlumeClusters.cluster(high.members, deck: PlumeImpingement.deck(high.scene))
        XCTAssertEqual(all.merged?.handoverShare, 1)
        // A share s of the trail's weight, and none on the wall jet.
        var m = try XCTUnwrap(all.merged)
        let window = try XCTUnwrap(m.handoverFade), sigma = m.handoverAlong
        m.fadeStart = nil
        m.length = 1e9
        m.handedLength = 1e9
        m.handedFadeStart = 1e9
        var unfaded = m
        unfaded.handoverFade = nil
        for s in [0.0, 0.4, 1] {
            m.handoverShare = s
            for x in stride(from: window.lowerBound - 2.5 * sigma, through: window.upperBound + 2.5 * sigma, by: 9.0) {
                let base = unfaded.sample(x: x, r: 0).extinction
                let r = 1 - PlumeAirflow.trailFade(x, window: window, along: sigma)
                XCTAssertEqual(m.sample(x: x, r: 0).extinction / base, 1 - s * r, accuracy: 1e-9, "s \(s), x \(x) m")
                XCTAssertEqual(m.sample(x: x, r: 0, wall: true).extinction / base, 1, accuracy: 1e-12, "the wall jet")
            }
        }
    }

    /// A rebuild's column (`modelColumn`: the F-1s as the scene gives them,
    /// along their axes in the air at the vehicle) against the frames':
    /// depth within 5 %, cross-section within 6 % (5 % at T+120 s, where the
    /// hand-over lies in the soot's burn ramp), albedo within 0.02.
    func testModelColumnIsTheFrames() throws {
        for c in Self.flight {
            let col = try XCTUnwrap(c.head.column)
            let air = try XCTUnwrap(c.scene.emitters.first { $0.name.hasPrefix("S-IC engine") }).ambient
            let own = c.scene.emitters.filter { $0.name.hasPrefix("S-IC engine") && !$0.isJet }
            let flow = own.reduce(0) { $0 + $1.flowFraction } / Double(own.count)
            let model = try XCTUnwrap(ExhaustTrail.modelColumn(c.vehicle.vessel, flow: { _ in flow },
                                                               density: air.density, temperature: air.temperature,
                                                               pressure: air.pressure, airspeed: c.vehicle.airspeed))
            let head = try XCTUnwrap(ExhaustTrail.modelHead(c.vehicle.vessel, flow: { _ in flow }, density: air.density,
                                                            temperature: air.temperature, pressure: air.pressure,
                                                            airspeed: c.vehicle.airspeed))
            print(String(format: "ExhaustTrailTests: T+%3.0f s: the model's hand-over at %.1f m, the frames' %.1f m; cross-section %.1f against %.1f",
                         c.t, head.x, c.head.x, model.crossSection, col.crossSection))
            XCTAssertEqual(model.depth, col.depth, accuracy: 0.05 * col.depth, "T+\(c.t) s: depth")
            // At T+120 s the hand-over lies in the soot's burn ramp (P2's
            // flame 1.4 km long at 33 km), whose start the modelled members'
            // own flame sets a little differently: 5 % there, the digit
            // elsewhere.
            XCTAssertEqual(model.crossSection, col.crossSection, accuracy: 0.06 * col.crossSection, "T+\(c.t) s: cross-section")
            XCTAssertEqual(model.albedo, col.albedo, accuracy: 0.02, "T+\(c.t) s: albedo")
        }
    }
}
