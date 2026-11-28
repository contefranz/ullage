import Foundation
import XCTest
import OrbitCore
@testable import OrbitScene

/// The launch cloud's medium (`GroundCloudField`): its primitives carry
/// GroundCloud's exhaust, water, smoke, soot and heat; its wall jet carries
/// on from P2's; it is a function of GroundCloud's state alone, so a
/// rebuilt field is the frames' to the bit; its condensate is the
/// saturation adjustment's, on the launch day's humidity.
final class GroundCloudFieldTests: XCTestCase {
    /// AS-506's launch as `GroundCloudTests` runs it, with the gas
    /// generators' start smoke from the plan's start commands to its
    /// ignitions.
    static func sources(at t: Epoch, zero: Epoch) -> GroundCloud.Sources {
        var s = GroundCloudTests.sources(at: t, zero: zero)
        let plan = TerminalCount.Plan.as506
        let range = t - zero
        let film = ApolloExhaust.f1.spec.film!
        let each = film.massFraction * ApolloExhaust.f1.ratedFlow
        s.startSmoke = Double(plan.starts.filter { range >= $0.command && range < $0.ignition }.count) * each
        return s
    }

    static let air = GroundCloudTests.air()
    static let deck = LC39A.placement().height
    static let zero = VesselLibrary.apollo11RangeZero
    static let start = zero + TerminalCount.Plan.as506.starts.map(\.command).min()!

    /// The cloud at range time `range`, advanced in frames of `every` s.
    static func cloud(to range: Double, every: Double? = nil) -> GroundCloud {
        var c = GroundCloud(origin: start)
        func advance(to t: Double) {
            c.advance(to: zero + t, sources: { Self.sources(at: $0, zero: zero) }, air: air, deckHeight: deck,
                      siteFromEastNorth: { e, n in Vec3(n, -e, 0) })
        }
        guard let every else {
            advance(to: range)
            return c
        }
        var t = start - zero
        while t < range { t = min(range, t + every); advance(to: t) }
        return c
    }

    static func field(_ c: GroundCloud, at range: Double,
                      handover: GroundCloudField.WallJetHandover? = nil) -> GroundCloudField {
        GroundCloudField(c, at: zero + range, air: air, deckHeight: deck, handover: handover)
    }

    /// GroundCloud's totals: exhaust, water (boiled and evaporated), smoke,
    /// soot, heat and spray.
    static func totals(_ c: GroundCloud, field f: GroundCloudField)
        -> (exhaust: Double, water: Double, smoke: Double, soot: Double, heat: Double, spray: Double) {
        var t = (0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
        for l in c.state(at: f.epoch).lobes {
            let a = f.ambient(height: l.centre.z)
            t.0 += l.exhaust
            t.1 += l.water
            t.2 += l.smoke
            t.3 += l.soot
            t.4 += l.heat(density: a.rho, ambient: a.temperature)
            t.5 += l.spray
        }
        return t
    }

    /// The integral of `p`'s density over the space about it (site
    /// points), by the midpoint rule: a thermal's over a box, cells a tenth
    /// of its radius; a jet's or a stem's about its axis, out to 3.5
    /// e-folds; the wall jet's over a polar grid.
    static func integral(_ p: GroundCloudField.Primitive) -> Double {
        switch p.shape {
        case .thermal:
            let r = p.radius * 2.6, cell = p.radius / 10
            let lo = p.origin - Vec3(r, r, r * 1.2), hi = p.origin + Vec3(r, r, r * 1.2)
            let n = [(hi.x - lo.x), (hi.y - lo.y), (hi.z - lo.z)].map { Int(($0 / cell).rounded(.up)) }
            let d = Vec3((hi.x - lo.x) / Double(n[0]), (hi.y - lo.y) / Double(n[1]), (hi.z - lo.z) / Double(n[2]))
            var sum = 0.0
            for i in 0..<n[0] {
                let x = lo.x + (Double(i) + 0.5) * d.x
                for j in 0..<n[1] {
                    let y = lo.y + (Double(j) + 0.5) * d.y
                    for k in 0..<n[2] { sum += p.density(at: Vec3(x, y, lo.z + (Double(k) + 0.5) * d.z)) }
                }
            }
            return sum * d.x * d.y * d.z
        case .roundJet, .stem:
            let (u, v) = LaunchTurbulence.perpendicular(p.axis)
            let a = p.shape == .stem ? 0 : p.start, b = p.end
            let nx = 300, nr = 60, nphi = 24
            let dx = (b - a) / Double(nx)
            var sum = 0.0
            for i in 0..<nx {
                let x = a + (Double(i) + 0.5) * dx
                let e = 3.5 * (p.shape == .stem ? p.stemRadius(x) : p.jetRadius(x)), dr = e / Double(nr)
                var ring = 0.0
                for j in 0..<nr {
                    let r = (Double(j) + 0.5) * dr
                    for k in 0..<nphi {
                        let phi = 2 * Double.pi * (Double(k) + 0.5) / Double(nphi)
                        ring += p.density(at: p.origin + p.axis * x + u * (r * cos(phi)) + v * (r * sin(phi))) * r
                    }
                }
                sum += ring * dr * (2 * .pi / Double(nphi))
            }
            return sum * dx
        case .wallJet:
            return polarIntegral(p, from: p.start, to: p.end) { p.density(at: $0) }
        }
    }

    /// The integral of the wall jet's density over a polar grid (site
    /// points), ρ from `a` to `b`: ∫∫∫ d ρ dρ dφ dz.
    static func polarIntegral(_ p: GroundCloudField.Primitive, from a: Double, to b: Double,
                              _ f: (Vec3) -> Double) -> Double {
        let nr = 400, nphi = 24, nz = 60
        let dr = (b - a) / Double(nr), top = 1.6 * p.thickness(b), dz = top / Double(nz)
        var sum = 0.0
        for i in 0..<nr {
            let rho = a + (Double(i) + 0.5) * dr
            for j in 0..<nphi {
                let phi = 2 * Double.pi * (Double(j) + 0.5) / Double(nphi)
                for k in 0..<nz {
                    sum += f(p.origin + Vec3(rho * cos(phi), rho * sin(phi), (Double(k) + 0.5) * dz)) * rho
                }
            }
        }
        return sum * dr * (2 * .pi / Double(nphi)) * dz
    }

    // The field carries GroundCloud's exhaust, water, smoke, soot, heat and
    // spray:
    // its primitives' contents (and what P2 draws) add up to the clouds',
    // and each primitive's shape integrates to one over the space it fills
    // (its image in the ground folded back), so the medium holds them
    // within 1 % (look round 2, LR4's first test). From the start smoke
    // to a cloud a minute old.
    func testFieldCarriesTheCloudsMassAndHeat() {
        for t in [-4.5, 2, 5, 8, 15, 60] {
            let c = Self.cloud(to: t), f = Self.field(c, at: t)
            XCTAssertLessThanOrEqual(f.primitives.count, GroundCloudField.maximum)
            let want = Self.totals(c, field: f), got = f.totals
            for (name, a, b) in [("exhaust", got.exhaust, want.exhaust), ("water", got.water, want.water),
                                 ("smoke", got.smoke, want.smoke), ("soot", got.soot, want.soot),
                                 ("heat", got.heat, want.heat), ("spray", got.spray, want.spray)] {
                XCTAssertEqual(a, b, accuracy: 1e-9 * max(abs(b), 1), "T\(t) s: \(name)")
            }
            // Integrated over space, as the renderer meets them.
            var integrated = (source: f.inPlume.source, soot: f.inPlume.soot, heat: f.inPlume.heat)
            for p in f.primitives {
                let i = Self.integral(p)
                XCTAssertEqual(i, 1, accuracy: 0.01, "T\(t) s: \(p.shape) \(p.lobe)")
                integrated.source += p.source * i
                integrated.soot += p.soot * i
                integrated.heat += p.heat * i
            }
            let all = want.exhaust + want.water + want.smoke + want.spray
            XCTAssertEqual(integrated.source, all, accuracy: 0.01 * all, "T\(t) s")
            XCTAssertEqual(integrated.soot, want.soot, accuracy: 0.01 * want.soot, "T\(t) s")
            XCTAssertEqual(integrated.heat, want.heat, accuracy: 0.01 * abs(want.heat), "T\(t) s")
        }
    }

    /// AS-506's five F-1s on the pad, `climb` m up, as P2's members
    /// (site-relative: the deck's centre at the origin), and the deck.
    static func p2(climb: Double) -> (members: [PlumeMember], deck: PlumeImpingement) {
        let spec = ApolloExhaust.f1.spec
        let air = USStandardAtmosphere1976().state(altitude: 0)
        let state = PlumeModel.state(spec, flowFraction: 1, ambient: air, streamAlong: 0, streamAcross: 0)
        let z = PadExhaust.exitHeightOnPad + climb
        let exits = PadExhaust.exitPattern.map { Vec3($0.x, $0.y, z) }
        let deck = PlumeImpingement(centre: .zero, normal: .unitZ, openingHalf: LC39A.openingHalf, openingAxis: .unitX)
        let members = exits.map {
            PlumeLook.member(spec, state: state, exit: $0, axis: -.unitZ, exitRadius: spec.exitRadius, ambient: air)
        }
        return (members, deck)
    }

    /// The field's wall jet's mass flux of exhaust through the cylinder of
    /// radius ρ (kg/s): 2πρ ∫ c u dz, its speed u0 p(z/δ).
    static func wallFlux(_ wall: GroundCloudField.Primitive, rho: Double) -> Double {
        let d = wall.thickness(rho), u0 = GroundCloudField.wallSpeed(momentum: wall.flux, rho: rho, thickness: d)
        var flux = 0.0
        let n = 4_000, dz = 2 * d / Double(n)
        for k in 0..<n {
            let z = (Double(k) + 0.5) * dz
            flux += wall.exhaust * wall.density(at: Vec3(rho, 0, z)) * u0 * GroundCloudField.wallProfile(z / d) * dz
        }
        return flux * 2 * .pi * rho
    }

    // The deck's wall jet carries on from P2's (`PlumeImpingement`): where
    // P2's ends, the field's carries the exhaust P2's wall jet carries, the
    // members' flow times their deck shares (one model with PadExhaust:
    // the per-jet split and the fountain's reach), within 1 %, at each
    // climb P2 draws a wall jet; its half-thickness there is P2's own, and
    // grows as P2's, 0.087 a metre. Its flux holds out to its taper.
    func testWallJetCarriesOnFromP2s() throws {
        var checked = 0
        for t in [7.0, 7.5, 8.0, 8.5] {
            let c = Self.cloud(to: t)
            let lobe = try XCTUnwrap(c.state(at: Self.zero + t).lobes.first { $0.kind == .deck })
            // P2's members where the feed was taken.
            let climb = lobe.feed.exitHeight - PadExhaust.exitHeightOnPad
            let (members, deck) = Self.p2(climb: climb)
            guard let handover = GroundCloudField.WallJetHandover.p2(members, deck: deck) else { continue }
            let f = Self.field(c, at: t, handover: handover)
            let wall = try XCTUnwrap(f.primitives.first { $0.shape == .wallJet }, "T+\(t) s")
            // From where P2's ends, or the jets' footprint if that is beyond.
            XCTAssertEqual(wall.start, max(handover.radius, lobe.start), accuracy: 1e-9)
            // P2's own: each member's flow (a fifth of the five F-1s' at
            // full) times its deck share.
            let p2 = members.reduce(0.0) { $0 + (deck.meeting($1)?.deckShare ?? 0) } * LiftoffRise.flow / 5
            let field = Self.wallFlux(wall, rho: wall.start + 0.01)
            XCTAssertEqual(field, p2, accuracy: 0.01 * p2, "T+\(t) s: the exhaust's flux at the handover")
            XCTAssertEqual(Self.wallFlux(wall, rho: 0.5 * (wall.start + wall.end)), field, accuracy: 0.01 * field)
            // P2's own thickness at the joint, an outboard engine's (the
            // centre's jet is inside the opening).
            let outboard = try XCTUnwrap(members.first { deck.meeting($0) != nil })
            let meeting = try XCTUnwrap(deck.meeting(outboard))
            let h = try XCTUnwrap(deck.distance(outboard))
            let p2Thickness = meeting.thickness(outboard, h: h, rho: meeting.reach)
            let atHandover = wall.radius - wall.growth * (wall.start - handover.radius)
            XCTAssertEqual(atHandover, p2Thickness, accuracy: 0.01 * p2Thickness, "T+\(t) s")
            XCTAssertEqual(wall.growth, PlumeImpingement.wallGrowth)
            print(String(format: "T+%.1f s, climb %.1f m: P2's wall jet to %.1f m (δ %.2f m), %.0f kg/s; the field's %.0f kg/s",
                         t, climb, handover.radius, handover.thickness, p2, field))
            checked += 1
        }
        XCTAssertGreaterThanOrEqual(checked, 3, "P2 draws a wall jet at most of these climbs")
    }

    // The stems fade in as their clouds lift off and as their jets' buoyancy
    // rises, and out as it falls: from one grid step to the next a stem's
    // content changes by at most a twentieth of its lobe's. Once the deluge
    // takes all of a trench jet's heat, its buoyancy flux is exactly 0 (no
    // rounding residue switches a stem on).
    func testStemsFadeWithoutJumps() {
        var c = GroundCloud(origin: Self.start)
        var last: [Double: Double] = [:]
        var t = -1.0, worst = 0.0
        while t < 20 {
            t += GroundCloud.step
            c.advance(to: Self.zero + t, sources: { Self.sources(at: $0, zero: Self.zero) }, air: Self.air,
                      deckHeight: Self.deck, siteFromEastNorth: { e, n in Vec3(n, -e, 0) })
            let f = Self.field(c, at: t)
            for side in [1.0, -1.0] {
                let held = c.lobes.first { $0.kind == .trench(side) }!.exhaust
                guard held > 0 else { continue }
                let stem = f.primitives.first { $0.shape == .stem && $0.lobe == .trench(side) }?.exhaust ?? 0
                let share = stem / held
                if let l = last[side] { worst = max(worst, abs(share - l)) }
                last[side] = share
            }
        }
        print(String(format: "a stem's share of its lobe changes at most %.4f a grid step", worst))
        XCTAssertLessThan(worst, 0.05)
        // The boil-off's branch: all the heat to the water, none left.
        let s = GroundCloud.Sources(exhaust: LiftoffRise.flow, thrust: LiftoffRise.thrust, trench: 0.01, deck: 0,
                                    trenchWater: 50_000 * GroundCloud.gallon / 60, deckWater: 0)
        for t in stride(from: 290.0, to: 305, by: 0.37) {
            let f = GroundCloud.side(s, density: 1.17, ambient: t)
            XCTAssertEqual(f.heat, 0)
            XCTAssertEqual(f.buoyancy, 0)
        }
    }

    // A trench cloud, its starting jet's head, keeps at least half of what
    // its lobe holds of each thing (`headShare`): its front runs at half the
    // jet's centreline speed while the jet carries its concentration at
    // 0.41 of it, so the steady jet out to the front would hold more than
    // has flowed in. From the first ignition through the climb.
    func testTrenchCloudsKeepTheirHeads() {
        var c = GroundCloud(origin: Self.start)
        var t = -2.0
        var least = (exhaust: 1.0, heat: 1.0, soot: 1.0)
        while t <= 8 {
            c.advance(to: Self.zero + t, sources: { Self.sources(at: $0, zero: Self.zero) }, air: Self.air,
                      deckHeight: Self.deck, siteFromEastNorth: { e, n in Vec3(n, -e, 0) })
            let f = Self.field(c, at: t)
            for side in [1.0, -1.0] {
                let all = f.primitives.filter { $0.lobe == .trench(side) }
                guard let cloud = all.first(where: { $0.shape == .thermal }) else { continue }
                let exhaust = all.reduce(0) { $0 + $1.exhaust }, heat = all.reduce(0) { $0 + $1.heat }
                let soot = all.reduce(0) { $0 + $1.soot }
                guard exhaust > 0 else { continue }
                // The start smoke swept in is the cloud's own: compare the
                // lobe's exhaust and heat.
                least.exhaust = min(least.exhaust, cloud.exhaust / exhaust)
                if heat > 0 { least.heat = min(least.heat, cloud.heat / heat) }
                least.soot = min(least.soot, cloud.soot / soot)
            }
            t += 0.25
        }
        print(String(format: "the trench clouds keep at least %.2f of their exhaust, %.2f of their heat, %.2f of their soot",
                     least.exhaust, least.heat, least.soot))
        XCTAssertGreaterThanOrEqual(least.exhaust, GroundCloudField.headShare - 1e-9)
        XCTAssertGreaterThanOrEqual(least.heat, GroundCloudField.headShare - 1e-9)
        XCTAssertGreaterThanOrEqual(least.soot, GroundCloudField.headShare - 1e-9)
    }

    // A trench jet is drawn at its steady density, (1 + λ²) x / (7 √M) per
    // kg/s, out to where its head begins: near the exits, where the flow has
    // been steady for seconds, its exhaust per metre is the steady jet's to
    // 1e-9. While its head binds, the jet holds half its lobe's exhaust and
    // ends short of its front: no nearer than steady full flow puts it (0.64
    // of the front far from the exits, about 0.7 with the exits' 68.6 m and
    // the taper), further as the climb cuts the trench's flow.
    func testTrenchJetsAreSteadyBehindTheirHeads() {
        var c = GroundCloud(origin: Self.start)
        var t = -2.0
        var ends: [Double] = []
        var checked = 0
        while t <= 8 {
            c.advance(to: Self.zero + t, sources: { Self.sources(at: $0, zero: Self.zero) }, air: Self.air,
                      deckHeight: Self.deck, siteFromEastNorth: { e, n in Vec3(n, -e, 0) })
            let f = Self.field(c, at: t)
            for side in [1.0, -1.0] {
                let lobe = c.lobes.first { $0.kind == .trench(side) }!
                guard let jet = f.primitives.first(where: { $0.shape == .roundJet && $0.lobe == .trench(side) })
                else { continue }
                let lambda = GroundCloudField.concentrationSpread
                let k = (1 + lambda * lambda) / (GroundCloud.jetVelocity * lobe.feed.momentum.squareRoot())
                let x = jet.start + 0.1 * (jet.end - jet.start)
                let drawn = jet.exhaust * jet.norm * jet.along(x), steady = lobe.feed.exhaust * k * x
                XCTAssertEqual(drawn, steady, accuracy: 1e-9 * steady, "T+\(t) s")
                XCTAssertLessThanOrEqual(jet.end, lobe.front)
                if jet.end < lobe.front {
                    ends.append(jet.end / lobe.front)
                    let all = f.primitives.filter { $0.lobe == .trench(side) }.reduce(0) { $0 + $1.exhaust }
                    XCTAssertEqual(jet.exhaust, (1 - GroundCloudField.headShare) * all, accuracy: 1e-6 * all,
                                   "T+\(t) s: the head binds")
                }
                checked += 1
            }
            t += 0.25
        }
        XCTAssertGreaterThan(checked, 60)
        let least = ends.min() ?? 1, most = ends.max() ?? 1
        print(String(format: "the trench jets' heads bind %d times; their ends at %.2f-%.2f of their fronts",
                     ends.count, least, most))
        XCTAssertGreaterThan(ends.count, 20)
        XCTAssertGreaterThan(least, 0.64)
    }

    // The start smoke is taken into the trench's clouds smoothly as their
    // jets run (`sweptBy`): across the first ignition no primitive's soot
    // changes by more than a twentieth of the start smoke's from one grid
    // step to the next, nor does the smoke move all at once.
    func testStartSmokeIsSweptSmoothly() {
        var c = GroundCloud(origin: Self.start)
        var last: [String: Double] = [:]
        var t = -4.0, worst = 0.0, total = 0.0
        while t <= 0 {
            c.advance(to: Self.zero + t, sources: { Self.sources(at: $0, zero: Self.zero) }, air: Self.air,
                      deckHeight: Self.deck, siteFromEastNorth: { e, n in Vec3(n, -e, 0) })
            total = c.lobes.reduce(0) { if case .startSmoke = $1.kind { $0 + $1.soot } else { $0 } }
            let f = Self.field(c, at: t)
            var now: [String: Double] = [:]
            for p in f.primitives where p.shape == .thermal { now["\(p.lobe)"] = p.soot }
            for key in Set(now.keys).union(last.keys) {
                guard let a = last[key], total > 0 else { continue }
                // Only the start smoke's part: the trench's own soot grows with its feed.
                if key.hasPrefix("startSmoke") { worst = max(worst, abs((now[key] ?? 0) - a) / total) }
            }
            last = now
            t += GroundCloud.step
        }
        print(String(format: "a start smoke thermal's soot changes at most %.3f of the start smoke's a grid step", worst))
        XCTAssertLessThan(worst, 0.05)
        XCTAssertGreaterThan(total, 0)
    }

    // The field is a function of GroundCloud's state alone: advanced at
    // once or in frames of 1/30 s (through the start smoke, the ignition,
    // first motion), the fields at the same epoch are identical to the
    // bit, and so are their GPU records; and a field built twice is.
    func testRebuiltFieldIsBitIdentical() {
        let frames = Self.cloud(to: 20, every: 1.0 / 30)
        let once = Self.cloud(to: 20)
        XCTAssertEqual(frames, once)
        for t in [20.0, 20 - 0.01, 12.3, -4.2] {
            let a = Self.field(frames, at: t), b = Self.field(once, at: t)
            XCTAssertEqual(a, b, "T\(t) s")
            XCTAssertEqual(EffectMedium(a), EffectMedium(b), "T\(t) s")
            XCTAssertEqual(a, Self.field(frames, at: t))
        }
        // A frame after another sees the field move on smoothly: its cloud
        // centres carried along their velocity between grid steps.
        let f0 = Self.field(once, at: 20), f1 = Self.field(once, at: 20 + 0.02)
        for (a, b) in zip(f0.primitives, f1.primitives) where a.shape == .thermal {
            XCTAssertLessThan((b.origin - a.origin).length, 2, "\(a.lobe)")
        }
    }

    // The condensate is the saturation adjustment's: where the mixture of
    // the pad's water and heat with the air is unsaturated, none. The jets
    // out of the trench are far too hot to hold any; a jet whose exhaust
    // has faded while the deluge still runs carries saturated steam, which
    // condenses. Printed at the clouds' cores and tops: L inputs, flagged.
    func testCondensateIsTheSaturationAdjustments() throws {
        let hot = Self.field(Self.cloud(to: 3), at: 3)
        let jet = try XCTUnwrap(hot.primitives.first { $0.shape == .roundJet })
        let exit = hot.sample(at: jet.origin + jet.axis * (jet.start + 1))
        XCTAssertGreaterThan(exit.temperature, 600)
        XCTAssertEqual(exit.condensate, 0)
        // The trench's exhaust fades as the jets outgrow the opening while
        // its water runs on: find when its jet first holds condensate.
        var white: Double?
        for t in stride(from: 4.0, through: 40, by: 2) {
            let f = Self.field(Self.cloud(to: t), at: t)
            guard let jet = f.primitives.first(where: { $0.shape == .roundJet }) else { continue }
            if f.sample(at: jet.origin + jet.axis * (0.5 * (jet.start + jet.end))).condensate > 0 { white = t; break }
        }
        let t = try XCTUnwrap(white, "the deluge's steam, its exhaust faded")
        print(String(format: "the trench jets first hold condensate at T+%.0f s", t))
        for t in [10.0, 30, 60, 120, 180, 240, 300] {
            let f = Self.field(Self.cloud(to: t), at: t)
            for p in f.primitives where p.shape == .thermal && p.lobe != .startSmoke(0) {
                let core = f.sample(at: p.origin), top = f.sample(at: p.origin + Vec3(0, 0, p.radius))
                let a = f.ambient(height: p.origin.z)
                print(String(format: "T+%3.0f s %@: %4.0f m up, R %4.0f m; core %5.1f K (air %5.1f K, RH %3.0f %%) %.2e kg/m³ condensate, %.2e soot; top %5.1f K %.2e kg/m³",
                             t, "\(p.lobe)", p.origin.z, p.radius, core.temperature, a.temperature,
                             100 * MoistAir.vapourPressure(specificHumidity: core.airHumidity, pressure: a.pressure)
                                 / MoistAir.saturationPressure(a.temperature),
                             core.condensate, core.soot, top.temperature, top.condensate))
            }
        }
    }

    // The launch day's humidity is TM X-64796's surface observation for
    // AS-506 (its Table 1, tools/data/tmx64796_table1_saturn.csv): 29.4 °C
    // and 73 % at 10.203 N/cm², a mixing ratio of 18.8 g/kg and a dew point
    // of 24.0 °C. Lifted, it saturates at about 0.7 km: the base FER-506's
    // Appendix A gives the launch's 1/10 cumulus. Aloft it is the day's Cape
    // Kennedy sounding, 14 UTC (IGRA v2, tools/data/igra2_usm00074794_1969071614.csv):
    // 73 % at 1000 hPa, 66 % at 850 hPa, 33 % at 500 hPa, its mandatory
    // levels only, 700 hPa's humidity missing and interpolated in
    // log-pressure; the 1983 Cape RRA's July means (72.4 % at 1 km, 65.1 %
    // at 2 km, 57.5 % at 3 km) are kept for comparison.
    func testHumidityIsTMX64796sAndTheDaysSounding() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("tools/data/tmx64796_table1_saturn.csv")
        let text = try String(contentsOf: url, encoding: .utf8)
        let row = try XCTUnwrap(text.split(separator: "\n").first { $0.hasPrefix("145,AS-506,") })
        let cells = row.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        let h = LaunchHumidity.as506
        XCTAssertEqual(Double(cells[7])! * 1e4, h.pressure, accuracy: 0.5)
        XCTAssertEqual(Double(cells[8])! + 273.15, h.temperature, accuracy: 1e-9)
        XCTAssertEqual(Double(cells[9])! / 100, h.relativeHumidity, accuracy: 1e-9)
        XCTAssertEqual(h.mixingRatio * 1_000, 18.8, accuracy: 0.05)
        // The dew point: where the vapour's pressure saturates.
        var lo = 270.0, hi = 310.0
        for _ in 0..<60 {
            let m = 0.5 * (lo + hi)
            if MoistAir.saturationPressure(m) < h.vapourPressure { lo = m } else { hi = m }
        }
        XCTAssertEqual(lo - 273.15, 24.05, accuracy: 0.05)
        let base = h.condensationLevel(Self.air, surfaceHeight: Self.deck)
        XCTAssertEqual(base, 700, accuracy: 100, "FER-506: the cumulus's base at 0.7 km")
        // Aloft: the sounding as the CSV holds it, every level to 200 hPa.
        let sounding = try String(contentsOf: url.deletingLastPathComponent()
            .appendingPathComponent("igra2_usm00074794_1969071614.csv"), encoding: .utf8)
        let levels = sounding.split(separator: "\n").filter { !$0.hasPrefix("#") && !$0.hasPrefix("type") }
            .map { $0.split(separator: ",", omittingEmptySubsequences: false).map(String.init) }
        XCTAssertEqual(levels.count, 17)
        for (level, row) in zip(LaunchHumidity.sounding14Z, levels) {
            XCTAssertEqual(level.pressure, Double(row[1])!)
            XCTAssertEqual(level.height, Double(row[3])!)
            XCTAssertEqual(level.temperature, Double(row[5])!)
            XCTAssertEqual(level.humidity, Double(row[7]))
        }
        XCTAssertEqual(LaunchHumidity.sounding14Z.last!.pressure, 20_000, "the last level with a humidity")
        // Its surface agrees with TM X-64796's.
        XCTAssertEqual(LaunchHumidity.sounding14Z[0].humidity! / 100, h.relativeHumidity, accuracy: 1e-9)
        XCTAssertEqual(LaunchHumidity.sounding14Z[0].temperature + 273.15, h.temperature, accuracy: 0.5)
        for (z, rh) in [(174.0, 0.73), (1_597, 0.66), (5_922, 0.33), (7_622, 0.55), (12_430, 0.36), (20_000, 0.36)] {
            XCTAssertEqual(h.relativeHumidity(height: z), rh, accuracy: 1e-12, "\(z) m")
        }
        // 700 hPa's is missing: interpolated in log-pressure between 850 and
        // 500 hPa, then linear in height between the levels.
        let at700 = 0.66 + (0.33 - 0.66) * log(700.0 / 850) / log(500.0 / 850)
        XCTAssertEqual(at700, 0.539, accuracy: 0.001)
        XCTAssertEqual(h.relativeHumidity(height: 3_231), at700, accuracy: 1e-12)
        XCTAssertEqual(h.relativeHumidity(height: 0.5 * (1_597 + 3_231)), 0.5 * (0.66 + at700), accuracy: 1e-12)
        // The RRA's July means, kept for comparison.
        for (z, rh) in [(1_000.0, 0.724), (2_000, 0.651), (3_000, 0.575)] {
            XCTAssertEqual(LaunchHumidity.as506July.relativeHumidity(height: z), rh, accuracy: 0.001, "\(z) m")
        }
        let f = Self.field(Self.cloud(to: -5), at: -5)
        for z in [0.0, 1_000, 2_000] {
            let a = f.ambient(height: z)
            let rh = MoistAir.vapourPressure(specificHumidity: a.humidity, pressure: a.pressure)
                / MoistAir.saturationPressure(a.temperature)
            XCTAssertEqual(rh, h.relativeHumidity(height: z), accuracy: 1e-6, "\(z) m")
        }
        print(String(format: "the surface air's condensation level %.0f m; RH 1 km %.1f %% (July's %.1f %%), 2 km %.1f %% (%.1f %%), 3 km %.1f %% (%.1f %%)",
                     base, 100 * h.relativeHumidity(height: 1_000), 100 * LaunchHumidity.as506July.relativeHumidity(height: 1_000),
                     100 * h.relativeHumidity(height: 2_000), 100 * LaunchHumidity.as506July.relativeHumidity(height: 2_000),
                     100 * h.relativeHumidity(height: 3_000), 100 * LaunchHumidity.as506July.relativeHumidity(height: 3_000)))
    }

    // The field at a few moments of AS-506's launch, printed.
    func testFieldPrintout() {
        for t in [-4.0, 2, 5, 10, 15, 30, 60, 120] {
            let c = Self.cloud(to: t)
            let f = Self.field(c, at: t)
            print(String(format: "T%+5.0f s: %d primitives", t, f.primitives.count))
            for p in f.primitives {
                let a = f.ambient(height: p.origin.z)
                let s = f.sample(at: p.shape == .thermal ? p.origin : p.origin + p.axis * (0.5 * (p.start + p.end)))
                print(String(format: "  %@ %@ at (%6.0f %6.0f %6.0f) %5.0f-%5.0f m r %5.1f: exhaust %8.0f kg water %8.0f smoke %6.0f soot %6.1f heat %.2e J q_air %.4f (amb %.4f); mid T %.1f K cond %.2e kg/m³ src %.2e",
                             "\(p.shape)", "\(p.lobe)", p.origin.x, p.origin.y, p.origin.z, p.start, p.end, p.radius,
                             p.exhaust, p.water, p.smoke, p.soot, p.heat, p.airHumidity, a.humidity,
                             s.temperature, s.condensate, s.source))
            }
        }
    }
}
